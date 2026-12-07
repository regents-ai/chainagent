defmodule ChainagentWeb.ChainReconEditTest do
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.{Research, ResearchFixtures}

  @endpoint ChainagentWeb.Endpoint

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
  end

  test "owner can create, voice-create, link, delete links, archive, and restore from Node Library on /chains/:id" do
    {owner, owner_account} = ResearchFixtures.person()
    {_stranger, stranger_account} = ResearchFixtures.person()
    chain = ResearchFixtures.chain!(owner, %{title: "Cryptography risk"})

    {:ok, n1} =
      Research.add_node(
        chain.id,
        %{
          kind: :point,
          title: "Cryptography break rumors",
          event_on: ~D[2026-12-01],
          expected_revision: chain.revision
        },
        actor: owner
      )

    {:ok, view, _html} = live(signed_in(owner_account), "/chains/#{chain.id}")

    # Owner sees View/Edit mode controls and stocked Node Library tab.
    assert has_element?(view, "#chain-telemetry[data-editable='true']")
    assert has_element?(view, "[data-tele-action='edit-mode'][data-tele-value='edit']")
    assert has_element?(view, "[data-tele-action='rail-tab'][data-tele-value='library']")
    assert has_element?(view, "[data-lib-source='stock']")

    stage = element(view, "#chain-telemetry")

    # 1. Create node from hop click composer
    render_hook(stage, "recon_create_node", %{
      "title" => "Blockchain security confidence weakens",
      "comment" => "Institutional holders hedge key-recovery risk",
      "event_on" => "2026-12-03",
      "importance" => "4"
    })

    assert has_element?(view, "#chain-telemetry-notice", "Blockchain security confidence weakens")
    loaded = Research.get_chain_for_display!(chain.id, actor: owner)
    n2 = Enum.find(loaded.nodes, &(&1.title == "Blockchain security confidence weakens"))
    assert n2 != nil

    # 2. Voice/agent prompt creates a structured node
    render_hook(stage, "recon_agent_node", %{
      "prompt" => "Add a node about cybersecurity defense demand rising sharply",
      "event_on" => "2026-12-05"
    })

    assert has_element?(view, "#chain-telemetry-notice", "Agent created")
    loaded = Research.get_chain_for_display!(chain.id, actor: owner)
    n3 = Enum.find(loaded.nodes, &(&1.title =~ "Cybersecurity defense demand rising"))
    assert n3 != nil

    # 3. Create link after dragging node-to-node + handle backward led_to refusal cleanly
    render_hook(stage, "recon_create_link", %{
      "from_node_id" => n2.id,
      "to_node_id" => n1.id,
      "relation" => "led_to"
    })

    assert has_element?(view, "#chain-telemetry-notice", "A cause can’t come after its effect.")

    render_hook(stage, "recon_create_link", %{
      "from_node_id" => n1.id,
      "to_node_id" => n2.id,
      "relation" => "led_to"
    })

    assert has_element?(view, "#chain-telemetry-notice", "Line added.")
    loaded = Research.get_chain_for_display!(chain.id, actor: owner)
    assert [link] = loaded.links
    assert {link.from_node_id, link.to_node_id, link.relation} == {n1.id, n2.id, :led_to}

    # 4. Delete link line
    render_hook(stage, "recon_delete_link", %{"link_id" => link.id})
    assert has_element?(view, "#chain-telemetry-notice", "Line deleted.")
    assert Research.get_chain_for_display!(chain.id, actor: owner).links == []

    # 5. Archive node into Node Library
    render_hook(stage, "recon_archive_node", %{"node_id" => n3.id})
    assert has_element?(view, "#chain-telemetry-notice", "Node Library")
    assert has_element?(view, "[data-lib-source='archived']")

    loaded = Research.get_chain_for_display!(chain.id, actor: owner)
    refute Enum.any?(loaded.nodes, &(&1.id == n3.id))

    # 6. Restore archived node AND add stocked example node
    [archived] = Research.list_my_library_nodes!(actor: owner)

    render_hook(stage, "recon_restore_library_node", %{
      "source" => "archived",
      "id" => archived.id,
      "event_on" => "2026-12-06"
    })

    assert has_element?(view, "#chain-telemetry-notice", "from your Node Library")

    render_hook(stage, "recon_restore_library_node", %{
      "source" => "stock",
      "id" => "stock-fed-rate-cut",
      "event_on" => "2026-12-07"
    })

    loaded = Research.get_chain_for_display!(chain.id, actor: owner)
    assert Enum.any?(loaded.nodes, &(&1.title == "Softer inflation lets Fed cut rates"))

    # 7. Non-owner on a public chain does NOT see Edit controls
    ResearchFixtures.evidence!(chain.id, owner)
    # Publish a fresh clean public chain to verify read-only viewer experience.
    pub = ResearchFixtures.chain!(owner, %{title: "Public check"})
    ResearchFixtures.evidence!(pub.id, owner)
    {:ok, _} = ResearchFixtures.publish(pub.id, owner)

    {:ok, viewer, _html} = live(signed_in(stranger_account), "/chains/#{pub.id}")
    assert has_element?(viewer, "#chain-telemetry[data-editable='false']")
    refute has_element?(viewer, "[data-tele-action='edit-mode']")
    refute has_element?(viewer, "[data-tele-action='rail-tab'][data-tele-value='library']")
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
end
