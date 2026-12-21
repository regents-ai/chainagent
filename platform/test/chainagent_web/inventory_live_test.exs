defmodule ChainagentWeb.InventoryLiveTest do
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.{Repo, Research}
  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.Actors.System
  alias Chainagent.Research.DataCatalog

  @endpoint ChainagentWeb.Endpoint

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  test "visitor sees 18 curated public feeds, starter decks, filters, and previews selection toggles" do
    assert length(DataCatalog.list()) == 46

    {:ok, view, html} = live(visitor(), "/inventory")
    assert html =~ "Data Inventory"
    assert has_element?(view, "#inventory-add-private-cta", "Add Private Feed")
    assert has_element?(view, "#inventory-starter-decks")
    assert has_element?(view, "#inventory-deck-ai_research", "AI Research")
    assert has_element?(view, "#catalog-feed-fed_press", "Federal Reserve Press Releases")
    assert has_element?(view, "#catalog-feed-ethereum_blog", "Ethereum Foundation Blog")
    assert has_element?(view, "#catalog-feed-sec_edgar", "SEC EDGAR Latest Filings")
    assert has_element?(view, "#catalog-feed-geth_releases", "Go-Ethereum (Geth) Releases")
    assert has_element?(view, "#catalog-feed-hf_blog", "Hugging Face Blog")
    assert has_element?(view, "#catalog-feed-lobsters", "Lobsters Engineering")

    # Previewing a starter deck updates selection counts cleanly
    view |> element("#inventory-activate-deck-ai_research") |> render_click()
    assert has_element?(view, "#catalog-toggle-hf_blog[aria-pressed=true]")

    # Category filter narrows to AI & Research feeds
    view |> element("#inventory-categories button[phx-value-category=ai]") |> render_click()
    assert has_element?(view, "#catalog-feed-openai_news")
    assert has_element?(view, "#catalog-feed-arxiv_ai")
    refute has_element?(view, "#catalog-feed-fed_press")

    # Search filter works within all categories
    view |> element("#inventory-categories button[phx-value-category=all]") |> render_click()
    view |> form("#inventory-search", q: "EDGAR") |> render_change()
    assert has_element?(view, "#catalog-feed-sec_edgar")
    refute has_element?(view, "#catalog-feed-ethereum_blog")

    # Interactive preview toggle flips aria-pressed without persisting
    assert has_element?(view, "#catalog-toggle-sec_edgar[aria-pressed=false]")
    view |> element("#catalog-toggle-sec_edgar") |> render_click()
    assert has_element?(view, "#catalog-toggle-sec_edgar[aria-pressed=true]")

    # Agent export buttons carry the selected feeds as Markdown, JSON, and curl
    assert has_element?(view, "#inventory-copy-md")
    assert has_element?(view, "#inventory-copy-json")
    assert has_element?(view, "#inventory-copy-curl")

    # Opening private drawer shows preview form with sign-in CTA
    view |> element("#inventory-add-private-cta") |> render_click()
    assert has_element?(view, "#inventory-private-drawer[open] #inventory-private-preview")

    # Machine-readable Markdown twin serves all 14 curated public feeds
    md =
      build_conn()
      |> put_req_header("accept", "text/markdown")
      |> get("/inventory")
      |> response(200)

    assert md =~ "# Chainagent Data Inventory"
    assert md =~ "Federal Reserve Press Releases"
    assert md =~ "SEC EDGAR Latest Filings"
    assert md =~ "https://blog.ethereum.org/feed.xml"
  end

  test "signed-in user selects public feeds, manages private feeds, and private items stay isolated" do
    {alice, alice_account} = person()
    {bob, bob_account} = person()

    {:ok, view, _html} = live(signed_in(alice_account), "/inventory")

    # Select a public catalog feed and verify persistence
    view |> element("#catalog-toggle-fed_press") |> render_click()
    assert has_element?(view, "#catalog-toggle-fed_press[aria-pressed=true]")
    assert has_element?(view, "#catalog-pull-fed_press")

    feeds = Research.list_my_user_feeds!(actor: alice)
    assert [%{catalog_key: "fed_press", visibility: :public}] = feeds

    # Select starter pack adds remaining 3 starter feeds without duplicating fed_press
    view |> element("#inventory-select-starter") |> render_click()
    assert length(Research.list_my_user_feeds!(actor: alice)) == 4

    # Add a custom private data feed via the drawer form
    view |> element("#inventory-add-private-cta") |> render_click()

    # Clicking Discover with an empty URL prompts cleanly
    view |> element("#inventory-discover") |> render_click()
    assert has_element?(view, "#inventory-discover-notice", "Paste an https:// feed or site URL")

    # Discovering a private-network address runs asynchronously via start_async/handle_async
    view
    |> form("#inventory-private-form", %{"url" => "https://127.0.0.1/feed.xml"})
    |> render_change()

    view |> element("#inventory-discover") |> render_click()
    assert render_async(view) =~ "private network"
    assert has_element?(view, "#inventory-discover-notice", "private network")

    view
    |> form("#inventory-private-form", %{
      "name" => "Desk Alpha Wire",
      "url" => "https://127.0.0.1/feed.xml",
      "kind" => "feed",
      "category" => "private"
    })
    |> render_submit()

    assert has_element?(view, "#inventory-private-list", "Desk Alpha Wire")

    [private_feed] =
      Research.list_my_user_feeds!(actor: alice)
      |> Enum.filter(&(&1.visibility == :private))

    # Pull now runs asynchronously via start_async/handle_async without blocking LiveView events
    view |> element("#private-pull-#{private_feed.id}") |> render_click()
    assert render_async(view) =~ "private network"
    assert has_element?(view, "#inventory-action-notice", "Desk Alpha Wire")

    # Reject non-https private feed URLs cleanly
    view
    |> form("#inventory-private-form", %{
      "name" => "Insecure Feed",
      "url" => "http://insecure.example.com/feed.xml",
      "kind" => "feed",
      "category" => "private"
    })
    |> render_submit()

    assert has_element?(view, "#inventory-form-notice", "https")

    # Record a pulled item on Alice's private feed (simulating UserFeed.Collect)
    {:ok, _item} =
      Research.record_user_feed_item(
        %{
          user_feed_id: private_feed.id,
          owner_id: alice.human_account_id,
          url: "https://private-desk.example.com/notes/1",
          title: "Confidential liquidity desk briefing",
          summary: "Internal desk flow memo.",
          publisher: "Desk Alpha Wire",
          published_at: DateTime.utc_now()
        },
        actor: %System{}
      )

    # Alice sees her private pulled item on /inventory
    {:ok, alice_view, alice_html} = live(signed_in(alice_account), "/inventory")
    assert alice_html =~ "Confidential liquidity desk briefing"
    assert has_element?(alice_view, "#inventory-items-list", "Desk Alpha Wire")

    # Alice can pin and apply keyword shaping rules directly on /inventory
    alice_view |> element("#private-pin-#{private_feed.id}") |> render_click()
    assert has_element?(alice_view, "#private-pin-#{private_feed.id}[aria-pressed=true]")

    alice_view
    |> form("#private-shape-#{private_feed.id}-form", %{
      "include_keywords" => "",
      "exclude_keywords" => "confidential",
      "highlight_keywords" => "liquidity"
    })
    |> render_submit()

    assert has_element?(alice_view, "#inventory-items-filtered-empty")
    assert has_element?(alice_view, "#inventory-toggle-shaped")
    alice_view |> element("#inventory-toggle-shaped") |> render_click()
    assert has_element?(alice_view, "#inventory-items-list", "Matched: liquidity")

    # Clear shaping rules before checking Bob's isolation and removal
    alice_view
    |> element("#private-shape-#{private_feed.id} button[phx-click=clear_feed_shaping]")
    |> render_click()

    assert has_element?(
             alice_view,
             "#inventory-items-list",
             "Confidential liquidity desk briefing"
           )

    # Bob CANNOT see Alice's private feed or pulled items via LiveView or Ash actions
    {:ok, _bob_view, bob_html} = live(signed_in(bob_account), "/inventory")
    refute bob_html =~ "Desk Alpha Wire"
    refute bob_html =~ "Confidential liquidity desk briefing"
    assert Research.list_my_user_feeds!(actor: bob) == []
    assert Research.list_my_user_feed_items!(actor: bob) == []
    assert {:ok, nil} = Research.get_user_feed(private_feed.id, actor: bob)
    assert {:error, %Ash.Error.Forbidden{}} = Research.pause_user_feed(private_feed, actor: bob)
    assert {:error, %Ash.Error.Forbidden{}} = Research.remove_user_feed(private_feed, actor: bob)

    # Private feed entry never enters the Public Lake
    {:ok, _lake_view, lake_html} = live(visitor(), "/lake")
    refute lake_html =~ "Confidential liquidity desk briefing"

    # Alice can pause, resume, and remove her private feed cleanly
    alice_view |> element("#private-pause-#{private_feed.id}") |> render_click()
    assert has_element?(alice_view, "#private-resume-#{private_feed.id}")
    alice_view |> element("#private-resume-#{private_feed.id}") |> render_click()
    assert has_element?(alice_view, "#private-pause-#{private_feed.id}")
    alice_view |> element("#private-remove-#{private_feed.id}") |> render_click()
    refute has_element?(alice_view, "#private-feed-#{private_feed.id}")
  end

  defp signed_in(account) do
    {:bootstrap, claim} = SessionAuthority.renew(nil)
    {:ok, :bind, claim} = SessionAuthority.sign_in(claim, account.id)
    Plug.Test.init_test_session(visitor(), SessionAuthority.session(claim))
  end

  defp visitor do
    build_conn()
    |> put_req_header("accept", "text/html")
    |> Plug.Conn.put_private(:live_view_connect_info, %{})
  end
end
