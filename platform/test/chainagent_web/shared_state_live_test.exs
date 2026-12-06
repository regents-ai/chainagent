defmodule ChainagentWeb.SharedStateLiveTest do
  # Shared-state LiveView + paired agent concurrency tests:
  # verifies that when a signed-in person is actively using LiveView pages while
  # their paired agent mutates the same records via CLI / MCP / WebMCP routes,
  # the LiveView stays alive (never crashes on concurrent deletes), stays in sync
  # via PubSub, and preserves list ordering and user state.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.Actors.System
  alias Chainagent.{Notes, Polls, Research, ResearchFixtures, Rooms}

  @endpoint ChainagentWeb.Endpoint

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  test "ChainEditLive does not crash when paired agent removes a node, citation, or link concurrently" do
    {owner, account} = ResearchFixtures.person()
    agent = ResearchFixtures.paired_agent(account)
    chain = ResearchFixtures.chain!(owner)

    {:ok, ev_ans} =
      Research.agent_add_evidence(
        %{
          chain: chain.id,
          expected_revision: 0,
          title: "Evidence 1",
          sources: [
            %{url: "https://a.example.com/" <> Ecto.UUID.generate(), title: "Source A"},
            %{url: "https://b.example.com/" <> Ecto.UUID.generate(), title: "Source B"}
          ],
          operation_id: Ecto.UUID.generate()
        },
        actor: agent
      )

    {:ok, pt_ans} =
      Research.agent_add_point(
        %{
          chain: chain.id,
          expected_revision: 1,
          title: "Point 1",
          operation_id: Ecto.UUID.generate()
        },
        actor: agent
      )

    {:ok, link_ans} =
      Research.agent_add_link(
        %{
          chain: chain.id,
          expected_revision: 2,
          from_node_id: ev_ans.id,
          to_node_id: pt_ans.id,
          relation: :supports,
          operation_id: Ecto.UUID.generate()
        },
        actor: agent
      )

    shown = Research.get_chain_for_display!(chain.id, actor: owner)
    ev_node = Enum.find(shown.nodes, &(&1.id == ev_ans.id))
    [first_citation | _] = ev_node.citations

    {:ok, view, _html} = live(signed_in(account), "/app/chains/#{chain.id}/edit?show=timeline")

    # Open the point node in the inspector.
    view |> element("#node-#{pt_ans.id} a.chain-node__title") |> render_click()
    assert has_element?(view, "#node-#{pt_ans.id}-form")

    # Paired agent removes link, citation, and point node via agent actions.
    {:ok, _} =
      Research.agent_remove_link(
        %{
          chain: chain.id,
          link: link_ans.id,
          expected_revision: 3,
          operation_id: Ecto.UUID.generate()
        },
        actor: agent
      )

    {:ok, _} =
      Research.agent_remove_source(
        %{
          chain: chain.id,
          citation: first_citation.id,
          expected_revision: 4,
          operation_id: Ecto.UUID.generate()
        },
        actor: agent
      )

    {:ok, _} =
      Research.agent_remove_node(
        %{
          chain: chain.id,
          node: pt_ans.id,
          expected_revision: 5,
          operation_id: Ecto.UUID.generate()
        },
        actor: agent
      )

    # Wait for PubSub reload to settle on the LiveView.
    _ = render(view)

    # Now simulate stale in-flight browser events arriving at the ChainEditLive
    # component (which were rendered before the agent deleted those items).
    # None of these may crash the LiveView process!
    target = with_target(view, "#chain-edit-page")
    render_click(target, "remove_node", %{"node" => pt_ans.id})
    render_click(target, "remove_source", %{"node" => ev_ans.id, "citation" => first_citation.id})
    render_click(target, "remove_link", %{"link" => link_ans.id})
    render_click(target, "use_date", %{"date" => "2026-03-01"})
    render_change(target, "validate", %{"form" => "node", "node" => %{"title" => "Stale"}})
    render_submit(target, "submit", %{"form" => "node", "node" => %{"title" => "Stale"}})

    assert Process.alive?(view.pid)
    assert has_element?(view, "#chain-edit-page")
  end

  test "MyChainsLive updates live via PubSub when paired agent creates or publishes a chain" do
    {_owner, account} = ResearchFixtures.person()
    agent = ResearchFixtures.paired_agent(account)

    {:ok, view, _html} = live(signed_in(account), "/app/chains")
    assert has_element?(view, "#my-chains-empty")

    {:ok, created} =
      Research.agent_create_chain(
        %{
          title: "Agent Live Chain",
          claim: "Shared state stays live on MyChains.",
          operation_id: Ecto.UUID.generate()
        },
        actor: agent
      )

    # LiveView should receive research:chains:<owner_id> and update MyChainsLive.
    assert settle_render(view) =~ "Agent Live Chain"
    assert has_element?(view, "#mine-#{created.chain_id}")
  end

  test "ChainLive updates live via PubSub when paired agent keeps an item for the owner's chain" do
    {owner, account} = ResearchFixtures.person()
    agent = ResearchFixtures.paired_agent(account)
    chain = ResearchFixtures.chain!(owner)

    source =
      Research.collect_source!(
        %{
          url: "https://chain-live-keep.example.com/" <> Ecto.UUID.generate(),
          title: "Fresh Signal Item"
        },
        actor: %System{}
      )

    {:ok, view, _html} = live(signed_in(account), "/chains/#{chain.id}")
    refute render(view) =~ "Fresh Signal Item"

    {:ok, _kept} =
      Research.agent_keep(
        %{
          source: source.id,
          chain: chain.id,
          bearing: :supports,
          reason: "Supports claim live",
          operation_id: Ecto.UUID.generate()
        },
        actor: agent
      )

    assert settle_render(view) =~ "Fresh Signal Item"
  end

  test "NotesLive preserves pinned-first order when paired agent creates or edits an unpinned note" do
    {owner, account} = ResearchFixtures.person()
    agent = ResearchFixtures.paired_agent(account)

    pinned =
      Notes.create_note!(%{title: "Pinned Important Note", body: "Always first"}, actor: owner)

    {:ok, _pinned} = Notes.pin_note(pinned.id, actor: %Chainagent.Actors.System{})

    {:ok, view, _html} = live(signed_in(account), "/notes")
    assert render(view) =~ "Pinned Important Note"

    {:ok, unpinned} =
      Notes.create_note(
        %{
          title: "Agent Fresh Unpinned",
          body: "Added by agent",
          operation_id: Ecto.UUID.generate()
        },
        actor: agent
      )

    html = settle_render(view)
    assert html =~ "Pinned Important Note"
    assert html =~ "Agent Fresh Unpinned"

    {pinned_pos, _} = :binary.match(html, "Pinned Important Note")
    {unpinned_pos, _} = :binary.match(html, "Agent Fresh Unpinned")

    assert pinned_pos < unpinned_pos,
           "expected pinned note to stay above newly added unpinned note in #notes-list"

    # Editing the unpinned note via paired agent must ALSO preserve pinned-first order.
    {:ok, edited} = Notes.update_note(unpinned, %{title: "Agent Edited Unpinned"}, actor: agent)
    edited_html = settle_render(view)
    assert edited_html =~ "Agent Edited Unpinned"
    {pinned_pos2, _} = :binary.match(edited_html, "Pinned Important Note")
    {unpinned_pos2, _} = :binary.match(edited_html, "Agent Edited Unpinned")
    assert pinned_pos2 < unpinned_pos2

    # When human is editing a note and paired agent updates or deletes it,
    # LiveView notifies the human clearly instead of silently clobbering or wiping.
    view |> with_target("#notes-page") |> render_click("edit", %{"id" => edited.id})
    {:ok, edited2} = Notes.update_note(edited, %{title: "Agent Second Edit"}, actor: agent)
    assert settle_render(view) =~ "This note was updated elsewhere."

    :ok = Notes.destroy_note(edited2, actor: agent)
    assert settle_render(view) =~ "That note was deleted."
  end

  test "RoomsLive syncs liked state when paired agent likes or unlikes a message" do
    {owner, account} = ResearchFixtures.person()
    agent = ResearchFixtures.paired_agent(account)

    message =
      Rooms.post_message!(%{room: "general", body: "Sync my heart"},
        actor: owner,
        context: %{client_key: account.id}
      )

    {:ok, view, _html} = live(signed_in(account), "/rooms/general")
    heart_sel = "#room-heart-#{message.id}"
    assert has_element?(view, heart_sel)
    refute has_element?(view, "#{heart_sel}[data-liked]")

    # Paired agent likes the message via API/Ash.
    {:ok, like} = Rooms.like_message(message.id, actor: agent, context: %{client_key: account.id})
    _ = settle_render(view)

    assert %{liked: true, like_count: 1} = heart_assigns(view, message.id)

    # Paired agent unlikes the message.
    :ok = Rooms.unlike(like, actor: agent, context: %{client_key: account.id})
    _ = settle_render(view)

    assert %{liked: false, like_count: 0} = heart_assigns(view, message.id)

    # Agent likes again, then human clicks like on LiveView: because RoomsLive
    # synced `liked` via PubSub, the human's click toggles it OFF (like_count -> 0)
    # instead of sending a duplicate like!
    {:ok, _like2} =
      Rooms.like_message(message.id, actor: agent, context: %{client_key: account.id})

    _ = settle_render(view)
    assert %{liked: true, like_count: 1} = heart_assigns(view, message.id)

    view |> with_target("#rooms-page") |> render_click("like", %{"id" => message.id})
    _ = settle_render(view)
    assert %{liked: false, like_count: 0} = heart_assigns(view, message.id)
  end

  defp heart_assigns(view, message_id) do
    heart_id = "room-heart-#{message_id}"
    {comps, _, _} = :sys.get_state(view.pid).components

    {_cid, {ChainagentWeb.RoomsLive.Heart, ^heart_id, assigns, _, _}} =
      Enum.find(comps, fn
        {_cid, {ChainagentWeb.RoomsLive.Heart, ^heart_id, _assigns, _, _}} -> true
        _other -> false
      end)

    assigns
  end

  test "PollsLive syncs my_choice when paired agent votes on the open poll" do
    {owner, account} = ResearchFixtures.person()
    agent = ResearchFixtures.paired_agent(account)

    poll =
      Polls.start_poll!(%{question: "Sync my vote?", choices: ["Alpha", "Beta"], minutes: 15},
        actor: owner
      )

    {:ok, view, _html} = live(signed_in(account), "/polls/#{poll.id}")
    assert has_element?(view, "#poll-vote-form")

    {:ok, _vote} = Polls.vote(poll.id, %{choice: "Alpha"}, actor: agent)
    _ = settle_render(view)

    assert has_element?(view, "#poll-my-vote", "Alpha")
    refute has_element?(view, "#poll-vote-form")
  end

  # Flushes pending PubSub handle_info and LiveComponent send_update messages
  # synchronously before rendering.
  defp settle_render(view) do
    _ = :sys.get_state(view.pid)
    _ = render(view)
    _ = :sys.get_state(view.pid)
    render(view)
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
