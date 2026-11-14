defmodule ChainagentWeb.ChainInboxPagesTest do
  # Suggest on a chain's page (`ChainagentWeb.ChainSuggestLive`) and the chain's
  # Inbox (`ChainagentWeb.ChainInboxLive`):
  # - Suggest is offered in the inspector to a signed-in reader who doesn't own the
  #   chain, never to its owner or to someone signed out; it marks a link the chain
  #   cites already and sends what was typed, placed on the node open;
  # - the Inbox is the owner's alone; each answer there writes what the domain
  #   writes and the item leaves: accepted as sent, adjusted and accepted, or
  #   dismissed with a reason;
  # - a suggestion whose node was removed says so and offers only Dismiss, and one
  #   answered elsewhere leaves when pressed, writing nothing.
  # test/browser/chain_inbox.spec.ts walks the pages themselves.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.Research

  @endpoint ChainagentWeb.Endpoint

  setup do
    sandbox = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(sandbox) end)

    {owner, owner_account} = person()
    {stranger, stranger_account} = person()
    chain = chain!(owner)

    cause =
      evidence!(chain.id, owner, %{title: "Port closed", sources: [source(%{title: "Port"})]})

    effect = evidence!(chain.id, owner, %{title: "Ships waited"})
    {:ok, _chain} = publish(chain.id, owner)

    %{
      owner: owner,
      owner_account: owner_account,
      stranger: stranger,
      stranger_account: stranger_account,
      chain: chain,
      cause: cause,
      effect: effect
    }
  end

  test "Suggest is offered to a signed-in reader who doesn't own the chain, and sends what was typed",
       %{chain: chain, cause: cause, owner: owner} = context do
    page = "/chains/#{chain.id}?node=#{cause.id}"

    {:ok, view, _html} = live(visitor(), page)
    assert has_element?(view, "#chain-inspector")
    refute has_element?(view, "#chain-suggest")

    {:ok, view, _html} = live(signed_in(context.owner_account), page)
    refute has_element?(view, "#chain-suggest")
    assert has_element?(view, "#chain-inbox")

    {:ok, view, _html} = live(signed_in(context.stranger_account), page)
    refute has_element?(view, "#chain-inbox")

    [cited] = Research.get_node!(cause.id, actor: owner, load: [citations: :source]).citations

    view
    |> form("#chain-suggest-source", source: %{url: cited.source.url})
    |> render_change()

    assert has_element?(view, "#chain-suggest-source-url-hint", "Already here")

    url = source().url

    view
    |> form("#chain-suggest-evidence",
      evidence: %{
        title: "Insurers paused cover",
        url: url,
        relation: "supports",
        reason: "Cover stopped first."
      }
    )
    |> render_submit()

    assert has_element?(view, "#chain-suggest-evidence-said", "Sent. The owner decides.")

    assert {:ok, %{results: [sent]}} =
             Research.list_open_suggestions(chain.id, actor: owner, load: [:source])

    assert %{kind: :evidence, title: "Insurers paused cover", relation: :supports} = sent
    assert sent.to_node_id == cause.id
    assert sent.suggested_by_id == context.stranger_account.id
    assert sent.source.url == url
  end

  test "the Inbox is the owner's: one accepted as sent, one adjusted and accepted, one dismissed",
       %{chain: chain, cause: cause, effect: effect, owner: owner, stranger: stranger} = context do
    inbox = "/app/chains/#{chain.id}/inbox"
    sent = evidence(chain, stranger, "Insurers paused cover")
    adjusted = evidence(chain, stranger, "Crews stayed home")
    dismissed = evidence(chain, stranger, "Fog rolled in")

    {:ok, view, _html} = live(visitor(), inbox)
    assert has_element?(view, "#chain-inbox-signed-out")
    assert_error_sent 404, fn -> get(signed_in(context.stranger_account), inbox) end

    {:ok, view, _html} = live(signed_in(context.owner_account), inbox)
    assert has_element?(view, "#chain-suggestions-count", "3")
    at = revision(chain.id)

    view |> element("#suggestion-#{sent.id}-actions button", "Accept") |> render_click()
    refute has_element?(view, "#suggestion-#{sent.id}")
    assert has_element?(view, "#chain-suggestions-count", "2")
    assert revision(chain.id) == at + 1

    view |> element("#suggestion-#{adjusted.id}-actions button", "Adjust") |> render_click()

    view
    |> form("#suggestion-#{adjusted.id}-adjust",
      answer: %{title: "Crews were kept home", to_node_id: effect.id, relation: "supports"}
    )
    |> render_submit()

    refute has_element?(view, "#suggestion-#{adjusted.id}")
    assert revision(chain.id) == at + 2

    view |> element("#suggestion-#{dismissed.id}-actions button", "Dismiss") |> render_click()

    view
    |> form("#suggestion-#{dismissed.id}-dismiss", answer: %{answer: "Not this one."})
    |> render_submit()

    assert has_element?(view, "#chain-suggestions-empty")
    assert revision(chain.id) == at + 2

    shown = Research.get_chain_for_display!(chain.id, actor: owner)
    titles = Map.new(shown.nodes, &{&1.title, &1})
    assert titles["Insurers paused cover"].contributed_by_id == context.stranger_account.id
    assert titles["Crews were kept home"].contributed_by_id == context.stranger_account.id

    assert Enum.any?(
             shown.links,
             &(&1.from_node_id == titles["Crews were kept home"].id and &1.to_node_id == effect.id and
                 &1.relation == :supports)
           )

    refute Map.has_key?(titles, "Fog rolled in")
    assert {:ok, %{state: :dismissed, answer: "Not this one."}} = suggestion_now(dismissed, owner)
    assert cause.id in Enum.map(shown.nodes, & &1.id)

    # The reader sees whose suggestion made a node, and nothing for the owner's own.
    node = titles["Insurers paused cover"]
    {:ok, view, _html} = live(visitor(), "/chains/#{chain.id}?node=#{node.id}")
    assert has_element?(view, "#chain-inspector-from")
    {:ok, view, _html} = live(visitor(), "/chains/#{chain.id}?node=#{cause.id}")
    refute has_element?(view, "#chain-inspector-from")
  end

  test "a suggestion whose node was removed offers only Dismiss, and one answered elsewhere leaves",
       %{chain: chain, cause: cause, owner: owner, stranger: stranger} = context do
    {:ok, gone} =
      Research.suggest(
        chain.id,
        Map.merge(source(), %{kind: :source, node_id: cause.id, reason: "A second report."}),
        actor: stranger
      )

    elsewhere = evidence(chain, stranger, "Insurers paused cover")
    Research.remove_node!(cause, %{expected_revision: revision(chain.id)}, actor: owner)

    {:ok, view, _html} = live(signed_in(context.owner_account), "/app/chains/#{chain.id}/inbox")
    assert has_element?(view, "#suggestion-#{gone.id}", "Removed")
    refute has_element?(view, "#suggestion-#{gone.id}-actions button", "Accept")
    assert has_element?(view, "#suggestion-#{gone.id}-actions button", "Dismiss")

    # Dismissed elsewhere without this page hearing of it: Accept here finds it answered.
    {:ok, _dismissed, _notifications} =
      Research.dismiss_suggestion(elsewhere, %{}, actor: owner, return_notifications?: true)

    at = revision(chain.id)
    view |> element("#suggestion-#{elsewhere.id}-actions button", "Accept") |> render_click()
    refute has_element?(view, "#suggestion-#{elsewhere.id}")
    assert revision(chain.id) == at
    assert {:ok, %{state: :dismissed}} = suggestion_now(elsewhere, owner)
  end

  defp evidence(chain, actor, title) do
    {:ok, suggestion} =
      Research.suggest(
        chain.id,
        Map.merge(source(), %{kind: :evidence, title: title, reason: "It belongs here."}),
        actor: actor
      )

    suggestion
  end

  defp suggestion_now(suggestion, actor), do: Research.get_suggestion(suggestion.id, actor: actor)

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
end
