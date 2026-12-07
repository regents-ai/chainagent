defmodule Chainagent.Research.FeedStreamAndFollowsTest do
  # Invariant: the chronological Feed records public Chains, Chain Moves (with
  # before/after supporting & disputing counts), published Takes (never strategy
  # runs or trade receipts), and public Data feeds transactionally:
  # - making a chain private, archiving a Take or making a data feed private
  #   removes its entries at once for visitors, signed-in people and agents;
  # - following a person or public chain surfaces their entries under Following;
  # - pressing Supports ("Your call") places the entry's Lake item onto the
  #   reader's chain without leaving the Feed.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]
  import Chainagent.ResearchFixtures

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.{Autotake, Repo, Research}

  @endpoint ChainagentWeb.Endpoint

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  test "chronological feed records all four kinds, enforces instant privacy, supports Following and Your call" do
    {alice, alice_account} = person()
    {bob, bob_account} = person()

    # Bob owns a chain ready to receive "Your call".
    bobs_chain = chain!(bob, %{title: "Bob's Shipping Thesis"})

    # Alice publishes a chain, makes a move on it, publishes a Take, and adds a public data feed.
    item = source(%{url: "https://harbour.example.com/reopen", title: "Harbour reopens"})
    chain = chain!(alice, %{title: "Harbour recovery"})
    evidence!(chain.id, alice, %{sources: [item]})
    {:ok, chain} = publish(chain.id, alice)

    # Move on the public chain: add a point + supports link.
    point = point!(chain.id, alice, %{title: "Container backlog clears"})
    first_node = Research.get_chain_for_display!(chain.id, actor: alice).nodes |> hd()
    link!(chain.id, alice, first_node, point, :supports)

    # Publish a Take.
    {:ok, take} =
      Autotake.create_take(
        %{
          title: "Long container shipping throughput",
          description: "Berth reopening lifts quarterly port throughput above consensus.",
          category: "macro"
        },
        actor: alice
      )

    {:ok, take} = Autotake.publish_take(take, actor: alice)

    # Add a public UserFeed.
    {:ok, feed} =
      Research.add_user_feed(
        %{
          name: "Maritime Bulletins",
          url: "https://maritime.example.com/rss",
          visibility: :public,
          category: "macro"
        },
        actor: alice
      )

    # Visitor & agent both see the entries newest first across all 4 kinds.
    {:ok, %{entries: entries}} = Research.read_activity(%{})
    kinds = entries |> Enum.map(& &1.kind) |> MapSet.new()
    assert MapSet.subset?(MapSet.new([:chain, :move, :take, :data_feed]), kinds)

    move_entry = Enum.find(entries, &(&1.kind == :move and &1.summary =~ "supports link"))
    assert move_entry
    assert move_entry.before_supporting == 0
    assert move_entry.after_supporting == 1

    # Bob opens /feed signed in, sees Everyone, follows Alice, switches to Following, and presses Supports.
    conn = signed_in(bob_account)
    {:ok, view, html} = live(conn, "/feed")
    assert has_element?(view, "#feed-tab-everyone")
    assert has_element?(view, "#feed-tab-following")
    assert has_element?(view, "#feed-tab-top")
    assert html =~ "Harbour recovery"
    assert html =~ "Maritime Bulletins"

    # Markdown negotiation on /feed and /lake?q= reflects public stream entries and search.
    feed_md =
      build_conn()
      |> put_req_header("accept", "text/markdown")
      |> get("/feed")
      |> response(200)

    assert feed_md =~ "## Recent Activity"
    assert feed_md =~ "Harbour recovery"
    assert feed_md =~ "Maritime Bulletins"

    lake_md_hit =
      build_conn()
      |> put_req_header("accept", "text/markdown")
      |> get("/lake?q=Harbour")
      |> response(200)

    assert lake_md_hit =~ "Harbour reopens"

    lake_md_miss =
      build_conn()
      |> put_req_header("accept", "text/markdown")
      |> get("/lake?q=nonexistenttokenxyz")
      |> response(200)

    refute lake_md_miss =~ "Harbour reopens"

    # Follow Alice via Feed button.
    chain_entry = Enum.find(entries, &(&1.kind == :chain and &1.chain.id == chain.id))
    view |> element("#follow-person-#{chain_entry.id}") |> render_click()

    view |> element("#feed-tab-following") |> render_click()
    assert render(view) =~ "Harbour recovery"

    # Your call: Bob presses Supports on the chain entry carrying the Lake source.
    view |> element("#call-supports-#{chain_entry.id}") |> render_click()
    assert view |> element("#call-result-#{chain_entry.id}") |> render() =~ "Placed as supporting"

    updated_bobs = Research.get_chain_for_display!(bobs_chain.id, actor: bob)
    assert length(updated_bobs.nodes) == 1

    # Privacy: making Alice's chain private, archiving her Take, and making her feed private
    # removes all of them immediately for visitors, signed-in people and agents.
    {:ok, _private_chain} =
      Research.unpublish_chain(
        Research.get_chain!(chain.id, actor: alice),
        %{expected_revision: revision(chain.id)},
        actor: alice
      )

    {:ok, _archived_take} = Autotake.archive_take(take, actor: alice)
    {:ok, _private_feed} = Research.set_user_feed_visibility(feed, :private, actor: alice)

    {:ok, %{entries: after_privacy}} = Research.read_activity(%{})
    assert after_privacy == []

    # Following alice's account also returns empty once everything is private.
    {:ok, %{results: bob_following}} =
      Research.list_feed_stream(%{scope: :following}, page: [limit: 20], actor: bob)

    assert bob_following == []
    assert alice_account.id != bob_account.id
  end

  defp signed_in(account) do
    {:bootstrap, claim} = SessionAuthority.renew(nil)
    {:ok, :bind, claim} = SessionAuthority.sign_in(claim, account.id)

    build_conn()
    |> put_req_header("accept", "text/html")
    |> Plug.Conn.put_private(:live_view_connect_info, %{})
    |> Plug.Test.init_test_session(SessionAuthority.session(claim))
  end
end
