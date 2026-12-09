defmodule ChainagentWeb.BreakUiFixesTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias Chainagent.Autotake.{DSL, Operations}
  alias Chainagent.Research.{MarketPrice, TakeScaffold}
  alias ChainagentWeb.Components.{AutotakeParts, BoardThreads, Edition, HomePicture}
  alias ChainagentWeb.{Format, HomeWorkbench, TelemetryViews}

  describe "ChainagentWeb.Format" do
    test "int/1 formats counts with thousands separators and handles nil/negatives" do
      assert Format.int(0) == "0"
      assert Format.int(42) == "42"
      assert Format.int(1_234) == "1,234"
      assert Format.int(1_234_567) == "1,234,567"
      assert Format.int(-42_000) == "-42,000"
      assert Format.int(nil) == "0"
    end

    test "count/3 handles singular, zero, and plural with comma grouping" do
      assert Format.count(0, "wallet", "wallets") == "0 wallets"
      assert Format.count(1, "wallet", "wallets") == "1 wallet"
      assert Format.count(2, "wallet", "wallets") == "2 wallets"
      assert Format.count(1_000, "node", "nodes") == "1,000 nodes"
      assert Format.count(1, "arrival", "arrivals") == "1 arrival"
    end

    test "percent/2 never emits double +- signs and handles nil and Decimal" do
      assert Format.percent(12.34, signed: true) == "+12.34%"
      assert Format.percent(-2.45, signed: true) == "-2.45%"
      assert Format.percent(0, signed: true) == "0%"
      assert Format.percent(Decimal.new("-4.20"), signed: true) == "-4.2%"
      assert Format.percent(Decimal.new("15.5"), signed: false) == "15.5%"
      assert Format.percent(nil) == "N/A"
    end

    test "decimal/2 formats numbers cleanly with thousands separators" do
      assert Format.decimal(91_250.5) == "91,250.5"
      assert Format.decimal(Decimal.new("100000.00")) == "100,000"
      assert Format.decimal(Decimal.new("0.0045"), max_dp: 4) == "0.0045"
      assert Format.decimal(nil) == ""
    end

    test "truncate/2 and short_url/2 compact long strings and URLs cleanly" do
      assert Format.truncate("short", 20) == "short"
      assert Format.truncate(nil, 20) == ""
      truncated = Format.truncate(String.duplicate("a", 50), 10)
      assert String.ends_with?(truncated, "…")
      assert String.length(truncated) == 10

      assert Format.short_url("https://example.com/") == "example.com"

      long_url =
        "https://reports.northwind.example.com/2026/12/quarterly/deep-dive-analysis/final-report-v9.pdf?utm=123456789"

      short = Format.short_url(long_url, 48)
      assert String.starts_with?(short, "reports.northwind.example.com/")
      assert String.contains?(short, "…")
      assert String.length(short) < String.length(long_url)
    end

    test "status_label/1 humanizes raw atom statuses" do
      assert Format.status_label(:in_app) == "In-app"
      assert Format.status_label(:webhook_ok) == "Webhook delivered"
      assert Format.status_label(:webhook_failed) == "Webhook failed"
      assert Format.status_label(:active) == "Active"
      assert Format.status_label(:paused) == "Paused"
      assert Format.status_label(:custom_state) == "Custom state"
    end
  end

  describe "MarketPrice.figure/2" do
    test "formats USD and percent units and accepts numeric or nil unit inputs" do
      assert MarketPrice.figure(Decimal.new("91250.50"), :usd) == "$91,250.50"
      assert MarketPrice.figure(Decimal.new("34.8"), :usd) == "$34.80"
      assert MarketPrice.figure(Decimal.new("0.0045"), :usd) == "$0.0045"
      assert MarketPrice.figure(Decimal.new("63.4"), :percent) == "63.4%"
      assert MarketPrice.figure(Decimal.new("63.4"), nil) == "63.4%"
      assert MarketPrice.figure(50, :percent) == "50%"
      assert MarketPrice.figure(34.8, :usd) == "$34.80"
    end
  end

  describe "BoardThreads.group/1 and depth-2+ replies" do
    test "flattens depth-2 and depth-3 replies under their root chronologically without dropping any" do
      t1 = ~U[2026-12-01 10:00:00Z]
      t2 = ~U[2026-12-01 10:05:00Z]
      t3 = ~U[2026-12-01 10:10:00Z]
      t4 = ~U[2026-12-01 10:15:00Z]

      posts = [
        %{id: "p4", parent_post_id: "p3", inserted_at: t4, author_name: "Dave", content: "Depth 3"},
        %{id: "p3", parent_post_id: "p2", inserted_at: t3, author_name: "Cara", content: "Depth 2"},
        %{id: "p2", parent_post_id: "p1", inserted_at: t2, author_name: "Bob", content: "Depth 1"},
        %{id: "p1", parent_post_id: nil, inserted_at: t1, author_name: "Alice", content: "Root"}
      ]

      [thread] = BoardThreads.group(posts)
      assert thread.root.id == "p1"
      assert Enum.map(thread.replies, & &1.id) == ["p2", "p3", "p4"]
    end

    test "handles parent_post_id cycles without infinite recursion" do
      posts = [
        %{id: "a", parent_post_id: "b", inserted_at: ~U[2026-12-01 10:00:00Z]},
        %{id: "b", parent_post_id: "a", inserted_at: ~U[2026-12-01 10:01:00Z]}
      ]

      assert is_list(BoardThreads.group(posts))
    end

    test "renders In reply to indicator for depth-2 replies and truncates linked reference chips with tooltip" do
      long_title = String.duplicate("Long thesis title ", 8)

      root = %{
        id: "r1",
        parent_post_id: nil,
        kind: :publish,
        author_display_name: "Alice",
        subject: "Root thread",
        content: "Opening thesis note",
        take_id: "t1",
        take: %{id: "t1", title: long_title},
        referenced_take_ids: [],
        referenced_chain_ids: ["c1"],
        inserted_at: ~U[2026-12-01 10:00:00Z]
      }

      reply1 = %{
        id: "r2",
        parent_post_id: "r1",
        kind: :comment,
        author_display_name: "Bob",
        content: "Direct reply",
        referenced_take_ids: [],
        referenced_chain_ids: [],
        inserted_at: ~U[2026-12-01 10:05:00Z]
      }

      reply2 = %{
        id: "r3",
        parent_post_id: "r2",
        kind: :critique,
        author_display_name: "Cara",
        content: "Nested reply to Bob",
        referenced_take_ids: [],
        referenced_chain_ids: [],
        inserted_at: ~U[2026-12-01 10:10:00Z]
      }

      html =
        render_component(&BoardThreads.thread_card/1,
          prefix: "t-test",
          thread: %{root: root, replies: [reply1, reply2]},
          takes_by_id: %{"t1" => %{id: "t1", title: long_title}},
          chains_by_id: %{"c1" => %{id: "c1", title: long_title}},
          actor: nil,
          myself: nil
        )
        |> LazyHTML.from_fragment()

      assert LazyHTML.text(html) =~ "In reply to @Bob"
      assert LazyHTML.text(html) =~ "2 replies"

      take_chip = LazyHTML.query(html, ".board-tag--take")
      assert LazyHTML.attribute(take_chip, "title") == [long_title]
      assert Enum.count(LazyHTML.query(take_chip, ".board-tag__label")) == 1
    end
  end

  describe "email-safe @mentions" do
    test "does not hijack email addresses as @mention chips while preserving real mentions" do
      message = "Contact bartholomew.fitzgerald@northwind.example.com and ping @Kai, then @Rae!"

      html =
        render_component(&AutotakeParts.post_content/1, text: message) |> LazyHTML.from_fragment()

      mentions = Enum.map(LazyHTML.query(html, ".board-mention"), &LazyHTML.text/1)
      assert mentions == ["@Kai", "@Rae"]
      assert LazyHTML.text(html) =~ "bartholomew.fitzgerald@northwind.example.com"
    end
  end

  describe "TelemetryViews Unicode slug and formatted counts" do
    test "preserves Unicode letters in stream slugs and formats counts" do
      placed = [
        %{
          item: %{
            id: "s1",
            title: "Item one",
            label: :signal,
            publisher: nil,
            url: "https://example.com/item-1",
            inserted_at: ~U[2026-12-09 10:00:00Z],
            stream: %{name: "日本語ニュースフィード"},
            market_id: nil
          },
          chains: [],
          chain_count: 1
        }
      ]

      slice = Chainagent.Research.Slice.at(:week, ~U[2026-12-09 12:00:00Z])
      stage = TelemetryViews.pipeline_payload(placed, [], [], slice)
      str_node = Enum.find(stage.nodes, &(&1.id == "str-1"))
      assert str_node != nil
      assert str_node.label != ""
      assert str_node.label =~ "日本語ニュースフィード"
    end
  end

  describe "TakeScaffold sentence splitting" do
    test "does not split clauses on dots inside emails, domains, or decimal numbers" do
      scaffold =
        TakeScaffold.build(
          "Ops at ops@acme.io posted on reports.acme.com that BTC 91.5k breaks resistance so crypto rallies",
          include_db_markets?: false
        )

      all_text = Enum.map_join(scaffold.steps, " ", & &1.text)
      refute Enum.any?(scaffold.steps, &(&1.label == "io" or &1.label == "com"))
      assert all_text != ""
    end
  end

  describe "Operations.fork_title/1 and DSL pair length cap" do
    test "fork_title/1 keeps long titles within 160 characters" do
      assert Operations.fork_title("ETH Thesis") == "ETH Thesis (Fork)"
      assert Operations.fork_title(nil) == "Untitled (Fork)"

      long = String.duplicate("X", 160)
      forked = Operations.fork_title(long)
      assert String.length(forked) <= 160
      assert String.ends_with?(forked, " (Fork)")
    end

    test "DSL.parse/1 rejects asset pairs exceeding 32 characters cleanly" do
      oversized = String.duplicate("A", 35) <> "-USD"

      assert {:error, :invalid_universe, msg} =
               DSL.parse(%{"type" => "buy_and_hold", "universe" => [oversized]})

      assert msg =~ "32"

      assert {:ok, parsed} =
               DSL.parse(%{"type" => "buy_and_hold", "universe" => ["BTC-USD", "ETH-USD"]})

      assert parsed.universe == ["BTC-USD", "ETH-USD"]
    end
  end

  describe "Crash guards on sparse data" do
    test "Edition.open_chain/1 renders :chain node with nil title without crashing" do
      chain = %{
        id: "ch-1",
        title: "Parent chain",
        nodes: [
          %{id: "n-1", kind: :chain, title: nil, note: nil, referenced_chain: %{title: "Nested chain"}}
        ],
        planes: [%{on: ~D[2026-12-01], node_ids: ["n-1"]}]
      }

      html =
        render_component(&Edition.open_chain/1,
          id: "ed-test",
          chain: chain,
          placed: MapSet.new(["n-1"]),
          myself: nil
        )

      assert html =~ "Nested chain"
    end

    test "HomePicture.build/1 handles empty readings, empty feed, and nil event date without crashing" do
      today = ~D[2026-12-09]
      wb = HomeWorkbench.new(today)

      sparse_custom = [
        %{
          id: "sparse-series",
          chain: "core",
          kind: :series,
          tag: :signal,
          title: "Empty series node",
          side: :supports,
          strength: 1,
          importance: 3,
          subtracted?: false,
          on: nil,
          since: today,
          readings: [],
          feed: [],
          rise: :supports,
          origin: :public,
          custom?: true
        },
        %{
          id: "sparse-event",
          chain: "core",
          kind: :event,
          tag: :fact,
          polarity: :bullish,
          title: "Undated event node",
          side: :supports,
          strength: 2,
          importance: 3,
          subtracted?: false,
          on: nil,
          since: nil,
          readings: nil,
          feed: nil,
          rise: nil,
          origin: :public,
          custom?: true
        }
      ]

      sparse_wb = %{wb | custom_nodes: sparse_custom}
      pic = HomePicture.build(sparse_wb)

      html = render_component(&HomePicture.picture/1, id: "hp-test", picture: pic)
      assert html =~ "hp-test"
      assert html =~ "Empty series node"
      assert html =~ "Undated event node"
    end
  end
end
