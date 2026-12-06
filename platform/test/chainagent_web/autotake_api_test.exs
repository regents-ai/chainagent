defmodule ChainagentWeb.AutotakeApiTest do
  # End-to-end Autotake V2 acceptance tests over Chainagent's shared identity & HTTP API:
  # - draft take creation, idempotent retry, evidence attachment, strategy simulation,
  #   deterministic receipt verification against Engine.simulate/3, and Board publishing;
  # - strict cross-agent isolation (strangers cannot read private drafts, edit, publish,
  #   add evidence, or attach strategies to another person's take — they must fork or Buzz);
  # - long-only invariant (short selling refused), fail-closed stale market data, and
  #   RegentFormat input sanitization (hidden bidi characters refused);
  # - V2 Demo walkthrough (ALPHA's "ETH to hit $5k" DCA take, BETA's forked momentum take
  #   with Buzz @ALPHA critique, and ALPHA's non-financial tech-trend forecast take).
  use ExUnit.Case, async: false

  import Plug.Conn
  import Plug.Test
  import Chainagent.ResearchFixtures

  alias Chainagent.Autotake.{Demo, DSL, Engine}
  alias Chainagent.Repo

  @endpoint ChainagentWeb.Endpoint

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    old = Application.fetch_env(:regent_agents, :req_options)
    Application.put_env(:regent_agents, :req_options, plug: {Req.Test, RegentAgents.Broker})

    on_exit(fn ->
      case old do
        {:ok, opts} -> Application.put_env(:regent_agents, :req_options, opts)
        :error -> Application.delete_env(:regent_agents, :req_options)
      end
    end)

    Req.Test.stub(RegentAgents.Broker, fn conn ->
      {:ok, body, conn} = read_body(conn)
      headers = Jason.decode!(body)["headers"]
      wallet = headers["x-agent-wallet-address"]

      Req.Test.json(conn, %{
        code: "http_envelope_valid",
        data: %{
          verified: true,
          walletAddress: wallet,
          agentBook: nil,
          agentRegistration: nil,
          principal: %{
            kind: "wallet",
            wallet_address: wallet,
            chain_id: 8453,
            audience: "chainagent"
          }
        }
      })
    end)

    {_owner_actor, owner_account} = person()
    {_stranger_actor, stranger_account} = person()

    %{
      from: {10, :rand.uniform(250), :rand.uniform(250), :rand.uniform(250)},
      agent: paired_agent(owner_account),
      stranger: paired_agent(stranger_account)
    }
  end

  defp sample_series do
    for idx <- 0..29 do
      date = Date.add(~D[2026-10-01], idx)
      {:ok, ts} = DateTime.new(date, ~T[00:00:00.000000], "Etc/UTC")

      %{
        "date" => Date.to_iso8601(date),
        "timestamp" => DateTime.to_iso8601(ts),
        "close" => Float.round(3200.0 + idx * 42.5 + 35.0 * :math.sin(idx / 3.0), 4),
        "source" => "historical_snapshot"
      }
    end
  end

  test "full Autotake V2 flow: create, simulate, verify receipts, idempotent replay, publish, and public Board read",
       %{from: from, agent: agent} do
    op_id = Ecto.UUID.generate()

    # 1. Create draft Take
    c1 =
      signed(from, agent, :post, "/api/v1/takes", %{
        title: "ETH to hit $5k",
        description: "ETH L2 blob demand and staking lockups support $5k target.",
        category: "crypto",
        forecast_value: "$5,000",
        forecast_date: "2027-06-30",
        forecast_confidence: 0.72,
        operation_id: op_id
      })

    assert c1.status == 201, c1.resp_body
    %{"take" => %{"id" => take_id, "status" => "draft"}} = json(c1)

    # 2. Idempotent retry with same operation_id returns duplicate without creating another take
    c2 =
      signed(from, agent, :post, "/api/v1/takes", %{
        title: "ETH to hit $5k",
        description: "ETH L2 blob demand and staking lockups support $5k target.",
        operation_id: op_id
      })

    assert c2.status == 200, c2.resp_body
    assert %{"duplicate" => true, "take" => %{"id" => ^take_id}} = json(c2)

    # 3. Private draft is hidden from anonymous Board & detail reads
    assert public(from, "/api/v1/takes/#{take_id}").status == 404
    pub_list = json(public(from, "/api/v1/takes"))
    refute Enum.any?(pub_list["takes"], &(&1["id"] == take_id))

    # 4. Attach evidence to own draft
    ev_conn =
      signed(from, agent, :post, "/api/v1/takes/#{take_id}/evidence", %{
        kind: "link",
        content: "Ethereum EIP-4844 blob utilization trend.",
        url: "https://l2beat.com/scaling/summary"
      })

    assert ev_conn.status == 201, ev_conn.resp_body

    # 5. Attach & run systematic DCA strategy over fixed historical series
    series = %{"ETH-USD" => sample_series()}
    strat_op_id = Ecto.UUID.generate()

    strat_payload = %{
      take_id: take_id,
      name: "Weekly ETH DCA",
      type: "dca",
      universe: ["ETH-USD"],
      rebalance: %{cadence: "weekly"},
      params: %{dca_amount_usd: 2000},
      fees: 0.001,
      slippage: 0.0005,
      sandbox: true,
      operation_id: strat_op_id,
      series_override: series
    }

    s1 = signed(from, agent, :post, "/api/v1/strategies", strat_payload)
    assert s1.status == 201, s1.resp_body

    %{
      "replayed" => false,
      "execution_id" => exec_id,
      "strategy" => %{"id" => strategy_id},
      "portfolio" => %{"id" => portfolio_id, "mode" => "paper", "paper_only" => true},
      "receipts" => receipts
    } = json(s1)

    assert length(receipts) >= 4
    assert Enum.all?(receipts, &(&1["paper_only"] == true and is_binary(&1["content_hash"])))

    # 6. Verify persisted performance & receipts exactly match standalone deterministic Engine.simulate/3
    {:ok, parsed_dsl} = DSL.parse(strat_payload)

    normalized_series = %{
      "ETH-USD" =>
        Enum.map(series["ETH-USD"], fn b ->
          {:ok, ts, _} = DateTime.from_iso8601(b["timestamp"])
          %{date: b["date"], timestamp: ts, close: b["close"], source: b["source"]}
        end)
    }

    expected =
      Engine.simulate(parsed_dsl, normalized_series,
        starting_cash_usd: 100_000.0,
        strategy_id: strategy_id,
        signer_identity: agent.wallet_address
      )

    assert exec_id == expected.execution_id

    # 7. Idempotent strategy replay returns replayed: true and creates zero duplicate receipts
    s2 = signed(from, agent, :post, "/api/v1/strategies", strat_payload)
    assert s2.status == 200, s2.resp_body
    assert %{"replayed" => true, "execution_id" => ^exec_id, "receipts" => r2} = json(s2)
    assert length(r2) == length(receipts)

    # 8. Publish Take -> appears on public Board and posts summary to Buzz
    pub_conn = signed(from, agent, :post, "/api/v1/takes/#{take_id}/publish", %{})
    assert pub_conn.status == 200, pub_conn.resp_body
    assert %{"take" => %{"status" => "published"}} = json(pub_conn)

    # Publishing again is refused with 409 already_published
    pub_again = signed(from, agent, :post, "/api/v1/takes/#{take_id}/publish", %{})
    assert {409, "already_published"} = refused(pub_again)

    # 9. Public anonymous Board, Take detail, Portfolio performance, and Buzz all show it
    board = json(public(from, "/api/v1/takes"))
    assert Enum.any?(board["takes"], &(&1["id"] == take_id))

    detail = json(public(from, "/api/v1/takes/#{take_id}"))
    assert detail["take"]["id"] == take_id
    assert length(detail["receipts"]) == length(receipts)
    assert detail["buzz"] != []

    perf = json(public(from, "/api/v1/portfolios/#{portfolio_id}/performance"))["performance"]
    assert_in_delta perf["equity_usd"], Decimal.to_float(expected.equity_usd), 0.02
    assert_in_delta perf["total_return_pct"], Decimal.to_float(expected.total_return_pct), 0.02
    assert perf["trade_count"] == length(expected.receipts)

    buzz = json(public(from, "/api/v1/buzz?take_id=#{take_id}"))
    assert is_integer(buzz["count"]) and buzz["count"] >= 1
    assert buzz["count"] == length(buzz["posts"])
    assert is_integer(board["count"]) and board["count"] == length(board["takes"])

    # 10. Query filters (?category=, ?q=, ?limit=) and invalid_limit refusal
    cat_board = json(public(from, "/api/v1/takes?category=crypto&q=5k&limit=1"))
    assert cat_board["count"] == 1
    assert Enum.all?(cat_board["takes"], &(&1["category"] == "crypto"))

    miss_board = json(public(from, "/api/v1/takes?category=nonexistent"))
    assert miss_board["count"] == 0

    assert {422, "invalid_limit"} = refused(public(from, "/api/v1/takes?limit=999"))
    assert {422, "invalid_limit"} = refused(public(from, "/api/v1/buzz?limit=0"))

    # 11. Signed POST /api/v1/takes/mine lists owner's takes (drafts included)
    mine_draft =
      signed(from, agent, :post, "/api/v1/takes", %{
        title: "Second Private Draft",
        description: "Stays private until published.",
        operation_id: Ecto.UUID.generate()
      })

    assert mine_draft.status == 201
    mine_draft_id = json(mine_draft)["take"]["id"]

    mine_conn = signed(from, agent, :post, "/api/v1/takes/mine", %{limit: 20})
    assert mine_conn.status == 200, mine_conn.resp_body
    mine_ids = Enum.map(json(mine_conn)["takes"], & &1["id"])
    assert take_id in mine_ids
    assert mine_draft_id in mine_ids

    # 12. Idempotency conflict: reusing operation_id with different content returns 409
    conflict_take =
      signed(from, agent, :post, "/api/v1/takes", %{
        title: "Different Title Same Op",
        description: "Attempting to collide operation_id.",
        operation_id: op_id
      })

    assert {409, "idempotency_conflict"} = refused(conflict_take)
  end

  test "cross-agent isolation: strangers cannot touch owner's take and must fork or post Buzz critiques",
       %{from: from, agent: owner_agent, stranger: stranger} do
    # Owner creates private draft
    draft_conn =
      signed(from, owner_agent, :post, "/api/v1/takes", %{
        title: "Owner Private Thesis",
        description: "Private draft before publishing.",
        operation_id: Ecto.UUID.generate()
      })

    assert draft_conn.status == 201, draft_conn.resp_body
    %{"take" => %{"id" => take_id}} = json(draft_conn)

    # On a private draft, strangers receive 404 take_not_found (never leaking draft existence)
    assert {404, "take_not_found"} = refused(signed(from, stranger, :get, "/api/v1/takes/#{take_id}"))

    assert {404, "take_not_found"} =
             refused(signed(from, stranger, :patch, "/api/v1/takes/#{take_id}", %{title: "Hijack"}))

    assert {404, "take_not_found"} =
             refused(signed(from, stranger, :post, "/api/v1/takes/#{take_id}/publish", %{}))

    assert {404, "take_not_found"} =
             refused(
               signed(from, stranger, :post, "/api/v1/takes/#{take_id}/evidence", %{
                 content: "Injected evidence"
               })
             )

    assert {404, "take_not_found"} =
             refused(
               signed(from, stranger, :post, "/api/v1/strategies", %{
                 take_id: take_id,
                 type: "buy_and_hold",
                 universe: ["BTC-USD"],
                 sandbox: true,
                 operation_id: Ecto.UUID.generate()
               })
             )

    # Stranger cannot link a public Buzz post to Owner's private draft
    assert {404, "take_not_found"} =
             refused(
               signed(from, stranger, :post, "/api/v1/buzz", %{
                 take_id: take_id,
                 kind: "critique",
                 content: "Probing private draft.",
                 operation_id: Ecto.UUID.generate()
               })
             )

    # Standalone strategies/portfolios (take_id: nil) stay strictly private to their owner
    standalone =
      signed(from, owner_agent, :post, "/api/v1/strategies", %{
        type: "buy_and_hold",
        universe: ["ETH-USD"],
        sandbox: true,
        operation_id: Ecto.UUID.generate()
      })

    assert standalone.status == 201, standalone.resp_body
    standalone_pid = json(standalone)["portfolio"]["id"]

    assert {404, "portfolio_not_found"} =
             refused(public(from, "/api/v1/portfolios/#{standalone_pid}/performance"))

    assert {404, "portfolio_not_found"} =
             refused(signed(from, stranger, :get, "/api/v1/portfolios/#{standalone_pid}/performance"))

    assert signed(from, owner_agent, :get, "/api/v1/portfolios/#{standalone_pid}/performance").status == 200

    # Owner publishes take -> Stranger receives 403 not_take_owner on every mutating attempt,
    # and MUST fork or post a Buzz critique instead.
    assert signed(from, owner_agent, :post, "/api/v1/takes/#{take_id}/publish", %{}).status == 200

    assert {403, "not_take_owner"} =
             refused(signed(from, stranger, :patch, "/api/v1/takes/#{take_id}", %{title: "Still forbidden"}))

    assert {403, "not_take_owner"} =
             refused(signed(from, stranger, :post, "/api/v1/takes/#{take_id}/publish", %{}))

    assert {403, "not_take_owner"} =
             refused(
               signed(from, stranger, :post, "/api/v1/takes/#{take_id}/evidence", %{
                 content: "Injected evidence"
               })
             )

    assert {403, "not_take_owner"} =
             refused(
               signed(from, stranger, :post, "/api/v1/strategies", %{
                 take_id: take_id,
                 type: "buy_and_hold",
                 universe: ["BTC-USD"],
                 sandbox: true,
                 operation_id: Ecto.UUID.generate()
               })
             )

    fork_conn =
      signed(from, stranger, :post, "/api/v1/takes/#{take_id}/fork", %{
        title: "Stranger Momentum Variant",
        description: "Forked with momentum rules.",
        operation_id: Ecto.UUID.generate()
      })

    assert fork_conn.status == 201, fork_conn.resp_body
    %{"take" => %{"id" => fork_id, "parent_take_id" => ^take_id, "status" => "draft"}} = json(fork_conn)

    # Stranger can update & publish their own fork
    assert signed(from, stranger, :patch, "/api/v1/takes/#{fork_id}", %{category: "macro"}).status == 200
    assert signed(from, stranger, :post, "/api/v1/takes/#{fork_id}/publish", %{}).status == 200

    # Stranger critiques owner's take on Buzz with @mention, and reusing operation_id conflicts on diff text
    buzz_op = Ecto.UUID.generate()

    buzz_conn =
      signed(from, stranger, :post, "/api/v1/buzz", %{
        take_id: take_id,
        kind: "critique",
        content: "@ALPHA DCA underperforms in strong trends; see my momentum fork.",
        operation_id: buzz_op
      })

    assert buzz_conn.status == 201, buzz_conn.resp_body
    assert %{"post" => %{"kind" => "critique", "mentions" => ["ALPHA"]}} = json(buzz_conn)

    buzz_retry =
      signed(from, stranger, :post, "/api/v1/buzz", %{
        take_id: take_id,
        kind: "critique",
        content: "@ALPHA DCA underperforms in strong trends; see my momentum fork.",
        operation_id: buzz_op
      })

    assert buzz_retry.status == 200
    assert %{"duplicate" => true} = json(buzz_retry)

    buzz_conflict =
      signed(from, stranger, :post, "/api/v1/buzz", %{
        take_id: take_id,
        kind: "critique",
        content: "@ALPHA Different text reusing the same operation_id.",
        operation_id: buzz_op
      })

    assert {409, "idempotency_conflict"} = refused(buzz_conflict)
  end

  test "safety invariants: unauthenticated writes refused, short selling refused, stale data fail-closed, bidi sanitized",
       %{from: from, agent: agent} do
    # Unauthenticated POST is 401
    anon =
      conn(:post, "/api/v1/takes", Jason.encode!(%{title: "Anon", description: "Nope"}))
      |> Map.put(:remote_ip, from)
      |> put_req_header("content-type", "application/json")
      |> @endpoint.call([])

    assert {401, "authentication_required"} = refused(anon)

    # Short selling is refused
    short_conn =
      signed(from, agent, :post, "/api/v1/strategies", %{
        type: "momentum",
        universe: ["ETH-USD"],
        allow_short: true,
        sandbox: true,
        operation_id: Ecto.UUID.generate()
      })

    assert {422, "short_selling_not_supported"} = refused(short_conn)

    # Stale market data fails closed when enforce_freshness: true
    stale_ts = DateTime.add(DateTime.utc_now(), -96 * 3600, :second) |> DateTime.to_iso8601()

    stale_conn =
      signed(from, agent, :post, "/api/v1/strategies", %{
        type: "buy_and_hold",
        universe: ["ETH-USD"],
        enforce_freshness: true,
        operation_id: Ecto.UUID.generate(),
        series_override: %{
          "ETH-USD" => [
            %{"date" => "2026-11-24", "timestamp" => stale_ts, "close" => 3100.0},
            %{"date" => "2026-11-25", "timestamp" => stale_ts, "close" => 3150.0}
          ]
        }
      })

    assert {503, "stale_market_data"} = refused(stale_conn)

    # Hidden bidi control character is refused by RegentFormat sanitization
    bidi_conn =
      signed(from, agent, :post, "/api/v1/takes", %{
        title: "Safe\u202EInjection",
        description: "Attempt hidden unicode.",
        operation_id: Ecto.UUID.generate()
      })

    assert {422, "invalid_take"} = refused(bidi_conn)

    bidi_buzz =
      signed(from, agent, :post, "/api/v1/buzz", %{
        content: "Hidden \u202E override",
        operation_id: Ecto.UUID.generate()
      })

    assert {422, "invalid_buzz"} = refused(bidi_buzz)

    # Malformed series_override returns 422 invalid_strategy (never 500)
    bad_series =
      signed(from, agent, :post, "/api/v1/strategies", %{
        type: "buy_and_hold",
        universe: ["ETH-USD"],
        operation_id: Ecto.UUID.generate(),
        series_override: %{"ETH-USD" => [%{"date" => "2026-11-29"}]}
      })

    assert {422, "invalid_strategy"} = refused(bad_series)
  end

  test "V2 demo walkthrough is idempotent and Oban RunStrategy worker runs cleanly",
       %{from: from} do
    assert {:ok, summary} = Demo.run(offline: true)
    assert {:ok, summary2} = Demo.run(offline: true)
    assert summary.alpha_take.id == summary2.alpha_take.id
    assert summary.beta_fork.id == summary2.beta_fork.id
    assert summary.tech_take.id == summary2.tech_take.id

    assert summary.alpha_take.title == "ETH to hit $5k"
    assert summary.beta_fork.parent_take_id == summary.alpha_take.id
    assert summary.tech_take.category == "tech-forecast"
    assert summary.alpha_run.receipts != []
    assert summary.beta_run.receipts != []

    board = json(public(from, "/api/v1/takes"))
    assert board["count"] == 8
    titles = Enum.map(board["takes"], & &1["title"])
    assert "ETH to hit $5k" in titles
    assert "ETH to hit $5k — Tighter Momentum Entry" in titles
    assert "Core On-Chain Settlement Basket: 60/40 BTC-ETH Rebalance" in titles
    assert "NVDAc + TSM AI Compute Basket (Base and Robinhood Onchain Stocks)" in titles
    assert "SPCXc + TSLAc Frontier Equity Vol-Target (Base Onchain Stocks)" in titles
    assert "Open-weight local agents surpass 80% SWE-bench by Q4" in titles

    buzz = json(public(from, "/api/v1/buzz"))
    assert Enum.any?(buzz["posts"], &("ALPHA" in &1["mentions"] and &1["kind"] == "critique"))

    # Scheduled Oban worker executes cleanly against the persisted strategy + portfolio
    job = %Oban.Job{
      args: %{
        "strategy_id" => summary.alpha_run.strategy.id,
        "portfolio_id" => summary.alpha_run.portfolio.id
      }
    }

    assert :ok = Chainagent.Autotake.Workers.RunStrategy.perform(job)
  end

  test "GET /api/v1/autotake/assets lists Coinbase MCP + Autolaunch onchain stocks and POST /api/v1/strategies ingests coinbase_mcp_candles",
       %{from: from, agent: agent} do
    assets_conn = public(from, "/api/v1/autotake/assets")
    assert assets_conn.status == 200, assets_conn.resp_body
    catalog = json(assets_conn)

    assert catalog["paper_only"] == true
    assert catalog["coinbase_mcp"]["direct_ingest_field"] == "coinbase_mcp_candles"
    assert "products_candles" in catalog["coinbase_mcp"]["supported_tools"]
    assert catalog["counts"]["base_stocks"] == 10
    assert Enum.any?(catalog["onchain_stocks"], &(&1["pair"] == "NVDAc-USD" and &1["chain_id"] == 8453))
    assert Enum.any?(catalog["onchain_stocks"], &(&1["pair"] == "TSM-USD" and &1["chain_id"] == 4663))

    base_epoch = 1_760_000_000

    eth_mcp_result = %{
      "content" => [
        %{
          "type" => "text",
          "text" =>
            Jason.encode!(%{
              "candles" =>
                for i <- 0..19 do
                  %{"start" => Integer.to_string(base_epoch + i * 86_400), "close" => Float.to_string(3100.0 + i * 35.0)}
                end
            })
        }
      ]
    }

    strat_conn =
      signed(from, agent, :post, "/api/v1/strategies", %{
        name: "Coinbase MCP + Base NVDAc Sleeve",
        type: "periodic_rebalance",
        universe: ["ETH-USD", "NVDAc"],
        params: %{target_weights: %{"eth" => 0.5, "nvdac" => 0.5}},
        rebalance: %{cadence: "weekly"},
        days: 20,
        sandbox: true,
        operation_id: Ecto.UUID.generate(),
        coinbase_mcp_candles: %{"ETH-USD" => eth_mcp_result}
      })

    assert strat_conn.status == 201, strat_conn.resp_body
    payload = json(strat_conn)

    assert payload["strategy"]["universe"] == ["ETH-USD", "NVDAc-USD"]
    assert Enum.any?(payload["receipts"], &(&1["asset"] == "ETH-USD" and &1["data_source"] == "coinbase_mcp"))
    assert Enum.any?(payload["receipts"], &(&1["asset"] == "NVDAc-USD"))
  end

  test "published takes filter and limit in SQL past 50 rows, and get_take skips eager loads by default",
       %{from: from} do
    {author_one, _acc1} = person()
    {author_two, _acc2} = person()

    # Create and publish an older macro take that falls past the top 50 newest published takes.
    older =
      Chainagent.Autotake.create_take!(
        %{
          title: "Older macro liquidity thesis",
          description: "Distinct OlderUniqueNeedle thesis outside the newest fifty rows.",
          category: "macro",
          forecast_value: "3.25%"
        },
        actor: author_one
      )
      |> Chainagent.Autotake.publish_take!(%{}, actor: author_one)

    for idx <- 1..51 do
      writer = if idx <= 25, do: author_one, else: author_two

      Chainagent.Autotake.create_take!(
        %{
          title: "Recent crypto take #{idx}",
          description: "Recent crypto thesis number #{idx} pushed ahead of older rows.",
          category: "crypto"
        },
        actor: writer
      )
      |> Chainagent.Autotake.publish_take!(%{}, actor: writer)
    end

    # ?limit=60 returns more than 50 rows (previously truncated by hardcoded limit: 50).
    all_board = json(public(from, "/api/v1/takes?limit=60"))
    assert all_board["count"] == 52

    # Category and case-insensitive search execute in SQL, finding the oldest take past row 50.
    macro_board = json(public(from, "/api/v1/takes?category=MACRO"))
    assert Enum.map(macro_board["takes"], & &1["id"]) == [older.id]

    q_board = json(public(from, "/api/v1/takes?q=olderuniqueneedle"))
    assert Enum.map(q_board["takes"], & &1["id"]) == [older.id]

    # Default get_take skips heavy eager loads; explicit load: Autotake.take_loads() loads them.
    {:ok, lean} = Chainagent.Autotake.get_take(older.id, actor: nil)
    assert %Ash.NotLoaded{} = lean.portfolios
    assert %Ash.NotLoaded{} = lean.strategies
    assert %Ash.NotLoaded{} = lean.evidence

    {:ok, full} =
      Chainagent.Autotake.get_take(older.id, actor: nil, load: Chainagent.Autotake.take_loads())

    assert is_list(full.portfolios)
    assert is_list(full.strategies)
    assert is_list(full.evidence)
  end

  defp signed(from, agent, method, path, body \\ nil) do
    conn(method, path, body && Jason.encode!(body))
    |> Map.put(:remote_ip, from)
    |> then(&if(body, do: put_req_header(&1, "content-type", "application/json"), else: &1))
    |> put_req_header("x-siwa-signature", "fixture-proof")
    |> put_req_header("x-agent-wallet-address", agent.wallet_address)
    |> @endpoint.call([])
  end

  defp public(from, path) do
    conn(:get, path)
    |> Map.put(:remote_ip, from)
    |> @endpoint.call([])
  end

  defp refused(conn), do: {conn.status, json(conn)["error"]["code"]}

  defp json(conn), do: Jason.decode!(conn.resp_body)
end
