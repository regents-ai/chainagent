defmodule ChainagentWeb.JevCostPrivacyTest do
  # Invariant: what Jev's answers cost is the admins' alone. Once Jev has labelled
  # an item a public chain cites, at a cost carrying a marker figure:
  # - no read of the site's API, hosted tools or pages, by a visitor, a signed-in
  #   person or their paired agent, answers a cost or the figure;
  # - the record of answers, and the day's total, refuse every reader but an
  #   admin, through the resource itself;
  # - an admin reads the day's total on the Streams page.
  # The sign-in service is stubbed as in chains_api_test.exs; Jev is `Jev` below,
  # a local server; no test calls the real one.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3, read_body: 1]
  import Chainagent.ResearchFixtures

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.Actors.System
  alias Chainagent.{Repo, Research}
  alias Chainagent.Research.{LabelAnswer, Lake, Slice, Source}

  @endpoint ChainagentWeb.Endpoint
  @figure "0.000173"

  defmodule Jev do
    # Answers every question "fact_event", at the marker cost.
    @moduledoc false
    @behaviour Plug

    @impl true
    def init(opts), do: opts

    @impl true
    def call(conn, _opts) do
      answer = %{
        "model" => "jev-test",
        "answers" => %{
          "label" => %{"choice" => "fact_event"},
          "hype" => %{"choice" => "0"},
          "fact" => %{"choice" => "3"},
          "signal" => %{"choice" => "1"}
        },
        "usage" => %{"input_tokens" => 1, "output_tokens" => 1, "cost" => 0.000173}
      }

      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, JSON.encode!(answer))
    end
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    restore(:regent_agents, :req_options, plug: {Req.Test, RegentAgents.Broker})

    Req.Test.stub(RegentAgents.Broker, fn conn ->
      {:ok, body, conn} = read_body(conn)
      wallet = Jason.decode!(body)["headers"]["x-agent-wallet-address"]

      Req.Test.json(conn, %{
        code: "http_envelope_valid",
        data: %{
          verified: true,
          walletAddress: wallet,
          agentBook: nil,
          agentRegistration: nil,
          principal: %{kind: "wallet", wallet_address: wallet, chain_id: 8453, audience: "chainagent"}
        }
      })
    end)

    jev = start_supervised!({Bandit, plug: Jev, ip: :loopback, port: 0, startup_log: false})
    {:ok, {_ip, port}} = ThousandIsland.listener_info(jev)
    restore(:regent_jev, :endpoint, "http://127.0.0.1:#{port}/")
    restore(:regent_jev, :api_key, "test-key")

    {person, account} = person()
    item = collect!()
    chain = chain!(person)
    evidence!(chain.id, person, %{sources: [%{url: item.url, title: item.title}]})
    {:ok, _public} = publish(chain.id, person)

    AshOban.Test.schedule_and_run_triggers({Source, :label})
    assert Ash.get!(Source, item.id, actor: %System{}).label == :fact

    %{
      from: {10, :rand.uniform(250), :rand.uniform(250), :rand.uniform(250)},
      person: person,
      account: account,
      agent: paired_agent(account),
      chain: chain,
      item: item
    }
  end

  test "no API read, hosted tool or page answers what Jev's answer cost", ctx do
    reads = [
      "/api/v1/lake?slice=day",
      "/api/v1/lake/feed?slice=day",
      "/api/v1/sources/#{ctx.item.id}",
      "/api/v1/sources?url=#{URI.encode_www_form(ctx.item.url)}"
    ]

    # Each read as a visitor and as the paired agent; a chain is read signed only.
    answers =
      Enum.flat_map(reads, &[{&1, public(ctx.from, &1)}, {&1, signed(ctx.from, ctx.agent, &1)}]) ++
        [{"chain", signed(ctx.from, ctx.agent, "/api/v1/chains/#{ctx.chain.id}")}]

    for {path, answer} <- answers do
      assert answer.status == 200, path
      assert answer.resp_body =~ ctx.item.id, path
      refute_cost(answer.resp_body, path)
    end

    for {tool, input} <- [
          {"sources_get", %{source: ctx.item.id}},
          {"sources_find", %{url: ctx.item.url}},
          {"lake_list", %{slice: "day"}},
          {"lake_feed", %{slice: "day"}},
          {"chains_get", %{chain: ctx.chain.id}}
        ] do
      result = mcp(ctx.from, ctx.agent, tool, input)
      refute result["isError"], tool
      refute_cost(Jason.encode!(result), tool)
    end

    for conn <- [visitor(), signed_in(ctx.account)],
        path <- ["/lake", "/feed", "/feed?view=edition", "/sources/#{ctx.item.id}"] do
      {:ok, view, _html} = live(conn, path)
      refute render(view) =~ @figure, path
    end

    # The Streams page, and its day total, are not the person's.
    refute signed_in(ctx.account) |> get("/admin/streams") |> html_response_or_none() =~
             "streams-jev-today"
  end

  test "the answers and the day's total refuse every reader but an admin", ctx do
    slice = Slice.at(:day, DateTime.utc_now())

    for actor <- [nil, ctx.person, ctx.agent, %System{}] do
      refute match?({:ok, [_ | _]}, Ash.read(LabelAnswer, actor: actor)), inspect(actor)
      assert {:error, _forbidden} = Lake.jev_cost(slice, actor), inspect(actor)
    end

    # A person named an admin only on a team page counts, never by asking.
    as_person = %RegentAgents.Person{privy_user_id: ctx.account.privy_user_id}
    assert {:error, _forbidden} = Lake.jev_cost(slice, as_person)

    restore(:regent_agents, :admins, [ctx.account.privy_user_id])
    admin = %RegentAgents.Person{privy_user_id: ctx.account.privy_user_id, role: :admin}
    assert {:ok, [%{outcome: :labelled}]} = Ash.read(LabelAnswer, actor: admin)
    assert {:ok, total} = Lake.jev_cost(slice, admin)
    assert Decimal.equal?(total, @figure)
  end

  defp refute_cost(body, where) do
    refute body =~ @figure, where
    refute body =~ "cost", where
  end

  defp html_response_or_none(%{status: 200} = conn), do: conn.resp_body
  defp html_response_or_none(_refused), do: ""

  defp collect! do
    Research.collect_source!(
      %{
        url: "https://harbour.example.com/" <> Ecto.UUID.generate(),
        title: "Port strike ends",
        publisher: "Harbour Post",
        summary: "The strike ended at noon.",
        published_at: DateTime.utc_now()
      },
      actor: %System{}
    )
  end

  defp visitor do
    build_conn()
    |> put_req_header("accept", "text/html")
    |> Plug.Conn.put_private(:live_view_connect_info, %{})
  end

  defp signed_in(account) do
    {:bootstrap, claim} = SessionAuthority.renew(nil)
    {:ok, :bind, claim} = SessionAuthority.sign_in(claim, account.id)
    Plug.Test.init_test_session(visitor(), SessionAuthority.session(claim))
  end

  defp signed(from, agent, path) do
    build_conn(:get, path, nil)
    |> Map.put(:remote_ip, from)
    |> put_req_header("x-siwa-signature", "fixture-proof")
    |> put_req_header("x-agent-wallet-address", agent.wallet_address)
    |> @endpoint.call([])
  end

  defp public(from, path) do
    build_conn(:get, path, nil)
    |> Map.put(:remote_ip, from)
    |> @endpoint.call([])
  end

  defp mcp(from, agent, tool, input) do
    call = %{
      "jsonrpc" => "2.0",
      "id" => 1,
      "method" => "tools/call",
      "params" => %{"name" => tool, "arguments" => %{"input" => input}}
    }

    build_conn(:post, "/mcp", Jason.encode!(call))
    |> Map.put(:remote_ip, from)
    |> put_req_header("content-type", "application/json")
    |> put_req_header("accept", "application/json, text/event-stream")
    |> put_req_header("x-siwa-signature", "fixture-proof")
    |> put_req_header("x-agent-wallet-address", agent.wallet_address)
    |> @endpoint.call([])
    |> then(&Jason.decode!(&1.resp_body))
    |> Map.fetch!("result")
  end

  defp restore(app, key, value) do
    old = Application.fetch_env(app, key)
    Application.put_env(app, key, value)

    on_exit(fn ->
      case old do
        {:ok, value} -> Application.put_env(app, key, value)
        :error -> Application.delete_env(app, key)
      end
    end)
  end
end
