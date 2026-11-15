defmodule ChainagentWeb.KeepPrivacyTest do
  # Invariant: a keep's reason is its owner's alone. A reason carrying a marker,
  # kept through every agent door and steered on Yours:
  # - reaches no page a visitor or another person opens, in either of the Feed's
  #   views, and no read of the site's API or hosted tools by anyone else or
  #   their agent;
  # - is never copied into the node a keep places, and a keep changes no public
  #   figure;
  # - is never sent to Jev, nor is a link only a private chain cites, and is never
  #   written to a log line at production's level;
  # - is redacted wherever a keep is inspected.
  # Its owner reads it on Yours and through their own agent.
  # The sign-in service is stubbed as in chains_api_test.exs; Jev is `Jev` below,
  # a local server; no test calls the real one.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3, read_body: 1]
  import Chainagent.ResearchFixtures

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.Actors.System
  alias Chainagent.{Repo, Research}
  alias Chainagent.Research.Source

  @endpoint ChainagentWeb.Endpoint
  @marker "QZX7731MARK"

  defmodule Jev do
    # Answers every question "signal_early_sign", telling the test what it was sent.
    @moduledoc false
    @behaviour Plug

    @impl true
    def init(test), do: test

    @impl true
    def call(conn, test) do
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:jev, body})

      answer = %{
        "model" => "jev-test",
        "answers" => %{"label" => %{"choice" => "signal_early_sign"}},
        "usage" => %{"input_tokens" => 1, "output_tokens" => 1, "cost" => 0.0001}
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

    jev = start_supervised!({Bandit, plug: {Jev, self()}, ip: :loopback, port: 0, startup_log: false})
    {:ok, {_ip, port}} = ThousandIsland.listener_info(jev)
    restore(:regent_jev, :endpoint, "http://127.0.0.1:#{port}/")
    restore(:regent_jev, :api_key, "test-key")

    {person, account} = person()
    {stranger, stranger_account} = person()

    %{
      from: {10, :rand.uniform(250), :rand.uniform(250), :rand.uniform(250)},
      person: person,
      account: account,
      agent: paired_agent(account),
      stranger: stranger,
      stranger_account: stranger_account,
      theirs: paired_agent(stranger_account),
      chain: chain!(person),
      placed: collect!("Port strike ends"),
      loose: collect!("Ships queue at the harbour")
    }
  end

  test "a reason reaches no other person's page or read, no node and no public figure", ctx do
    before = public_figures(ctx.from)
    keep_both!(ctx)

    # Kept, placed and loose: the Lake's and the Feed's figures are as they were,
    # but for the one public chain that placed an item, once published.
    assert public_figures(ctx.from) == before
    {:ok, _public} = publish(ctx.chain.id, ctx.person)

    {:ok, %{keeps: [_, _] = keeps}} = Research.my_keeps(%{}, actor: ctx.agent)
    [placed] = Enum.filter(keeps, & &1.node_id)
    node = Research.get_node!(placed.node_id, actor: ctx.person)
    assert {node.title, node.comment} == {ctx.placed.title, nil}

    for conn <- [visitor(), signed_in(ctx.stranger_account)] do
      for path <- [
            "/chains/#{ctx.chain.id}",
            "/lake",
            "/feed",
            "/feed?view=edition",
            "/feed?view=canvas",
            "/feed?view=river",
            "/sources/#{ctx.placed.id}",
            "/sources/#{ctx.loose.id}",
            "/yours",
            "/yours?view=edition",
            "/yours?view=canvas",
            "/yours?view=river"
          ] do
        html = page(conn, path)
        refute html =~ @marker, path
      end

      assert page(conn, "/chains/#{ctx.chain.id}") =~ ctx.placed.title
      assert page(conn, "/lake") =~ ctx.loose.title

      {:ok, view, _html} = live(conn, "/explore")
      found = view |> form("#explore-search", %{link: ctx.placed.url}) |> render_change()
      assert found =~ "/sources/#{ctx.placed.id}"
      refute found =~ @marker
    end

    for path <- [
          "/api/v1/lake?slice=day",
          "/api/v1/lake/feed?slice=day",
          "/api/v1/chains",
          "/api/v1/sources/#{ctx.placed.id}",
          "/api/v1/sources/#{ctx.loose.id}",
          "/api/v1/sources?url=#{URI.encode_www_form(ctx.placed.url)}"
        ] do
      answer = public(ctx.from, path)
      assert answer.status == 200, path
      refute answer.resp_body =~ @marker, path
    end

    # Another person's agent, through both doors, and the person themselves.
    for {method, path, body} <- [
          {:get, "/api/v1/chains/#{ctx.chain.id}", nil},
          {:post, "/api/v1/chains/#{ctx.chain.id}/revisions", %{}},
          {:post, "/api/v1/keeps/mine", %{}},
          {:post, "/api/v1/lake/changes", %{}}
        ] do
      answer = signed(ctx.from, ctx.theirs, method, path, body)
      assert answer.status == 200, path
      refute answer.resp_body =~ @marker, path
    end

    for {tool, input} <- [
          {"chains_get", %{chain: ctx.chain.id}},
          {"keeps_mine", %{}},
          {"lake_changes", %{}},
          {"lake_list", %{}}
        ] do
      refute inspect(mcp(ctx.from, ctx.theirs, tool, input)) =~ @marker, tool
    end

    assert Research.get_keep(placed.id, actor: ctx.stranger) == {:ok, nil}
    slice = Chainagent.Research.Slice.at(:day, DateTime.utc_now())

    assert {:ok, %{results: []}} =
             Research.list_keeps_in_slice(slice.starts_at, slice.ends_at,
               page: [limit: 5],
               actor: ctx.stranger
             )

    # A keep inspected anywhere hides its reason.
    refute inspect(Research.get_keep!(placed.id, actor: ctx.person)) =~ @marker

    # Its owner reads it on Yours and through their own agent.
    assert page(signed_in(ctx.account), "/yours") =~ @marker
    assert page(signed_in(ctx.account), "/yours?view=edition") =~ @marker
    assert page(signed_in(ctx.account), "/yours?view=river") =~ @marker
    # The canvas shows no keep's reason, even to its owner.
    refute page(signed_in(ctx.account), "/yours?view=canvas") =~ @marker
    assert inspect(mcp(ctx.from, ctx.agent, "keeps_mine", %{})) =~ @marker
  end

  test "a reason is never sent to Jev, nor a link only a private chain cites", ctx do
    keep_both!(ctx)

    # A link only the person's private chain cites, kept too, stays out of the Lake.
    own = source(%{title: "My own find"})
    evidence!(ctx.chain.id, ctx.person, %{sources: [own]})
    kept = Research.get_source_by_url!(own.url, actor: ctx.person)
    Research.agent_keep!(keep_input(kept, nil), actor: ctx.agent)

    AshOban.Test.schedule_and_run_triggers({Source, :label})
    sent = asked_of_jev()
    assert length(sent) == 2
    for body <- sent, do: refute(body =~ @marker or body =~ "My own find")
  end

  test "a reason is never written to a log line at production's level", ctx do
    log =
      at_production_level(fn ->
        keep_both!(ctx)

        assert %{"content" => [_]} =
                 mcp(ctx.from, ctx.agent, "keeps_keep", keep_input(ctx.loose, nil))

        # Refused, through both doors: a reason it may not hold, and a removed keep.
        assert signed(ctx.from, ctx.agent, :post, "/api/v1/keeps", %{
                 keep_input(ctx.placed, ctx.chain)
                 | reason: "#{@marker}\u0007"
               }).status == 422

        assert %{"isError" => true} =
                 mcp(ctx.from, ctx.agent, "keeps_keep", %{
                   keep_input(ctx.placed, ctx.chain)
                   | reason: String.duplicate(@marker, 30)
                 })

        for {path, body} <- [{"/api/v1/keeps/mine", %{}}, {"/api/v1/lake/changes", %{}}] do
          assert signed(ctx.from, ctx.agent, :post, path, body).status == 200
        end

        assert %{"content" => [_]} = mcp(ctx.from, ctx.agent, "lake_changes", %{})

        # Steered on Yours, and undone.
        {:ok, view, _html} = live(signed_in(ctx.account), "/yours")
        {:ok, %{keeps: keeps}} = Research.my_keeps(%{}, actor: ctx.agent)

        for %{id: id} <- keeps do
          view |> element("#keep-#{id}-approve") |> render_click()
          view |> element("#keep-#{id}-undo") |> render_click()
          view |> element("#keep-#{id}-remove") |> render_click()
          view |> element("#keep-#{id}-undo") |> render_click()
        end

        [%{id: id} | _] = keeps
        other = chain!(ctx.person, %{title: "Shipping", claim: "Shipping slowed."})
        {:ok, view, _html} = live(signed_in(ctx.account), "/yours")
        view |> form("#keep-#{id}-move", %{chain: other.id}) |> render_change()
        refute has_element?(view, "#yours-notice")

        Oban.drain_queue(queue: :lake_labels)
        {:ok, _public} = publish(ctx.chain.id, ctx.person)
      end)

    # The lines were written, through both doors and the page, and none carries the reason.
    for surface <- ["agent_http", "mcp", "page"], do: assert(log =~ "surface=#{surface}")
    assert log =~ "action keep.agent_keep"
    refute log =~ @marker
  end

  # The loose keep, then the placed one through the other door.
  defp keep_both!(ctx) do
    assert %{"outcome" => "accepted"} =
             json(signed(ctx.from, ctx.agent, :post, "/api/v1/keeps", keep_input(ctx.loose, nil)))

    placed =
      ctx.placed
      |> keep_input(ctx.chain)
      |> Map.delete(:chain)
      |> Map.put(:expected_revision, revision(ctx.chain.id))

    answer = signed(ctx.from, ctx.agent, :post, "/api/v1/chains/#{ctx.chain.id}/keeps", placed)
    assert %{"outcome" => "accepted", "node_id" => node_id} = json(answer)
    assert node_id
  end

  defp keep_input(item, chain) do
    %{
      source: item.id,
      chain: chain && chain.id,
      reason: "#{@marker} bears on the claim that prices rose",
      operation_id: Ecto.UUID.generate()
    }
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  # What anyone reads of the Lake and the Feed for the day.
  defp public_figures(from) do
    for path <- ["/api/v1/lake?slice=day", "/api/v1/lake/feed?slice=day"],
        do: json(public(from, path))
  end

  defp asked_of_jev do
    receive do
      {:jev, body} -> [body | asked_of_jev()]
    after
      0 -> []
    end
  end

  # Runs `fun` with the site logging at production's level, `:info`, and answers
  # every line written meanwhile; the site's own handlers stay quiet.
  defp at_production_level(fun) do
    level = Logger.level()
    quiet = for id <- :logger.get_handler_ids(), id != :default, do: id
    levels = Map.new(quiet, &{&1, elem(:logger.get_handler_config(&1), 1).level})
    for id <- quiet, do: :ok = :logger.update_handler_config(id, :level, :none)
    Logger.configure(level: :info)

    try do
      capture_log([level: :info], fun)
    after
      Logger.configure(level: level)
      for {id, old} <- levels, do: :logger.update_handler_config(id, :level, old)
    end
  end

  defp collect!(title) do
    Research.collect_source!(
      %{
        url: "https://harbour.example.com/" <> Ecto.UUID.generate(),
        title: title,
        publisher: "Harbour Post",
        summary: "The strike ended at noon.",
        published_at: ~U[2026-11-02 09:00:00Z]
      },
      actor: %System{}
    )
  end

  defp page(conn, path) do
    {:ok, view, _html} = live(conn, path)
    render(view)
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

  defp signed(from, agent, method, path, body) do
    build_conn(method, path, body && Jason.encode!(body))
    |> Map.put(:remote_ip, from)
    |> then(&if(body, do: put_req_header(&1, "content-type", "application/json"), else: &1))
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
    |> json()
    |> Map.fetch!("result")
  end

  defp json(conn), do: Jason.decode!(conn.resp_body)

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
