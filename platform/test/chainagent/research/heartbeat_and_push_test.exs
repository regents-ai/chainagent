defmodule Chainagent.Research.HeartbeatAndPushTest do
  @moduledoc """
  End-to-end tests for:
  - Supertake-style PushSubscription validation (E.164 SMS, Telegram, SSRF-checked HTTPS webhooks)
  - Double opt-in confirmation (`PushDispatcher.verify/2`) and one-click `GET /push/unsubscribe/:token`
  - Preview outbox mode vs live Twilio SMS dispatch & HMAC-SHA256 signed webhook delivery
  - Automatic fan-out from `DailySweep` and `AlertEvaluator` + SSE events on `Chainagent.Feed`
  - Token-efficient 30-to-120-minute `Heartbeat` (`GET /api/v1/heartbeat` + paired `POST /api/v1/heartbeat`)
  - Public `/mcp/research` `tools/list` (all 7 public tools including `stream_heartbeat`) & `tools/call`
  - Paired `markets_push_subscribe` & `markets_push_mine` parity and privacy masking
  """
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures
  import Plug.Conn
  import Plug.Test

  alias Chainagent.Actors.System
  alias Chainagent.{Feed, Research}

  alias Chainagent.Research.{
    AlertEvaluator,
    DailySweep,
    Heartbeat,
    LiveQuotes,
    PushDispatcher,
    SignalsAgent
  }

  @endpoint ChainagentWeb.Endpoint
  @system %System{}

  defmodule PushUpstreamStub do
    @moduledoc false

    def request(:post, "https://api.hyperliquid.xyz/info", opts) do
      payload = opts |> Keyword.get(:body, "{}") |> IO.iodata_to_binary() |> Jason.decode!()

      body =
        case payload["type"] do
          "metaAndAssetCtxs" ->
            [
              %{
                "universe" => [
                  %{"name" => "BTC", "szDecimals" => 5, "maxLeverage" => 40},
                  %{"name" => "ETH", "szDecimals" => 4, "maxLeverage" => 25},
                  %{"name" => "HYPE", "szDecimals" => 2, "maxLeverage" => 10}
                ]
              },
              [
                %{
                  "markPx" => "96420.5",
                  "prevDayPx" => "90100.0",
                  "funding" => "0.000014",
                  "dayNtlVlm" => "1500000000"
                },
                %{
                  "markPx" => "3412.25",
                  "prevDayPx" => "3200.0",
                  "funding" => "0.000012",
                  "dayNtlVlm" => "900000000"
                },
                %{
                  "markPx" => "34.80",
                  "prevDayPx" => "31.20",
                  "funding" => "0.000028",
                  "dayNtlVlm" => "320000000"
                }
              ]
            ]

          _ ->
            %{}
        end

      {:ok, %{status: 200, headers: [{"content-type", "application/json"}], body: Jason.encode!(body)}}
    end

    def request(:get, "https://gamma-api.polymarket.com/markets?" <> _q, _opts) do
      markets = [
        %{
          "slug" => "fed-rate-cut-december",
          "question" => "Will the Fed cut rates by 25 bps in December?",
          "active" => true,
          "closed" => false,
          "outcomes" => Jason.encode!(["Yes", "No"]),
          "outcomePrices" => Jason.encode!(["0.72", "0.28"]),
          "oneDayPriceChange" => 0.11,
          "volume24hr" => 2_200_000
        }
      ]

      {:ok,
       %{status: 200, headers: [{"content-type", "application/json"}], body: Jason.encode!(markets)}}
    end

    def request(:post, "https://api.twilio.com/2010-04-01/Accounts/AC_TEST/Messages.json", opts) do
      notify({:twilio_post, opts[:headers], opts[:body]})

      {:ok,
       %{
         status: 201,
         headers: [{"content-type", "application/json"}],
         body: Jason.encode!(%{"sid" => "SM_TEST_12345"})
       }}
    end

    def request(:post, "https://hooks.example.com/agent-push", opts) do
      notify({:webhook_post, opts[:headers], opts[:body]})
      {:ok, %{status: 202, headers: [], body: ~s({"accepted":true})}}
    end

    def request(:get, _url, _opts), do: {:ok, %{status: 404, headers: [], body: ""}}

    defp notify(msg) do
      if pid = Process.get(:push_test_pid) || Application.get_env(:chainagent, :push_test_pid) do
        send(pid, msg)
      end
    end
  end

  setup do
    :ets.delete_all_objects(Chainagent.Accounts.RequestRateLimiter)
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)

    prev_client = Application.get_env(:regent_http, :public_client)
    prev_disable = Application.get_env(:chainagent, :disable_live_quotes)
    prev_twilio = Application.get_env(:chainagent, :twilio)
    prev_telegram = Application.get_env(:chainagent, :telegram)

    Application.put_env(:regent_http, :public_client, PushUpstreamStub)
    Application.put_env(:chainagent, :disable_live_quotes, false)
    Application.put_env(:chainagent, :push_test_pid, self())
    Application.delete_env(:chainagent, :twilio)
    Application.delete_env(:chainagent, :telegram)
    LiveQuotes.clear()

    on_exit(fn ->
      LiveQuotes.clear()
      restore_env(:regent_http, :public_client, prev_client)
      restore_env(:chainagent, :disable_live_quotes, prev_disable)
      restore_env(:chainagent, :twilio, prev_twilio)
      restore_env(:chainagent, :telegram, prev_telegram)
      Application.delete_env(:chainagent, :push_test_pid)
      Ecto.Adapters.SQL.Sandbox.stop_owner(owner)
    end)

    :ok
  end

  test "SMS push subscription normalizes E.164, previews live signal, verifies double opt-in, and unsubscribes via HTTP" do
    assert {:error, msg} =
             PushDispatcher.subscribe(%{channel: "sms", destination: "not-a-phone"}, nil,
               rate_key: "t1"
             )

    assert msg =~ "E.164"

    assert {:ok, res} =
             PushDispatcher.subscribe(
               %{
                 "channel" => "sms",
                 "destination" => "(415) 555-0199",
                 "cadence" => "breaking",
                 "topics" => ["BTC", "HYPE"]
               },
               nil,
               rate_key: "t1"
             )

    sub = res.subscription
    assert sub.channel == :sms
    assert sub.destination == "+14155550199"
    assert sub.destination_masked == "+1 ••• ••• 0199"
    assert sub.status == :pending
    assert res.preview_mode? == true
    assert is_binary(res.verify_code_preview) and byte_size(res.verify_code_preview) == 6
    assert res.dispatch.status == :preview
    assert res.dispatch.message_body =~ "Chainagent:"
    assert res.dispatch.message_body =~ "Reply STOP"

    # Wrong code fails; right code activates
    assert {:error, :invalid_code} = PushDispatcher.verify(sub.id, "000000")
    assert {:ok, verified} = PushDispatcher.verify(sub.id, res.verify_code_preview)
    assert verified.status == :active
    assert is_nil(verified.verify_code)

    # One-click HTTP unsubscribe works and invalid token returns 404
    unsub_conn =
      conn(:get, "/push/unsubscribe/#{verified.unsubscribe_token}")
      |> @endpoint.call([])

    assert unsub_conn.status == 200
    assert unsub_conn.resp_body =~ "Unsubscribed from Chainagent pushes"

    {:ok, after_unsub} = Research.get_push_subscription(verified.id, actor: @system)
    assert after_unsub.status == :unsubscribed

    bad_conn = conn(:get, "/push/unsubscribe/nonexistent-token-1234567890") |> @endpoint.call([])
    assert bad_conn.status == 404
  end

  test "webhook push enforces SSRF rules, signs HMAC-SHA256, and live Twilio SMS dispatches without leaking preview code" do
    # SSRF blocked
    for bad <- [
          "http://hooks.example.com/plain",
          "https://127.0.0.1/internal",
          "https://169.254.169.254/latest/meta-data"
        ] do
      assert {:error, msg} =
               PushDispatcher.subscribe(%{"channel" => "webhook", "destination" => bad}, nil,
                 rate_key: "ssrf"
               )

      assert msg =~ "public https://"
    end

    # Valid signed HTTPS webhook delivers live via AshOban change
    {person, _account} = person()

    assert {:ok, %{subscription: sub, dispatch: dispatch}} =
             PushDispatcher.subscribe(
               %{
                 "channel" => "webhook",
                 "destination" => "https://hooks.example.com/agent-push",
                 "signing_secret" => "topsecret-key",
                 "cadence" => "breaking"
               },
               person,
               skip_rate_limit: true
             )

    assert sub.status == :active
    assert dispatch.status == :queued

    {:ok, delivered} =
      dispatch
      |> Ash.Changeset.for_update(:deliver_push, %{}, actor: @system)
      |> Ash.update(actor: @system)

    assert delivered.status == :sent
    assert delivered.http_status == 202

    assert_receive {:webhook_post, headers, raw_body}, 1_000
    {"x-chainagent-signature", sig} = List.keyfind(headers, "x-chainagent-signature", 0)
    expected = :crypto.mac(:hmac, :sha256, "topsecret-key", raw_body) |> Base.encode16(case: :lower)
    assert sig == "sha256=#{expected}"

    # Configure Twilio -> live SMS queued and verify_code_preview is NOT leaked
    Application.put_env(:chainagent, :twilio,
      account_sid: "AC_TEST",
      auth_token: "TOKEN_TEST",
      from_number: "+15005550006"
    )

    assert {:ok, sms_res} =
             PushDispatcher.subscribe(
               %{"channel" => "sms", "destination" => "+14155550188"},
               person,
               skip_rate_limit: true
             )

    assert sms_res.preview_mode? == false
    assert is_nil(sms_res.verify_code_preview)
    assert sms_res.dispatch.status == :queued

    {:ok, sent_sms} =
      sms_res.dispatch
      |> Ash.Changeset.for_update(:deliver_push, %{}, actor: @system)
      |> Ash.update(actor: @system)

    assert sent_sms.status == :sent
    assert sent_sms.provider_ref == "SM_TEST_12345"

    assert_receive {:twilio_post, twilio_headers, form_body}, 1_000
    assert List.keyfind(twilio_headers, "authorization", 0) != nil
    assert form_body =~ "To=%2B14155550188"
    assert form_body =~ "From=%2B15005550006"
  end

  test "public GET /api/v1/heartbeat, /mcp/research tools/list (7 tools), and adaptive 30-120m cadence" do
    from = {198, 51, 100, 42}

    # Seed one sweep so live movers & events exist
    assert {:ok, _sweep} = DailySweep.run(trigger: :manual, bootstrap: false, skip_streams: true)

    hb_conn =
      conn(:get, "/api/v1/heartbeat?symbols=BTC,ETH,HYPE&limit=5")
      |> Map.put(:remote_ip, from)
      |> @endpoint.call([])

    assert hb_conn.status == 200
    body = Jason.decode!(hb_conn.resp_body)
    assert body["protocol"] == "chainagent.heartbeat.v1"
    assert body["has_updates"] == true
    assert body["recommended_next_poll_seconds"] in [1800, 3600]
    assert is_binary(body["cursor"])
    assert Enum.any?(body["market_pulse"]["hyperliquid"], &(&1["id"] == "HYPE"))

    # Quiet tape (no live movers & cursor in the future) -> 120m (7200s) fast-exit
    LiveQuotes.clear()
    LiveQuotes.put_cache(:hl_all, %{})
    LiveQuotes.put_cache(:pm_movers, [])
    future = DateTime.utc_now() |> DateTime.add(3600, :second) |> DateTime.to_iso8601()
    quiet = Heartbeat.public_digest(%{"since" => future})
    assert quiet.has_updates == false
    assert quiet.recommended_next_poll_seconds == 7200
    assert quiet.recommended_next_poll_minutes == 120

    # Public /mcp/research tools/list returns HTTP 200 and includes stream_heartbeat (7 public tools)
    list_rpc = %{"jsonrpc" => "2.0", "id" => 1, "method" => "tools/list"}

    list_resp =
      conn(:post, "/mcp/research", Jason.encode!(list_rpc))
      |> Map.put(:remote_ip, from)
      |> put_req_header("content-type", "application/json")
      |> put_req_header("accept", "application/json, text/event-stream")
      |> @endpoint.call([])

    assert list_resp.status == 200

    names =
      list_resp.resp_body
      |> Jason.decode!()
      |> get_in(["result", "tools"])
      |> Enum.map(& &1["name"])

    assert length(names) == 7
    assert "stream_heartbeat" in names

    call_rpc = %{
      "jsonrpc" => "2.0",
      "id" => 2,
      "method" => "tools/call",
      "params" => %{"name" => "stream_heartbeat", "arguments" => %{"input" => %{"limit" => 3}}}
    }

    call_resp =
      conn(:post, "/mcp/research", Jason.encode!(call_rpc))
      |> Map.put(:remote_ip, from)
      |> put_req_header("content-type", "application/json")
      |> put_req_header("accept", "application/json, text/event-stream")
      |> @endpoint.call([])

    assert call_resp.status == 200
    assert call_resp.resp_body =~ "chainagent.heartbeat.v1"
  end

  test "paired agent heartbeat check-in persists cursor/streak, generates action_items, pairs push tools, and emits SSE events" do
    {person, account} = person()
    {other, _other_account} = person()
    agent_actor = paired_agent(account)

    # Owner creates a chain and watches HYPE
    {:ok, chain} =
      Research.create_chain(
        %{title: "HYPE Perp Volume Surge", claim: "HYPE perp inflows push valuation higher"},
        actor: person
      )

    {:ok, _watch} =
      Research.add_watchlist_item(%{symbol: "HYPE", kind: :perp, source: :manual}, actor: person)

    assert {:ok, _sweep} = DailySweep.run(trigger: :manual, bootstrap: false, skip_streams: true)

    # First paired check-in sees HYPE mover and returns route_signal action_item
    assert {:ok, 200, first} =
             SignalsAgent.run(
               :stream_heartbeat_checkin,
               %{"client_name" => "claude-code", "cadence_minutes" => 30},
               agent_actor
             )

    assert first.has_updates == true
    assert first.agent_status.check_in_count == 1
    assert first.agent_status.cadence_minutes == 30
    assert first.agent_status.client_name == "claude-code"
    assert first.counts.watchlist_matches >= 1

    assert Enum.any?(first.action_items, fn item ->
             item.tool == "chains_route_signal" and item.args.chain == chain.id
           end)

    # Second check-in increments streak and advances cursor cleanly
    assert {:ok, 200, second} =
             SignalsAgent.run(
               :stream_heartbeat_checkin,
               %{"client_name" => "claude-code", "signals_routed" => 1},
               agent_actor
             )

    assert second.agent_status.check_in_count == 2
    assert second.agent_status.signals_routed == 1

    # Owner can list heartbeats; other user sees none
    assert {:ok, [hb]} = Research.list_my_agent_heartbeats(actor: person)
    assert hb.check_in_count == 2
    assert {:ok, []} = Research.list_my_agent_heartbeats(actor: other)

    # Paired agent push subscribe (idempotent) + push mine (masked, owner-isolated)
    op_id = Ecto.UUID.generate()

    assert {:ok, 201, sub_resp} =
             SignalsAgent.run(
               :markets_push_subscribe,
               %{
                 "channel" => "telegram",
                 "destination" => "@trader_bot",
                 "cadence" => "every_2h",
                 "topics" => "BTC,HYPE",
                 "operation_id" => op_id
               },
               agent_actor
             )

    assert sub_resp.outcome == "accepted"
    assert sub_resp.subscription.destination_masked == "@tr•••ot"

    # Duplicate retry returns duplicate
    assert {:ok, 200, %{outcome: "duplicate"}} =
             SignalsAgent.run(
               :markets_push_subscribe,
               %{
                 "channel" => "telegram",
                 "destination" => "@trader_bot",
                 "cadence" => "every_2h",
                 "topics" => "BTC,HYPE",
                 "operation_id" => op_id
               },
               agent_actor
             )

    assert {:ok, 200, mine} = SignalsAgent.run(:markets_push_mine, %{}, agent_actor)
    assert length(mine.subscriptions) == 1
    assert length(mine.dispatches) >= 1
    refute Jason.encode!(mine) =~ "@trader_bot"

    # Feed SSE topics & heard/2 handle sweep_complete and alert_triggered without leaking words
    {:ok, feed} = Feed.open(agent_actor)
    topics = Feed.topics(feed)
    assert PushDispatcher.signals_topic() in topics
    assert PushDispatcher.alerts_topic(person.human_account_id) in topics

    now = DateTime.utc_now()

    {:ok, [sweep_ev], _feed} =
      Feed.heard(feed, %{
        topic: PushDispatcher.signals_topic(),
        event: "sweep_complete",
        payload: %{id: Ecto.UUID.generate(), items_gathered: 4, at: now}
      })

    assert sweep_ev.kind == "signal_sweep"
    assert sweep_ev.read == "GET /api/v1/heartbeat"

    {:ok, [alert_ev], _feed} =
      Feed.heard(feed, %{
        topic: PushDispatcher.alerts_topic(person.human_account_id),
        event: "alert_triggered",
        payload: %{id: "a1", rule_id: "r1", event_type: "alert.price_above", at: now}
      })

    assert alert_ev.kind == "alert_triggered"
    assert alert_ev.read == "POST /api/v1/alerts/mine"

    # Active push subscription receives AlertEvaluator fan-out
    {:ok, verified_sub} =
      PushDispatcher.verify(
        sub_resp.subscription.id,
        Research.get_push_subscription!(sub_resp.subscription.id, actor: @system).verify_code
      )

    assert verified_sub.status == :active

    {:ok, _rule} =
      Research.create_alert_rule(
        %{
          name: "HYPE break 30",
          kind: :price_above,
          venue: :hyperliquid,
          symbol: "HYPE",
          threshold: Decimal.new("30")
        },
        actor: person
      )

    assert {:ok, 1} = AlertEvaluator.evaluate_all(now: DateTime.utc_now())

    {:ok, dispatches} =
      Research.list_subscription_dispatches(verified_sub.id, actor: @system)

    assert Enum.any?(dispatches, &(&1.event_type == "push.alert" and &1.headline =~ "HYPE"))
  end

  test "Polymarket sports/esports filter rejects Counter-Strike and ATP tennis while keeping macro and crypto markets" do
    alias Chainagent.Research.Polymarket

    assert Polymarket.sports_or_esports?(%{
             slug: "cs2-tdp-bar2-2026-12-07",
             name: "Counter-Strike: Turma do Pagode vs BARCA (BO3) - ESL Challenger League"
           })

    assert Polymarket.sports_or_esports?(%{
             slug: "atp-moriya-bax-2026-12-07",
             name: "Nonthaburi 3: Hiroki Moriya vs Florent Bax"
           })

    assert Polymarket.sports_or_esports?(%{
             publisher: "Polymarket",
             url: "https://polymarket.com/market/cs2-tdp-bar2-2026-12-07?day=2026-12-08",
             title: "Polymarket: Counter-Strike: Turma do Pagode vs BARCA (BO3)"
           })

    refute Polymarket.sports_or_esports?(%{
             slug: "tesla-spacex-merger-2026",
             name: "Tesla and SpaceX merger officially announced by December?"
           })

    refute Polymarket.sports_or_esports?(%{
             slug: "fed-rate-cut-december",
             name: "Will the Fed cut rates by 25 bps in December?"
           })
  end

  defp restore_env(app, key, nil), do: Application.delete_env(app, key)
  defp restore_env(app, key, value), do: Application.put_env(app, key, value)
end
