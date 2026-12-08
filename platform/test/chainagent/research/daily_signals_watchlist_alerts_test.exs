defmodule Chainagent.Research.DailySignalsWatchlistAlertsTest do
  @moduledoc """
  End-to-end tests covering:
  - Hyperliquid keyless API & `:hyperliquid` Market + USD move detection
  - Polymarket live quotes, movers, and wallet positions
  - Durable checkpointed DailySweep & DailyBrief ranking/filtering
  - Private Wallet Watchlist CRUD, owner isolation, WalletSync, and WatchlistMatcher
  - SignalRouter routing Daily Signals onto a user's C&E Chain as agree/disagree
  - AlertRule SSRF protection, AlertEvaluator triggers (price_above, price_below,
    chain_disputed, watchlist_signal), cooldowns, Notification bell rows, and
    HMAC-SHA256 signed webhook deliveries
  - HTTP `/api/v1/` and MCP (`/mcp` + `/mcp/research`) parity for all 7 new tools
  """
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn
  import Plug.Test

  alias Chainagent.Activity.Notification
  alias Chainagent.Actors.System
  alias Chainagent.{Repo, Research}

  alias Chainagent.Research.{
    AlertEvaluator,
    DailyBrief,
    DailySweep,
    Hyperliquid,
    LiveQuotes,
    MarketPrice,
    Polymarket,
    SignalRouter,
    SignalsAgent,
    Source,
    WalletSync,
    WatchlistMatcher
  }

  @endpoint ChainagentWeb.Endpoint

  defmodule UpstreamStub do
    @moduledoc false

    def request(:post, "https://api.hyperliquid.xyz/info", opts) do
      payload = opts |> Keyword.get(:body, "{}") |> IO.iodata_to_binary() |> Jason.decode!()
      reply = hl_reply(payload)
      {:ok, %{status: 200, headers: [{"content-type", "application/json"}], body: Jason.encode!(reply)}}
    end

    def request(:get, "https://gamma-api.polymarket.com/markets?" <> query, _opts) do
      params = URI.decode_query(query)

      body =
        case params["slug"] do
          "fed-rate-cut" ->
            [
              %{
                "slug" => "fed-rate-cut",
                "question" => "Will the Fed cut rates by 25 bps in December?",
                "active" => true,
                "closed" => false,
                "outcomes" => Jason.encode!(["Yes", "No"]),
                "outcomePrices" => Jason.encode!(["0.72", "0.28"]),
                "oneDayPriceChange" => 0.12,
                "volume24hr" => 2_500_000
              }
            ]

          _ ->
            [
              %{
                "slug" => "fed-rate-cut",
                "question" => "Will the Fed cut rates by 25 bps in December?",
                "active" => true,
                "closed" => false,
                "outcomes" => Jason.encode!(["Yes", "No"]),
                "outcomePrices" => Jason.encode!(["0.72", "0.28"]),
                "oneDayPriceChange" => 0.12,
                "volume24hr" => 2_500_000
              },
              %{
                "slug" => "eth-etf-staking",
                "question" => "Will US spot ETH ETFs enable staking in 2026?",
                "active" => true,
                "closed" => false,
                "outcomes" => Jason.encode!(["Yes", "No"]),
                "outcomePrices" => Jason.encode!(["0.64", "0.36"]),
                "oneDayPriceChange" => 0.06,
                "volume24hr" => 910_000
              }
            ]
        end

      {:ok, %{status: 200, headers: [{"content-type", "application/json"}], body: Jason.encode!(body)}}
    end

    def request(:get, "https://data-api.polymarket.com/positions?" <> _query, _opts) do
      positions = [
        %{
          "slug" => "fed-rate-cut",
          "title" => "Will the Fed cut rates by 25 bps in December?",
          "outcome" => "Yes",
          "size" => 250.0
        }
      ]

      {:ok, %{status: 200, headers: [{"content-type", "application/json"}], body: Jason.encode!(positions)}}
    end

    def request(:post, "https://hooks.example.com/" <> _ = url, opts) do
      if pid = :persistent_term.get({__MODULE__, :webhook_pid}, nil) do
        send(pid, {:webhook_called, url, opts})
      end

      {:ok, %{status: 200, headers: [{"content-type", "application/json"}], body: ~s({"ok":true})}}
    end

    def request(:get, url, _opts) do
      {:ok,
       %{
         status: 200,
         headers: [{"content-type", "text/html"}],
         body: "<html><head><title>Stub #{url}</title></head><body>ETH and HYPE research note.</body></html>"
       }}
    end

    defp hl_reply(%{"type" => "metaAndAssetCtxs"}) do
      universe = [
        %{"name" => "BTC", "szDecimals" => 5, "maxLeverage" => 40},
        %{"name" => "ETH", "szDecimals" => 4, "maxLeverage" => 25},
        %{"name" => "SOL", "szDecimals" => 2, "maxLeverage" => 20},
        %{"name" => "HYPE", "szDecimals" => 2, "maxLeverage" => 10}
      ]

      ctxs = [
        %{
          "markPx" => "96500.0",
          "prevDayPx" => "94000.0",
          "funding" => "0.000015",
          "dayNtlVlm" => "1800000000",
          "openInterest" => "85000"
        },
        %{
          "markPx" => "1320.0",
          "prevDayPx" => "1450.0",
          "funding" => "0.000010",
          "dayNtlVlm" => "950000000",
          "openInterest" => "300000"
        },
        %{
          "markPx" => "225.5",
          "prevDayPx" => "205.0",
          "funding" => "0.000020",
          "dayNtlVlm" => "420000000",
          "openInterest" => "1500000"
        },
        %{
          "markPx" => "36.2",
          "prevDayPx" => "32.0",
          "funding" => "0.000025",
          "dayNtlVlm" => "380000000",
          "openInterest" => "4100000"
        }
      ]

      [%{"universe" => universe}, ctxs]
    end

    defp hl_reply(%{"type" => "clearinghouseState"}) do
      %{
        "assetPositions" => [
          %{"position" => %{"coin" => "ETH", "szi" => "3.2"}},
          %{"position" => %{"coin" => "HYPE", "szi" => "-150.0"}}
        ]
      }
    end

    defp hl_reply(%{"type" => "spotClearinghouseState"}) do
      %{"balances" => [%{"coin" => "USDC", "total" => "5000"}, %{"coin" => "SOL", "total" => "22.5"}]}
    end

    defp hl_reply(%{"type" => "candleSnapshot"}) do
      now_ms = :os.system_time(:millisecond)
      hour = 3_600_000

      [
        %{"t" => now_ms - 30 * hour, "c" => "1450.0"},
        %{"t" => now_ms - 12 * hour, "c" => "1400.0"},
        %{"t" => now_ms - hour, "c" => "1320.0"}
      ]
    end
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    LiveQuotes.clear()
    old_disable = Application.get_env(:chainagent, :disable_live_quotes)
    Application.put_env(:chainagent, :disable_live_quotes, false)
    Application.put_env(:regent_http, :public_client, UpstreamStub)
    :persistent_term.put({UpstreamStub, :webhook_pid}, self())

    old_jev = Application.get_env(:regent_jev, :api_key)
    Application.delete_env(:regent_jev, :api_key)

    on_exit(fn ->
      LiveQuotes.clear()

      if is_nil(old_disable),
        do: Application.delete_env(:chainagent, :disable_live_quotes),
        else: Application.put_env(:chainagent, :disable_live_quotes, old_disable)

      Application.delete_env(:regent_http, :public_client)
      :persistent_term.erase({UpstreamStub, :webhook_pid})
      if old_jev, do: Application.put_env(:regent_jev, :api_key, old_jev)
    end)

    :ok
  end

  test "Hyperliquid API parsing, live quotes, USD market collection, and move detection" do
    assert {:ok, "ETH"} = Hyperliquid.parse_ref("hl:eth")
    assert {:ok, "HYPE"} = Hyperliquid.parse_ref("https://app.hyperliquid.xyz/trade/HYPE")
    assert {:ok, "BTC"} = Hyperliquid.parse_ref("hyperliquid:BTC")
    assert :error = Hyperliquid.parse_ref("https://polymarket.com/event/foo")

    assert {:ok, markets} = Hyperliquid.all_markets()
    assert length(markets) == 4
    eth = Enum.find(markets, &(&1.symbol == "ETH"))
    assert Decimal.equal?(eth.mark_px, Decimal.new("1320.0"))
    assert eth.change_24h_pct < -8.0

    # Admin adds a Hyperliquid market and collects USD hourly prices + detects >5% move
    admin = admin_actor()
    market = Research.add_market!(%{link: "hl:ETH"}, actor: admin)
    assert market.venue == :hyperliquid
    assert market.unit == :usd
    assert market.token == "ETH"
    assert MarketPrice.figure(Decimal.new("1320.0"), :usd) == "$1,320.00"

    AshOban.schedule_and_run_triggers({Chainagent.Research.Market, :collect}, drain_queues?: true)
    collected = Ash.get!(Chainagent.Research.Market, market.id, actor: admin)
    assert collected.state == :active
    assert collected.collected_at != nil

    {:ok, prices} =
      Research.list_market_prices(
        collected.id,
        DateTime.add(DateTime.utc_now(), -2, :day),
        DateTime.add(DateTime.utc_now(), 1, :day)
      )

    assert length(prices) >= 2

    # 1450 -> 1320 is -9.0% (>= 5% hyperliquid threshold) -> emits a Lake source item!
    sources = Ash.read!(Source, actor: %System{})
    assert Enum.any?(sources, &(&1.publisher == "Hyperliquid" and &1.title =~ "ETH"))
  end

  test "Polymarket live quotes, top movers, and LiveQuotes Market Pulse" do
    assert {:ok, quote} = Polymarket.live_quote("fed-rate-cut")
    assert quote.slug == "fed-rate-cut"
    assert Decimal.equal?(quote.price, Decimal.new("72.0"))

    pulse = LiveQuotes.pulse(["HYPE"])
    assert Enum.any?(pulse.hyperliquid, &(&1.id == "HYPE" and &1.watched?))
    assert Enum.any?(pulse.hyperliquid, &(&1.id == "ETH" and &1.price_text == "$1,320.00"))
    assert Enum.any?(pulse.polymarket, &(&1.id == "fed-rate-cut"))
  end

  test "Durable DailySweep checkpoints, is idempotent, and populates ranked DailyBrief" do
    {:ok, run1} = DailySweep.run(trigger: :manual, skip_streams: true)
    assert run1.status == :completed
    assert run1.polymarket_movers >= 2
    assert run1.hyperliquid_movers >= 2
    assert run1.items_gathered >= 4

    count_after_first = length(Ash.read!(Source, actor: %System{}))

    # Running a second sweep the same day must not duplicate the same mover URLs
    {:ok, run2} = DailySweep.run(trigger: :manual, skip_streams: true)
    assert run2.status == :completed
    assert length(Ash.read!(Source, actor: %System{})) == count_after_first

    brief = DailyBrief.list(filter: "all", limit: 20)
    assert brief.events != []
    assert brief.sweep.id == run2.id
    assert Enum.any?(brief.events, & &1.market_mover?)
  end

  test "Wallet Watchlist isolation, WalletSync, WatchlistMatcher, and SignalRouter agree/disagree" do
    {alice, alice_account} = person()
    {bob, _bob_account} = person()

    # WalletSync reads Hyperliquid perps/spot + Polymarket open positions into Alice's private watchlist
    {:ok, sync} = WalletSync.sync_account(alice_account)
    assert sync.wallets_checked == 1
    assert sync.discovered_count >= 3
    assert "ETH" in sync.symbols
    assert "HYPE" in sync.symbols
    assert "SOL" in sync.symbols

    alice_watch = Research.list_my_watchlist!(actor: alice)
    assert length(alice_watch) >= 4
    # Bob cannot see Alice's private watchlist
    assert Research.list_my_watchlist!(actor: bob) == []

    # Create Alice's C&E Chain and a matching source
    eth_chain = chain!(alice, %{title: "ETH security & staking thesis", claim: "ETH staking grows"})
    now = DateTime.utc_now()

    source =
      Ash.Seed.seed!(Source, %{
        url: "https://news.example.com/eth-staking-breakthrough",
        title: "Ethereum ETF staking approval accelerates ETH demand",
        publisher: "Market Desk",
        brought_at: now,
        label: :signal,
        label_reason: :early_sign,
        label_version: 2,
        label_basis: :feed,
        label_model: "test-jev",
        labelled_at: now,
        label_asked_at: now,
        hype_score: 20,
        fact_score: 78,
        signal_score: 85,
        suspect_combo: false
      })

    assert "ETH" in WatchlistMatcher.match_source(source, alice_watch)
    assert WatchlistMatcher.suggest_chain(source, [eth_chain], alice_watch) == eth_chain.id

    # Route as Disagree and verify Keep + Evidence Node + Disputing count + Alert trigger!
    {:ok, dispute_rule} =
      Research.create_alert_rule(
        %{
          name: "ETH thesis disputed",
          kind: :chain_disputed,
          venue: :chain,
          chain_id: eth_chain.id,
          threshold: Decimal.new("1"),
          webhook_url: "https://hooks.example.com/dispute",
          signing_secret: "top-secret-key"
        },
        actor: alice
      )

    {:ok, routed} =
      SignalRouter.route(alice, eth_chain.id, source.id, "disagree",
        reason: "Counter-evidence from Daily Signals"
      )

    assert routed.bearing == :contradicts
    assert routed.keep.node_id != nil

    # AlertEvaluator fired the chain_disputed rule and created an in-app Notification + AlertDelivery!
    deliveries = Research.list_my_alert_deliveries!(actor: alice)
    assert Enum.any?(deliveries, &(&1.rule_id == dispute_rule.id and &1.event_type == "alert.chain_disputed"))

    notifications =
      Notification
      |> Ash.read!(actor: alice)

    assert notifications != []
  end

  test "AlertRule SSRF validation, price_below + watchlist_signal evaluation, cooldown, and HMAC webhook delivery" do
    {alice, _account} = person()

    # Reject HTTP, localhost, and private cloud metadata webhook URLs
    for bad_url <- [
          "http://hooks.example.com/insecure",
          "https://127.0.0.1/internal",
          "https://169.254.169.254/latest/meta-data"
        ] do
      assert {:error, _} =
               Research.create_alert_rule(
                 %{
                   name: "Bad webhook",
                   kind: :price_below,
                   venue: :hyperliquid,
                   symbol: "ETH",
                   threshold: Decimal.new("1350"),
                   webhook_url: bad_url
                 },
                 actor: alice
               )
    end

    # Valid Hyperliquid price_below rule (ETH is $1,320 <= $1,350 threshold -> fires!)
    rule =
      Research.create_alert_rule!(
        %{
          name: "ETH breakdown alert",
          kind: :price_below,
          venue: :hyperliquid,
          symbol: "ETH",
          threshold: Decimal.new("1350"),
          webhook_url: "https://hooks.example.com/eth-alert",
          signing_secret: "my-hmac-secret"
        },
        actor: alice
      )

    now = DateTime.utc_now()
    assert {:ok, 1} = AlertEvaluator.evaluate_all(now: now)

    # Cooldown prevents duplicate re-fire 5 minutes later
    assert {:ok, 0} = AlertEvaluator.evaluate_all(now: DateTime.add(now, 300, :second))

    # Deliver webhook directly and verify HMAC-SHA256 signature header
    [delivery] = Research.list_my_alert_deliveries!(actor: alice)
    assert delivery.rule_id == rule.id
    assert delivery.delivery_status == :pending

    {:ok, sent} =
      Ash.update(delivery, %{}, action: :deliver_webhook, actor: %System{})

    assert sent.delivery_status == :sent
    assert sent.http_status == 200

    assert_receive {:webhook_called, "https://hooks.example.com/eth-alert", opts}
    headers = Map.new(Keyword.fetch!(opts, :headers))
    body = Keyword.fetch!(opts, :body)
    expected_sig = "sha256=" <> (:crypto.mac(:hmac, :sha256, "my-hmac-secret", body) |> Base.encode16(case: :lower))
    assert headers["x-chainagent-signature"] == expected_sig
    assert headers["webhook-id"] == delivery.id

    # Watchlist signal rule fires when Jev scores a matching source as :signal >= threshold
    _sig_rule =
      Research.create_alert_rule!(
        %{
          name: "HYPE high signal",
          kind: :watchlist_signal,
          venue: :lake,
          symbol: "HYPE",
          threshold: Decimal.new("70")
        },
        actor: alice
      )

    hype_source =
      Ash.Seed.seed!(Source, %{
        url: "https://news.example.com/hype-fee-switch",
        title: "HYPE validator fee buyback reaches new high",
        publisher: "Onchain Wire",
        brought_at: now,
        label: :signal,
        label_reason: :early_sign,
        label_version: 2,
        label_basis: :feed,
        label_model: "test-jev",
        labelled_at: now,
        label_asked_at: now,
        hype_score: 25,
        fact_score: 74,
        signal_score: 82,
        suspect_combo: false
      })

    assert :ok = AlertEvaluator.evaluate_for_source(hype_source)
    deliveries2 = Research.list_my_alert_deliveries!(actor: alice)
    assert Enum.any?(deliveries2, &(&1.event_type == "alert.watchlist_signal"))
  end

  test "HTTP API and public /mcp/research expose all 7 new operations cleanly" do
    {:ok, _run} = DailySweep.run(trigger: :manual, skip_streams: true)
    from = {10, 42, 42, :rand.uniform(240)}

    # 1. Public GET /api/v1/signals/daily
    daily_resp =
      conn(:get, "/api/v1/signals/daily?limit=10")
      |> Map.put(:remote_ip, from)
      |> @endpoint.call([])

    assert daily_resp.status == 200
    daily_json = Jason.decode!(daily_resp.resp_body)
    assert is_list(daily_json["events"]) and daily_json["events"] != []

    # 2. Public GET /api/v1/markets/live
    live_resp =
      conn(:get, "/api/v1/markets/live?symbols=BTC,ETH,HYPE")
      |> Map.put(:remote_ip, from)
      |> @endpoint.call([])

    assert live_resp.status == 200
    live_json = Jason.decode!(live_resp.resp_body)
    assert Enum.any?(live_json["hyperliquid"], &(&1["id"] == "ETH"))
    assert Enum.any?(live_json["polymarket"], &(&1["id"] == "fed-rate-cut"))

    # 3. Public /mcp/research lists all 6 public tools and calls stream_daily_signals + markets_live without auth
    list_rpc = %{"jsonrpc" => "2.0", "id" => 1, "method" => "tools/list"}

    list_resp =
      conn(:post, "/mcp/research", Jason.encode!(list_rpc))
      |> Map.put(:remote_ip, from)
      |> put_req_header("content-type", "application/json")
      |> put_req_header("accept", "application/json, text/event-stream")
      |> @endpoint.call([])

    assert list_resp.status == 200
    listed_names = list_resp.resp_body |> Jason.decode!() |> get_in(["result", "tools"]) |> Enum.map(& &1["name"])
    assert "stream_daily_signals" in listed_names
    assert "markets_live" in listed_names

    for tool <- ["stream_daily_signals", "markets_live"] do
      rpc = %{
        "jsonrpc" => "2.0",
        "id" => 1,
        "method" => "tools/call",
        "params" => %{"name" => tool, "arguments" => %{}}
      }

      mcp_resp =
        conn(:post, "/mcp/research", Jason.encode!(rpc))
        |> Map.put(:remote_ip, from)
        |> put_req_header("content-type", "application/json")
        |> put_req_header("accept", "application/json, text/event-stream")
        |> @endpoint.call([])

      assert mcp_resp.status == 200
      res = Jason.decode!(mcp_resp.resp_body)["result"]
      assert res["isError"] == false
    end

    # 4. Paired agent operations via SignalsAgent (same handler as HTTP & /mcp)
    {alice, alice_account} = person()
    agent = paired_agent(alice_account)
    my_chain = chain!(alice, %{title: "ETH Thesis", claim: "ETH breaks out"})
    source_id = hd(daily_json["events"])["source_id"]

    # Add watchlist item + idempotent retry
    op1 = Ecto.UUID.generate()
    assert {:ok, 201, %{outcome: "accepted", item: %{symbol: "HYPE"}}} =
             SignalsAgent.run(
               :lake_watchlist_add,
               %{"symbol" => "HYPE", "kind" => "perp", "operation_id" => op1},
               agent
             )

    assert {:ok, 200, %{outcome: "duplicate"}} =
             SignalsAgent.run(
               :lake_watchlist_add,
               %{"symbol" => "HYPE", "kind" => "perp", "operation_id" => op1},
               agent
             )

    assert {:ok, 200, %{items: items, wallet_sync: %{wallets_checked: 1}}} =
             SignalsAgent.run(:lake_watchlist_mine, %{"sync_wallet" => true}, agent)

    assert Enum.any?(items, &(&1.symbol == "HYPE"))

    # Route Daily Signal to chain as agree
    op2 = Ecto.UUID.generate()
    assert {:ok, 201, %{outcome: "accepted", bearing: "supports"}} =
             SignalsAgent.run(
               :chains_route_signal,
               %{
                 "chain" => my_chain.id,
                 "source_id" => source_id,
                 "stance" => "agree",
                 "operation_id" => op2
               },
               agent
             )

    # Create and list threshold alert
    op3 = Ecto.UUID.generate()
    assert {:ok, 201, %{outcome: "accepted", rule: %{name: "Agent ETH alert"}}} =
             SignalsAgent.run(
               :markets_alerts_create,
               %{
                 "name" => "Agent ETH alert",
                 "kind" => "price_below",
                 "venue" => "hyperliquid",
                 "symbol" => "ETH",
                 "threshold" => "1350",
                 "webhook_url" => "https://hooks.example.com/agent",
                 "operation_id" => op3
               },
               agent
             )

    assert {:ok, 200, %{rules: [%{name: "Agent ETH alert"} | _]}} =
             SignalsAgent.run(:markets_alerts_mine, %{}, agent)
  end

  test "LiveView mounts /account/wallets and /chains/:id cleanly when signed in" do
    {alice, alice_account} = person()
    my_chain = chain!(alice, %{title: "LiveView Watchlist Chain", claim: "ETH holds up"})
    {:bootstrap, claim} = Chainagent.Accounts.SessionAuthority.renew(nil)
    {:ok, :bind, claim} = Chainagent.Accounts.SessionAuthority.sign_in(claim, alice_account.id)

    session_map = Chainagent.Accounts.SessionAuthority.session(claim)

    authed =
      Phoenix.ConnTest.build_conn()
      |> put_req_header("accept", "text/html")
      |> Map.put(:remote_ip, {10, 88, 88, 1})
      |> Plug.Conn.put_private(:live_view_connect_info, %{session: session_map})
      |> Plug.Test.init_test_session(session_map)

    {:ok, _view, html} = live(authed, "/account/wallets")
    assert html =~ "account-watchlist-alerts"

    {:ok, _chain_view, chain_html} = live(authed, "/chains/#{my_chain.id}")
    assert chain_html =~ "chain-alerts"
  end

  defp admin_actor do
    did = "did:privy:signals-admin-" <> Ecto.UUID.generate()
    old = Application.fetch_env(:regent_agents, :admins)
    Application.put_env(:regent_agents, :admins, [did])

    on_exit(fn ->
      case old do
        {:ok, value} -> Application.put_env(:regent_agents, :admins, value)
        :error -> Application.delete_env(:regent_agents, :admins)
      end
    end)

    %RegentAgents.Person{privy_user_id: did, role: :admin}
  end
end
