defmodule ChainagentWeb.MarketsPagesTest do
  # The pages that show markets:
  # - an admin adds a market under Markets on the Streams page, sees why one is
  #   refused beside its box, and pauses, resumes and removes it, with the large
  #   move that makes a Lake item shown above them;
  # - anyone opens a market's page: its question, its latest price, its venue
  #   with a link to the market there, its moves and the public chains tied to
  #   it, never a private one; a day's page shows that day's move; any other id
  #   or day is not found;
  # - a chain tied to a market shows it under Market, its price beside each dated
  #   day of the Timeline and a line heading it, and a price track on the canvas;
  #   an undated day shows none;
  # - an owner ties a chain from its editor, sees the market in what publishing
  #   shows, and unties it.
  # Polymarket is `Gamma` below; no test calls the real one.
  use ExUnit.Case, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]

  alias Chainagent.Accounts.SessionAuthority
  alias Chainagent.Actors.System
  alias Chainagent.{Research, ResearchFixtures}
  alias Chainagent.Research.{Market, MarketPrice}
  alias Chainagent.Research.Market.Move

  @endpoint ChainagentWeb.Endpoint

  defmodule Gamma do
    # Polymarket's market lookup for one market; any other slug has none.
    def request(:get, "https://gamma-api.polymarket.com/markets?slug=harbour-reopens", _opts) do
      body =
        JSON.encode!([
          %{
            "slug" => "harbour-reopens",
            "question" => "Will the harbour reopen by December?",
            "closed" => false,
            "outcomes" => JSON.encode!(["Yes", "No"]),
            "clobTokenIds" => JSON.encode!(["111", "222"]),
            "endDate" => "2026-12-31T12:00:00Z"
          }
        ])

      {:ok, %{status: 200, headers: [{"content-type", "application/json"}], body: body}}
    end

    def request(:get, "https://gamma-api.polymarket.com/" <> _other, _opts),
      do: {:ok, %{status: 200, headers: [{"content-type", "application/json"}], body: "[]"}}
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Chainagent.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    Application.put_env(:regent_http, :public_client, Gamma)
    on_exit(fn -> Application.delete_env(:regent_http, :public_client) end)
    :ok
  end

  test "an admin adds, pauses, resumes and removes a market, and sees why one is refused" do
    {:ok, view, _html} = live(admin(), "/admin/streams")
    assert has_element?(view, "#markets-large-move", "10 percentage points within 24 hours")
    assert has_element?(view, "#markets-empty")

    add = fn link, outcome ->
      view
      |> form("#markets-form", market: %{link: link, outcome: outcome})
      |> render_submit()
    end

    add.("https://polymarket.com/event/harbour/harbour-reopens", "yes")
    [market] = Research.list_markets!()
    row = "#market-#{market.id}"
    assert has_element?(view, "#{row} h3 a[href='/markets/#{market.id}']", market.name)
    assert has_element?(view, "#{row}-state", "Active")
    assert has_element?(view, "#{row}-read", "Not yet")
    assert has_element?(view, "#{row}-price", "None yet")
    assert has_element?(view, "#{row}-failure", "None")

    add.("harbour-reopens", "Yes")
    assert has_element?(view, "#markets-link-errors", "That market is already listed.")
    add.("harbour-sinks", "Yes")
    assert has_element?(view, "#markets-link-errors", "Polymarket has no market at that link.")

    view |> element("#{row}-pause") |> render_click()
    assert has_element?(view, "#{row}-state", "Paused")
    view |> element("#{row}-resume") |> render_click()
    assert has_element?(view, "#{row}-state", "Active")
    view |> element("#{row}-remove") |> render_click()
    refute has_element?(view, row)
    assert Ash.get!(Market, market.id).state == :removed
  end

  test "anyone opens a market's page with its price, moves and public chains; a day's page shows its move" do
    market = market!()
    {owner, _account} = ResearchFixtures.person()
    public = tied_chain!(owner, market, "The harbour reopens in time.")
    {:ok, _public} = ResearchFixtures.publish(public.id, owner)
    tied_chain!(owner, market, "A private hunch about the harbour.")
    now = DateTime.utc_now()

    Research.note_market_move!(
      %{
        url: Move.url(market, DateTime.to_date(now)),
        title: "Will the harbour reopen by December? Yes moved from 41% to 55% in a day",
        publisher: "Polymarket",
        excerpt: "Yes was 41% and 55%, on Polymarket.",
        published_at: now,
        published_on: DateTime.to_date(now),
        read_at: now,
        market_id: market.id
      },
      actor: %System{}
    )

    {:ok, view, _html} = live(visitor(), "/markets/#{market.id}")
    assert has_element?(view, "#market-page h1", "Will the harbour reopen by December?")
    assert has_element?(view, "#market-price", "55%")
    assert has_element?(view, "#market-venue[href='#{market.url}']", "Polymarket")
    assert has_element?(view, "#market-chart")
    assert has_element?(view, "#market-moves-list", "Yes moved from 41% to 55% in a day")
    assert has_element?(view, "#market-chains-list", "The harbour reopens in time.")
    refute render(view) =~ "A private hunch about the harbour."

    {:ok, day, _html} = live(visitor(), "/markets/#{market.id}/#{Date.utc_today()}")
    assert has_element?(day, "#market-day-move", "Yes moved from 41% to 55% in a day")
    {:ok, earlier, _html} = live(visitor(), "/markets/#{market.id}/2026-01-02")
    assert has_element?(earlier, "#market-day-none")

    for path <- ["/markets/#{market.id}/2026-02-30", "/markets/#{Ecto.UUID.generate()}"] do
      assert_raise ChainagentWeb.NotFoundError, fn -> live(visitor(), path) end
    end
  end

  test "a tied chain shows its market, the price beside each dated day and a line heading its Timeline" do
    market = market!()
    {owner, _account} = ResearchFixtures.person()
    chain = tied_chain!(owner, market, "The harbour reopens in time.")
    ResearchFixtures.evidence!(chain.id, owner, %{title: "Cranes repaired", event_on: ~D[2026-11-03]})
    ResearchFixtures.evidence!(chain.id, owner, %{title: "No date"})
    {:ok, _public} = ResearchFixtures.publish(chain.id, owner)

    {:ok, view, _html} = live(visitor(), "/chains/#{chain.id}")
    assert has_element?(view, "#chain-market a[href='/markets/#{market.id}']", market.name)
    assert has_element?(view, "#chain-market-card-price", "55%")
    assert has_element?(view, "#chain-market-card-venue[href='#{market.url}']", "Polymarket")
    assert has_element?(view, "#chain-planes-price-2026-11-02", "Yes 41.5%")
    assert has_element?(view, "#chain-planes-price-2026-11-03", "Yes 55%")
    assert length(Regex.scan(~r/class="chain-plane__price"/, render(view))) == 2
    assert has_element?(view, "#chain-price svg[role='img'][aria-label*='41.5% on 2 Nov 2026']")
    assert has_element?(view, "#chain-price-venue[href='#{market.url}']", "Polymarket")
    assert has_element?(view, "#chain-canvas-price")
    assert has_element?(view, "#chain-canvas-lane-price a[href='#{market.url}']", "Polymarket")
  end

  test "an owner ties a chain from its editor, sees the market in the publish preview, and unties it" do
    market = market!()
    {owner, account} = ResearchFixtures.person()
    chain = ResearchFixtures.chain!(owner)
    ResearchFixtures.evidence!(chain.id, owner, %{event_on: ~D[2026-11-02]})
    {:ok, view, _html} = live(signed_in(account), "/app/chains/#{chain.id}/edit?show=edit")

    view |> form("#market-form", market: %{market_id: market.id}) |> render_submit()
    assert Research.get_chain!(chain.id, actor: owner).market_id == market.id
    assert has_element?(view, "#chain-edit-market", market.name)

    view |> element("#chain-publish") |> render_click()
    assert has_element?(view, "#chain-preview-market", "Will the harbour reopen by December? · Yes")

    view |> element("#chain-untie") |> render_click()
    assert Research.get_chain!(chain.id, actor: owner).market_id == nil
    refute has_element?(view, "#chain-edit-market")
  end

  test "a chain tied to a market since removed, the only one listed, can still be untied" do
    market = market!()
    {owner, account} = ResearchFixtures.person()
    chain = tied_chain!(owner, market, "The harbour reopens before December.")
    Ash.Seed.update!(market, %{state: :removed})
    {:ok, view, _html} = live(signed_in(account), "/app/chains/#{chain.id}/edit?show=edit")

    assert has_element?(view, "#chain-edit-market", market.name)
    refute has_element?(view, "#market-choice")

    view |> element("#chain-untie") |> render_click()
    assert Research.get_chain!(chain.id, actor: owner).market_id == nil
    refute has_element?(view, "#market-form")
    assert has_element?(view, "#chain-markets-none")
  end

  # A listed market with prices on 2 and 3 November, the last of each day standing.
  defp market! do
    market =
      Ash.Seed.seed!(Market, %{
        venue: :polymarket,
        slug: "harbour-reopens",
        name: "Will the harbour reopen by December?",
        url: "https://polymarket.com/market/harbour-reopens",
        outcome: "Yes",
        token: "111"
      })

    for {hour, price} <- [
          {~U[2026-11-02 09:00:00Z], "40.00"},
          {~U[2026-11-02 23:00:00Z], "41.50"},
          {~U[2026-11-03 10:00:00Z], "55.00"}
        ],
        do: Ash.Seed.seed!(MarketPrice, %{market_id: market.id, hour: hour, price: price})

    market
  end

  # A chain of `owner`'s with one dated item, tied to `market`.
  defp tied_chain!(owner, market, claim) do
    chain = ResearchFixtures.chain!(owner, %{claim: claim})
    ResearchFixtures.evidence!(chain.id, owner, %{event_on: ~D[2026-11-02]})
    chain = Research.get_chain!(chain.id, actor: owner)

    Research.tie_chain!(chain, %{market_id: market.id, expected_revision: chain.revision},
      actor: owner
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

  # The admin page's read asks RegentAgents' own admin list too.
  defp admin do
    {_person, account} = ResearchFixtures.person()

    for app <- [:chainagent, :regent_agents] do
      old = Application.fetch_env(app, :admins)
      Application.put_env(app, :admins, [account.privy_user_id])

      on_exit(fn ->
        case old do
          {:ok, value} -> Application.put_env(app, :admins, value)
          :error -> Application.delete_env(app, :admins)
        end
      end)
    end

    signed_in(account)
  end
end
