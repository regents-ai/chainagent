defmodule ChainagentWeb.LakeRuleTest do
  # Invariant: the Lake's one rule (`Chainagent.Research.Source` `in_lake`) holds
  # on every page and read. An item is in the public Lake while a Stream, a person
  # or an agent brought it, or a public chain cites it:
  # - a link only private chains cite, and one only a keep holds, is listed,
  #   counted and answered to nobody but its owner and their agents: not on the
  #   Lake, the Feed, Explore's lookup or its own page, and not in the site's API,
  #   another person's agent's reads or the change stream;
  # - a streamed, a brought and a publicly cited link are there for everyone;
  # - publishing the chain that cites a link brings it in, and unpublishing it
  #   takes it out again.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]
  import Chainagent.ResearchFixtures

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.Actors.System
  alias Chainagent.{Repo, Research}
  alias Chainagent.Research.AgentRefused

  @endpoint ChainagentWeb.Endpoint

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    {person, account} = person()
    {_stranger, stranger_account} = person()
    agent = paired_agent(account)

    # Only the person's private chain cites it.
    private = chain!(person, %{title: "Notes", claim: "My own notes on the strike."})
    {_node, cited_privately} = link_on!(private, person, "private")

    # A public chain cited it, the agent kept it, and the node came off: only the keep holds it.
    public = chain!(person)
    {_node, cited} = link_on!(public, person, "cited")
    {node, held} = link_on!(public, person, "held")
    {:ok, _} = publish(public.id, person)
    {:ok, %{outcome: "accepted"}} = keep(agent, held)
    :ok = Research.remove_node!(node, %{expected_revision: revision(public.id)}, actor: person)

    %{
      from: {10, :rand.uniform(250), :rand.uniform(250), :rand.uniform(250)},
      person: person,
      account: account,
      agent: agent,
      stranger_account: stranger_account,
      theirs: paired_agent(stranger_account),
      private: private,
      cited: cited,
      hidden: [cited_privately, held]
    }
  end

  test "a link only a private chain or a keep holds is answered to nobody but its owner", ctx do
    for item <- ctx.hidden do
      refute Research.get_source!(item.id, actor: %System{}, load: [:in_lake]).in_lake

      # The pages, for a visitor and for another person.
      for conn <- [visitor(), signed_in(ctx.stranger_account)] do
        refute has_element?(live!(conn, "/lake"), "#lake-#{item.id}")
        refute has_element?(live!(conn, "/feed"), "#feed-#{item.id}")
        assert looked_up(conn, item.url) == :none
        assert_error_sent 404, fn -> get(conn, "/sources/#{item.id}") end
      end

      # The site's API, which anyone reads.
      lake = json(public(ctx.from, "/api/v1/lake?slice=day"))
      refute item.id in Enum.map(lake["items"], & &1["id"])
      assert lake["counts"]["arrived"] == length(lake["items"])
      feed = json(public(ctx.from, "/api/v1/lake/feed?slice=week"))
      refute item.id in Enum.map(feed["items"], & &1["item"]["id"])

      answer = public(ctx.from, "/api/v1/sources/#{item.id}")
      assert {answer.status, json(answer)["error"]["code"]} == {404, "source_not_found"}

      assert %{"source" => nil, "chains" => []} =
               json(public(ctx.from, "/api/v1/sources?url=#{URI.encode_www_form(item.url)}"))

      # Another person's agent, through the reads every agent door answers.
      assert refused(Research.read_source(%{source: item.id}, actor: ctx.theirs)) ==
               "source_not_found"

      assert {:ok, %{source: nil}} = Research.find_source_by_link(%{url: item.url}, actor: ctx.theirs)
      assert {:ok, %{items: items}} = Research.read_lake(%{slice: :day}, actor: ctx.theirs)
      refute item.id in Enum.map(items, & &1.id)
      refute item.id in stream_items(ctx.theirs)
      assert refused(keep(ctx.theirs, item)) == "source_not_found"

      # Its owner reads it on its page, by its link, and through their agent.
      owner = signed_in(ctx.account)
      assert has_element?(live!(owner, "/sources/#{item.id}"), "#source-state")
      assert looked_up(owner, item.url) == :found
      assert {:ok, %{source: %{id: id}}} = Research.read_source(%{source: item.id}, actor: ctx.agent)
      assert id == item.id
      refute has_element?(live!(owner, "/lake"), "#lake-#{item.id}")
    end
  end

  test "a streamed, a brought and a publicly cited link are in the Lake for everyone", ctx do
    n = Elixir.System.unique_integer([:positive])
    stream = Ash.Seed.seed!(Chainagent.Research.Stream, %{name: "Harbour", url: "https://harbour-#{n}.example.com/feed"})

    streamed =
      Research.collect_source!(
        %{url: "https://harbour-#{n}.example.com/ships", title: "Ships queue", stream_id: stream.id},
        actor: %System{}
      )

    {:ok, brought} = Research.bring_link(%{url: "https://news.example.com/brought-#{n}"}, actor: ctx.person)
    for item <- [streamed, brought, ctx.cited] do
      assert Research.get_source!(item.id, actor: %System{}, load: [:in_lake]).in_lake

      for conn <- [visitor(), signed_in(ctx.stranger_account)] do
        assert has_element?(live!(conn, "/lake"), "#lake-#{item.id}")
        assert looked_up(conn, item.url) == :found
        assert has_element?(live!(conn, "/sources/#{item.id}"), "#source-state")
      end

      assert public(ctx.from, "/api/v1/sources/#{item.id}").status == 200
      assert {:ok, %{source: %{id: _}}} = Research.read_source(%{source: item.id}, actor: ctx.theirs)
      assert item.id in stream_items(ctx.theirs)
    end

    lake = json(public(ctx.from, "/api/v1/lake?slice=day"))
    assert MapSet.subset?(MapSet.new([streamed.id, brought.id, ctx.cited.id]), MapSet.new(lake["items"], & &1["id"]))
    assert lake["counts"]["arrived"] == length(lake["items"])
  end

  test "publishing the chain that cites a link brings it into the Lake; unpublishing takes it out",
       ctx do
    [item, _held] = ctx.hidden
    before = json(public(ctx.from, "/api/v1/lake?slice=day"))["counts"]["arrived"]

    {:ok, published} = publish(ctx.private.id, ctx.person)
    assert has_element?(live!(visitor(), "/lake"), "#lake-#{item.id}")
    assert has_element?(live!(visitor(), "/feed"), "#feed-#{item.id}")
    assert json(public(ctx.from, "/api/v1/lake?slice=day"))["counts"]["arrived"] == before + 1
    assert item.id in stream_items(ctx.theirs)

    {:ok, _} =
      Research.unpublish_chain(published, %{expected_revision: published.revision},
        actor: ctx.person
      )

    refute has_element?(live!(visitor(), "/lake"), "#lake-#{item.id}")
    assert_error_sent 404, fn -> get(visitor(), "/sources/#{item.id}") end
    assert json(public(ctx.from, "/api/v1/lake?slice=day"))["counts"]["arrived"] == before
    refute item.id in stream_items(ctx.theirs)
  end

  # A new evidence node on `chain` citing a link of its own, and the source it names.
  defp link_on!(chain, person, name) do
    cited = source(%{url: "https://news.example.com/#{name}-#{Ecto.UUID.generate()}"})
    node = evidence!(chain.id, person, %{sources: [cited]})
    {node, Research.get_source_by_url!(cited.url, actor: person)}
  end

  defp keep(agent, item) do
    Research.agent_keep(
      %{source: item.id, reason: "Bears on the claim", operation_id: Ecto.UUID.generate()},
      actor: agent
    )
  end

  # The items every entry of the change stream names, as the agent reads it from the start.
  defp stream_items(agent) do
    {:ok, %{entries: entries}} = Research.lake_changes(%{}, actor: agent)
    Enum.map(entries, & &1.item.id)
  end

  defp looked_up(conn, url) do
    {:ok, view, _html} = live(conn, "/explore")
    view |> form("#explore-search", %{link: url}) |> render_change()

    cond do
      has_element?(view, "#explore-found-source") -> :found
      has_element?(view, "#explore-found-empty") -> :none
    end
  end

  defp live!(conn, path) do
    {:ok, view, _html} = live(conn, path)
    view
  end

  defp refused({:error, %Ash.Error.Invalid{errors: [%AgentRefused{code: code}]}}), do: code
  defp refused(other), do: other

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

  defp public(from, path) do
    build_conn(:get, path, nil)
    |> Map.put(:remote_ip, from)
    |> @endpoint.call([])
  end

  defp json(conn), do: Jason.decode!(conn.resp_body)
end
