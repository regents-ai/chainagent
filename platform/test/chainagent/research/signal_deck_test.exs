defmodule Chainagent.Research.SignalDeckTest do
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  alias Chainagent.{Repo, Research}
  alias Chainagent.Actors.System
  alias Chainagent.Research.{DataCatalog, DeckCodec, SignalDeck, SignalFilter, SignalRouter}

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  describe "SignalFilter" do
    test "parses multi-word phrases, deduplicates, lowercases, and enforces caps" do
      raw = " Rate Cut, spot ETF ; rate cut\nCoWoS, , HBM4 "
      assert SignalFilter.parse_keywords(raw) == ["rate cut", "spot etf", "cowos", "hbm4"]
      assert SignalFilter.normalize_keywords(raw) == "rate cut, spot etf, cowos, hbm4"

      many = Enum.map_join(1..25, ", ", &"term#{&1}")
      assert length(SignalFilter.parse_keywords(many)) == 16

      long = String.duplicate("a", 120)
      assert [trimmed] = SignalFilter.parse_keywords(long)
      assert String.length(trimmed) == 64
    end

    test "exclude always wins over include, and highlights are counted" do
      items = [
        %{
          id: "1",
          title: "TSMC CoWoS capacity ramps for Blackwell",
          summary: "Supply chain note",
          publisher: "Wire"
        },
        %{
          id: "2",
          title: "Sponsored podcast on CoWoS chips",
          summary: "Paid placement",
          publisher: "Wire"
        },
        %{
          id: "3",
          title: "Macro CPI release beats forecast",
          summary: "Inflation update",
          publisher: "Fed"
        }
      ]

      result =
        SignalFilter.shape_items(items,
          include: "cowos, cpi",
          exclude: "sponsored",
          highlight: "blackwell, inflation"
        )

      assert result.total == 3
      assert result.shown == 2
      assert result.highlight_count == 2
      assert Enum.map(result.items, & &1.id) == ["1", "3"]
      assert hd(result.items).matched_keywords == ["blackwell"]
      assert List.last(result.items).matched_keywords == ["inflation"]

      queried =
        SignalFilter.shape_items(items,
          include: "cowos, cpi",
          exclude: "sponsored",
          query: "Blackwell"
        )

      assert Enum.map(queried.items, & &1.id) == ["1"]
    end
  end

  describe "DeckCodec" do
    test "omits private feeds and round-trips JSON, query links, fragment links, and tokens" do
      feeds = [
        %{
          visibility: :public,
          catalog_key: "fed_press",
          include_keywords: "FOMC, rate cut",
          exclude_keywords: "speech",
          highlight_keywords: "inflation",
          pinned: true
        },
        %{
          visibility: :private,
          catalog_key: nil,
          url: "https://secret.internal.example/feed.xml",
          include_keywords: "secret",
          exclude_keywords: "",
          highlight_keywords: "",
          pinned: true
        }
      ]

      spec = DeckCodec.from_user_feeds(feeds, "Macro Desk")
      assert spec.name == "Macro Desk"
      assert [%{catalog_key: "fed_press", pinned: true}] = spec.columns

      json = DeckCodec.encode_json(spec)
      refute json =~ "secret.internal.example"

      token = DeckCodec.encode_token(spec)

      for input <- [
            json,
            token,
            "https://chainagent.ai/feed?tab=deck&deck=#{token}",
            "https://chainagent.ai/feed#deck=#{token}"
          ] do
        assert {:ok, decoded} = DeckCodec.decode(input)
        assert decoded.name == "Macro Desk"
        assert [col] = decoded.columns
        assert col.catalog_key == "fed_press"
        assert col.include_keywords == "fomc, rate cut"
        assert col.exclude_keywords == "speech"
        assert col.highlight_keywords == "inflation"
        assert col.pinned == true
      end
    end

    test "rejects invalid payloads, wrong versions, and unknown catalog keys" do
      assert {:error, :empty} = DeckCodec.decode("   ")
      assert {:error, :invalid} = DeckCodec.decode("not-valid-base64!!!")
      assert {:error, :unsupported_version} = DeckCodec.decode(~s({"version": 99, "columns": []}))

      assert {:error, :no_valid_columns} =
               DeckCodec.decode(~s({"version": 1, "columns": [{"catalog_key": "bogus_feed"}]}))
    end
  end

  describe "UserFeed shaping, SignalDeck isolation, and SignalRouter.route_url" do
    test "persists keyword rules and pin state with owner-only authorization" do
      {alice, _alice_acc} = person()
      {bob, _bob_acc} = person()

      {:ok, feed} =
        Research.add_user_feed(
          %{
            name: "Desk Alpha Wire",
            url: "https://desk.example.com/private.xml",
            visibility: :private,
            category: "private",
            kind: :feed
          },
          actor: alice
        )

      {:ok, shaped} =
        Research.shape_user_feed(
          feed,
          %{
            include_keywords: "HBM4, CoWoS",
            exclude_keywords: "podcast",
            highlight_keywords: "NVDA, yield",
            pinned: true
          },
          actor: alice
        )

      assert shaped.include_keywords == "hbm4, cowos"
      assert shaped.exclude_keywords == "podcast"
      assert shaped.highlight_keywords == "nvda, yield"
      assert shaped.pinned == true

      assert {:error, %Ash.Error.Forbidden{}} =
               Research.shape_user_feed(shaped, %{pinned: false}, actor: bob)
    end

    test "SignalDeck keeps private feed columns isolated and sorts pinned columns first" do
      {alice, _alice_acc} = person()

      {:ok, pub_feed} =
        Research.add_user_feed(
          %{
            name: "Federal Reserve Press Releases",
            url: "https://www.federalreserve.gov/feeds/press_all.xml",
            visibility: :public,
            catalog_key: "fed_press",
            category: "macro",
            kind: :feed
          },
          actor: alice
        )

      {:ok, priv_feed} =
        Research.add_user_feed(
          %{
            name: "Desk Alpha Wire",
            url: "https://desk.example.com/private.xml",
            visibility: :private,
            category: "private",
            kind: :feed,
            pinned: true,
            highlight_keywords: "liquidity"
          },
          actor: alice
        )

      {:ok, priv_item} =
        Research.record_user_feed_item(
          %{
            user_feed_id: priv_feed.id,
            owner_id: alice.human_account_id,
            url: "https://desk.example.com/notes/42",
            title: "Desk liquidity alert",
            summary: "Funding spread widening.",
            publisher: "Desk Alpha Wire",
            published_at: DateTime.utc_now()
          },
          actor: %System{}
        )

      public_event = %{
        id: Ecto.UUID.generate(),
        source: %{
          id: Ecto.UUID.generate(),
          url: "https://www.federalreserve.gov/newsevents/pressreleases/monetary20261216a.htm",
          title: "FOMC statement holds rates steady",
          summary: "Federal Reserve press release.",
          excerpt: nil,
          publisher: "Board of Governors of the Federal Reserve",
          published_at: DateTime.utc_now(),
          inserted_at: DateTime.utc_now(),
          stream: %{name: "Fed", url: "https://www.federalreserve.gov/feeds/press_all.xml"}
        },
        tickers: ["FED"],
        watchlist_matches: [],
        market_mover?: false,
        price_markers: [],
        suggested_chain_id: nil
      }

      built =
        SignalDeck.build(%{
          preset: "my_feeds",
          user_feeds: [pub_feed, priv_feed],
          user_feed_items: [priv_item],
          daily_events: [public_event],
          watchlist: []
        })

      assert [first_col, second_col] = built.columns
      # Pinned private feed sorts first and only shows its own private item
      assert first_col.title == "Desk Alpha Wire"
      assert first_col.pinned? == true
      assert first_col.highlight_count == 1
      assert [%{title: "Desk liquidity alert", private?: true}] = first_col.items

      # Public catalog feed merges matching live daily events
      assert second_col.title == "Federal Reserve Press Releases"
      assert [%{title: "FOMC statement holds rates steady"}] = second_col.items
    end

    test "route_url places a private feed item onto a private C&E Chain without leaking to Public Lake" do
      {alice, _alice_acc} = person()
      {bob, _bob_acc} = person()

      {:ok, chain} =
        Research.create_chain(
          %{
            title: "Liquidity tightening thesis",
            claim: "Secured funding spreads widen into year-end."
          },
          actor: alice
        )

      item = %{
        url: "https://private-desk.example.com/memo/99",
        title: "Year-end repo stress memo",
        publisher: "Desk Alpha Wire",
        published_at: DateTime.utc_now()
      }

      assert {:ok, %{chain: routed_chain, bearing: :supports}} =
               SignalRouter.route_url(alice, chain.id, item, "agree")

      assert routed_chain.id == chain.id

      # Source stays private (not brought to Public Lake) and unreadable by Bob
      {:ok, source} = Research.get_source_by_url(item.url, actor: alice, load: [:in_lake])
      assert source != nil
      assert source.in_lake == false
      assert {:ok, nil} = Research.get_source_by_url(item.url, actor: bob)
    end

    test "DataCatalog exposes 46 curated feeds and 5 starter decks" do
      feeds = DataCatalog.list()
      assert length(feeds) == 46
      assert length(Enum.uniq_by(feeds, & &1.key)) == 46
      assert length(Enum.uniq_by(feeds, & &1.url)) == 46
      assert length(DataCatalog.starter_keys()) == 4
      assert length(DataCatalog.decks()) == 5

      for deck <- DataCatalog.decks() do
        assert {:ok, ^deck} = DataCatalog.fetch_deck(deck.key)

        for col <- deck.columns do
          assert {:ok, _feed} = DataCatalog.fetch(col.catalog_key)
        end
      end
    end
  end
end
