defmodule ChainagentWeb.SignalDeckLiveTest do
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.{Repo, Research}
  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.Actors.System
  alias Chainagent.Research.{DataCatalog, DeckCodec}

  @endpoint ChainagentWeb.Endpoint

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  test "visitor opens Signal Deck, switches starter presets, shapes lanes, collapses columns, and loads shared deck links" do
    {:ok, _src1} =
      Research.collect_source(
        %{
          url: "https://openai.com/news/reasoning-update",
          title: "OpenAI reasoning benchmark release",
          publisher: "OpenAI",
          summary: "New frontier reasoning model benchmarks and pricing.",
          published_at: DateTime.utc_now()
        },
        actor: %System{}
      )

    {:ok, _src2} =
      Research.collect_source(
        %{
          url: "https://openai.com/news/sponsored-podcast-recap",
          title: "Sponsored podcast recap on benchmarks",
          publisher: "OpenAI",
          summary: "Weekly audio recap.",
          published_at: DateTime.utc_now()
        },
        actor: %System{}
      )

    {:ok, view, _html} = live(visitor(), "/feed?tab=deck")
    assert has_element?(view, "#feed-signal-deck")
    assert has_element?(view, "#feed-tab-deck[aria-selected=true]")

    # Switch to AI Research starter deck
    view |> element("#feed-signal-deck-preset-ai_research") |> render_click()
    assert has_element?(view, "#deck-col-catalog-openai_news")
    assert has_element?(view, "#deck-col-catalog-openai_news", "OpenAI reasoning benchmark release")

    # Apply exclude keyword rule on the OpenAI lane
    view |> element("#deck-shape-toggle-catalog-openai_news") |> render_click()

    view
    |> form("#deck-shaper-catalog-openai_news", %{
      "include_keywords" => "",
      "exclude_keywords" => "podcast",
      "highlight_keywords" => "benchmark"
    })
    |> render_submit()

    assert has_element?(view, "#deck-col-catalog-openai_news", "OpenAI reasoning benchmark release")
    refute has_element?(view, "#deck-col-catalog-openai_news", "Sponsored podcast recap")

    # Collapse and re-expand a column
    view |> element("#deck-collapse-catalog-openai_news") |> render_click()
    assert has_element?(view, "#deck-expand-catalog-openai_news")
    view |> element("#deck-expand-catalog-openai_news") |> render_click()
    assert has_element?(view, "#deck-collapse-catalog-openai_news")

    # Load a shared deck URL directly
    {:ok, macro} = DataCatalog.fetch_deck("macro_markets")
    token = macro |> DeckCodec.from_starter_deck() |> DeckCodec.encode_token()

    {:ok, shared_view, _html} = live(visitor(), "/feed?tab=deck&deck=#{token}")
    assert has_element?(shared_view, "#feed-signal-deck-preset-shared[aria-pressed=true]")
    assert has_element?(shared_view, "#deck-col-catalog-fed_press")
  end

  test "signed-in user saves starter deck, persists pin and keyword rules, and routes both Lake and private feed items to a C&E Chain" do
    {alice, alice_account} = person()
    {_bob, bob_account} = person()

    {:ok, chain} =
      Research.create_chain(
        %{
          title: "AI Inference Margin Thesis",
          claim: "Open weights compress cloud inference margins."
        },
        actor: alice
      )

    {:ok, priv_feed} =
      Research.add_user_feed(
        %{
          name: "Desk Alpha Wire",
          url: "https://desk.example.com/alpha.xml",
          visibility: :private,
          category: "private",
          kind: :feed
        },
        actor: alice
      )

    {:ok, priv_item} =
      Research.record_user_feed_item(
        %{
          user_feed_id: priv_feed.id,
          owner_id: alice.human_account_id,
          url: "https://desk.example.com/posts/gpu-utilization",
          title: "GPU inference pricing drops 30%",
          summary: "Private channel check on cloud inference margins.",
          publisher: "Desk Alpha Wire",
          published_at: DateTime.utc_now()
        },
        actor: %System{}
      )

    {:ok, view, _html} = live(signed_in(alice_account), "/feed?tab=deck")
    assert has_element?(view, "#feed-signal-deck-preset-my_feeds[aria-pressed=true]")
    assert has_element?(view, "#deck-col-feed-#{priv_feed.id}", "GPU inference pricing drops 30%")

    # Persist pin on Alice's private feed
    view |> element("#deck-pin-feed-#{priv_feed.id}") |> render_click()
    assert {:ok, %{pinned: true}} = Research.get_user_feed(priv_feed.id, actor: alice)

    # Persist keyword rules on Alice's private feed
    view |> element("#deck-shape-toggle-feed-#{priv_feed.id}") |> render_click()

    view
    |> form("#deck-shaper-feed-#{priv_feed.id}", %{
      "include_keywords" => "inference",
      "exclude_keywords" => "",
      "highlight_keywords" => "pricing"
    })
    |> render_submit()

    assert {:ok, %{include_keywords: "inference", highlight_keywords: "pricing"}} =
             Research.get_user_feed(priv_feed.id, actor: alice)

    # Route private feed item as Agree onto Alice's C&E Chain
    view
    |> element("#deck-item-feed-#{priv_feed.id}-item-#{priv_item.id} button[phx-value-stance=agree]")
    |> render_click()

    assert has_element?(
             view,
             "#deck-item-feed-#{priv_feed.id}-item-#{priv_item.id} .signal-router__done",
             "Agree"
           )

    assert {:ok, %{revision: rev}} = Research.get_chain(chain.id, actor: alice)
    assert rev >= 1

    # Switch to a starter deck and save its feeds to inventory
    view |> element("#feed-signal-deck-preset-ai_research") |> render_click()
    assert has_element?(view, "#feed-signal-deck-save-preset")
    view |> element("#feed-signal-deck-save-preset") |> render_click()
    assert length(Research.list_my_user_feeds!(actor: alice)) == 5

    # Bob never sees Alice's private feed or item on /feed?tab=deck
    {:ok, _bob_view, bob_html} = live(signed_in(bob_account), "/feed?tab=deck")
    refute bob_html =~ "Desk Alpha Wire"
    refute bob_html =~ "GPU inference pricing drops 30%"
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
