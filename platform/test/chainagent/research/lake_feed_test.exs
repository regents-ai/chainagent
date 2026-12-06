defmodule Chainagent.Research.LakeFeedTest do
  # Invariant: anyone reads the Lake and the Feed by slice of time, a page at a
  # time, as every agent surface answers them (`Research.read_lake/read_feed`):
  # - the Lake lists the items that arrived in an hour or a day, newest first,
  #   with how many arrived and how many of each label, by label and by Stream;
  # - the Feed lists the items public chains placed in an hour, a day or a week,
  #   ranked by the people who placed each, each person once however many chains
  #   they placed it on, with how many public chains did and which; a chain built
  #   on another places none of its items again; a chain published later counts
  #   its placements from when it was published; ties go to the later placement,
  #   then the later id;
  # - a private chain is never counted or shown, in the Feed or in an item's
  #   count of chains, whoever reads;
  # - an item's label shows wherever the item is read.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  alias Chainagent.{Repo, Research}
  alias Chainagent.Actors.System

  @reasons %{hype: "promotion", fact: "event", signal: "early_sign"}

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    key = Application.get_env(:regent_jev, :api_key)
    Application.delete_env(:regent_jev, :api_key)
    on_exit(fn -> Application.put_env(:regent_jev, :api_key, key) end)
    :ok
  end

  test "the Lake lists a slice's items newest first, with its counts, by label and Stream, a page at a time" do
    harbour = stream!("Harbour")
    grain = stream!("Grain")

    strike = item!("strike", harbour, :fact)
    ships = item!("ships", harbour, :signal)
    wheat = item!("wheat", grain, :fact)
    old = item!("old", grain, :hype)
    arrived(strike, 1)
    arrived(ships, 2)
    arrived(wheat, 3)
    # An item from the hour before, in the slice before.
    arrived(old, -3_595)

    assert {:ok, page} = Research.read_lake(%{limit: 2})
    assert page.slice.size == :hour
    assert page.counts == %{arrived: 3, hype: 0, fact: 2, signal: 1}
    assert ids(page.items) == [wheat.id, ships.id]
    assert page.pagination.has_more

    assert {:ok, more} = Research.read_lake(%{limit: 2, after: page.pagination.next_cursor})
    assert ids(more.items) == [strike.id]
    refute more.pagination.has_more

    [item | _] = page.items
    assert item.stream == %{id: grain.id, name: "Grain"}
    assert {item.label, item.public_chain_count} == {:fact, 0}

    assert {:ok, %{items: facts}} = Research.read_lake(%{label: :fact})
    assert ids(facts) == [wheat.id, strike.id]

    assert {:ok, %{items: from_harbour, counts: counts}} =
             Research.read_lake(%{stream: harbour.id})

    assert ids(from_harbour) == [ships.id, strike.id]
    assert counts == %{arrived: 2, hype: 0, fact: 1, signal: 1}

    earlier = DateTime.add(page.slice.starts_at, -1, :second)

    assert {:ok, %{items: before, counts: %{arrived: 1, hype: 1}}} =
             Research.read_lake(%{at: earlier})

    assert ids(before) == [old.id]

    # A day holds the hour before too, unless that hour was yesterday.
    assert {:ok, %{counts: %{arrived: arrived}}} = Research.read_lake(%{slice: :day})
    assert arrived == if(DateTime.to_date(earlier) == Date.utc_today(), do: 4, else: 3)

    assert {:error, _bad_cursor} = Research.read_lake(%{after: "not-a-cursor"})
  end

  test "the Feed ranks by the people who placed each item, never a private chain, a page at a time" do
    {alice, _account} = person()
    {bob, _account} = person()
    {carol, _account} = person()
    {dave, _account} = person()
    {reader, _account} = person()

    strike = source(%{url: "https://harbour.example.com/strike"})
    ships = source(%{url: "https://harbour.example.com/ships"})
    wheat = source(%{url: "https://harbour.example.com/wheat"})
    secret = source(%{url: "https://harbour.example.com/secret"})

    # Alice places the strike on two chains and counts once; Bob places it too.
    first = public_chain!(alice, [strike, ships])
    second = public_chain!(alice, [strike])
    bobs = public_chain!(bob, [strike])
    wheats = public_chain!(carol, [wheat])

    # A private chain adds nothing, whoever's it is.
    private = chain!(alice, %{title: "Hidden"})
    evidence!(private.id, alice, %{sources: [ships, secret]})
    evidence!(private.id, alice, %{title: "Again", sources: [secret]})
    bobs_private = chain!(bob, %{title: "Bob's notes"})
    evidence!(bobs_private.id, bob, %{sources: [ships]})

    # A chain built on Alice's places nothing of hers again.
    nested = chain!(dave, %{title: "Built on it"})
    reference!(nested.id, dave, first.id)
    {:ok, nested} = publish(nested.id, dave)

    for actor <- [nil, reader, alice, bob] do
      assert {:ok, %{items: items} = feed} = Research.read_feed(%{}, actor: actor)
      assert feed.slice.size == :day

      # Wheat and the ships have one person each; Carol's placement is the later.
      assert Enum.map(items, &{&1.item.url, &1.people_count, &1.chain_count}) == [
               {strike.url, 2, 3},
               {wheat.url, 1, 1},
               {ships.url, 1, 1}
             ]

      [placed_strike, _placed_wheat, placed_ships] = items

      assert placed_strike.chains |> Enum.map(& &1.id) |> Enum.sort() ==
               Enum.sort([first.id, second.id, bobs.id])

      assert Enum.map(placed_ships.chains, & &1.id) == [first.id]
      assert placed_ships.item.public_chain_count == 1
      refute inspect(feed) =~ private.id
      refute inspect(feed) =~ bobs_private.id
      refute inspect(feed) =~ nested.id
    end

    # Placed at the same moment, the item with the later id comes first.
    same = DateTime.utc_now()
    published_at(first, same)
    published_at(wheats, same)
    assert {:ok, %{items: [_strike | tied]}} = Research.read_feed(%{})
    assert Enum.map(tied, & &1.item.id) == Enum.sort([id_of(wheat), id_of(ships)], :desc)

    # The secret link is cited on private chains alone, so it is not in the Lake.
    assert {:ok, %{items: lake}} = Research.read_lake(%{})

    assert Enum.map(lake, & &1.url) |> Enum.sort() ==
             Enum.sort([strike.url, ships.url, wheat.url])

    # A week holds the day; the slice before holds none of it.
    assert {:ok, %{items: [_, _, _]}} = Research.read_feed(%{slice: :week})
    yesterday = DateTime.add(DateTime.utc_now(), -1, :day)
    assert {:ok, %{items: []}} = Research.read_feed(%{at: yesterday})

    assert {:ok, %{items: [_one], pagination: %{has_more: true} = more}} =
             Research.read_feed(%{limit: 1})

    assert {:ok, %{items: [next]}} = Research.read_feed(%{limit: 1, after: more.next_cursor})
    assert next.item.url == hd(tied).item.url
  end

  test "a chain published later counts its placements from when it was published" do
    {someone, _account} = person()
    late = source(%{url: "https://harbour.example.com/late"})
    chain = chain!(someone)
    evidence!(chain.id, someone, %{sources: [late]})

    # Cited yesterday on a chain that was private until now.
    yesterday = DateTime.add(DateTime.utc_now(), -1, :day)
    Repo.query!("UPDATE chainagent_app.research_citations SET inserted_at = $1", [yesterday])
    assert {:ok, %{items: []}} = Research.read_feed(%{})

    {:ok, _published} = publish(chain.id, someone)

    assert {:ok, %{items: [placed]}} = Research.read_feed(%{})
    assert {placed.item.url, placed.people_count, placed.chain_count} == {late.url, 1, 1}
    assert {:ok, %{items: []}} = Research.read_feed(%{at: yesterday})
  end

  test "an item's label shows when its source is read" do
    item = item!("labelled", stream!("Harbour"), :signal)

    assert {:ok, %{source: source}} = Research.read_source(%{source: item.id})

    assert {source.label, source.label_reason, source.label_basis, source.label_state} ==
             {:signal, :early_sign, :feed, :labelled}

    assert {source.label_model, source.label_version} == {"jev-test", 1}
    assert source.labelled_at
    assert source.summary == "What the feed says of labelled."
  end

  test "Lake and Feed search match title, publisher, excerpt and summary via trigram indexes" do
    harbour = stream!("Harbour")
    grain = stream!("Grain")

    strike = item!("strike", harbour, :fact)
    wheat = item!("wheat", grain, :signal)
    arrived(strike, 1)
    arrived(wheat, 2)

    Repo.query!(
      "UPDATE chainagent_app.research_sources SET excerpt = $2, publisher = $3 WHERE id = $1",
      [Ecto.UUID.dump!(wheat.id), "Export volumes cleared the canal overnight.", "Grain Desk"]
    )

    # Matches title, publisher, summary and excerpt case-insensitively.
    assert {:ok, %{items: by_title, counts: %{arrived: 1, fact: 1}}} =
             Research.read_lake(%{q: "STRIKE"})

    assert ids(by_title) == [strike.id]

    assert {:ok, %{items: by_publisher}} = Research.read_lake(%{q: "grain desk"})
    assert ids(by_publisher) == [wheat.id]

    assert {:ok, %{items: by_excerpt}} = Research.read_lake(%{q: "canal overnight"})
    assert ids(by_excerpt) == [wheat.id]

    assert {:ok, %{items: by_summary}} = Research.read_lake(%{q: "says of strike"})
    assert ids(by_summary) == [strike.id]

    assert {:ok, %{items: [], counts: %{arrived: 0}}} =
             Research.read_lake(%{q: "nonexistent-needle-xyz"})

    # Blank search returns the full slice.
    assert {:ok, %{items: all_items}} = Research.read_lake(%{q: "   "})
    assert ids(all_items) == [wheat.id, strike.id]

    # Feed search narrows placed items as well.
    {alice, _account} = person()

    public_chain!(alice, [
      %{url: strike.url, title: strike.title},
      %{url: wheat.url, title: wheat.title}
    ])

    assert {:ok, %{items: [placed_wheat]}} = Research.read_feed(%{q: "canal"})
    assert placed_wheat.item.id == wheat.id
    assert {:ok, %{items: []}} = Research.read_feed(%{q: "nonexistent-needle-xyz"})

    # Postgres query plan uses the trigram GIN indexes when scanning research_sources.
    {:ok, plan_text} =
      Repo.transaction(fn ->
        Repo.query!("SET LOCAL enable_seqscan = off")

        %{rows: rows} =
          Repo.query!(
            """
            EXPLAIN
            SELECT id FROM chainagent_app.research_sources
            WHERE title ILIKE $1 OR publisher ILIKE $1 OR excerpt ILIKE $1 OR summary ILIKE $1
            """,
            ["%canal%"]
          )

        Enum.map_join(rows, "\n", fn [line] -> line end)
      end)

    assert plan_text =~ "research_sources_title_trgm_index"
    assert plan_text =~ "research_sources_publisher_trgm_index"
    assert plan_text =~ "research_sources_excerpt_trgm_index"
    assert plan_text =~ "research_sources_summary_trgm_index"
  end

  defp stream!(name) do
    Ash.Seed.seed!(Chainagent.Research.Stream, %{
      name: name,
      url: "https://#{String.downcase(name)}.example.com/feed"
    })
  end

  defp item!(slug, stream, label) do
    item =
      Research.collect_source!(
        %{
          url: "https://#{stream.name |> String.downcase()}.example.com/#{slug}",
          title: "Item #{slug}",
          publisher: stream.name,
          summary: "What the feed says of #{slug}.",
          stream_id: stream.id
        },
        actor: %System{}
      )

    Repo.query!(
      """
      UPDATE chainagent_app.research_sources
      SET label = $2, label_reason = $3, label_version = 1, label_basis = 'feed',
          label_model = 'jev-test', labelled_at = now(), label_asked_at = now()
      WHERE id = $1
      """,
      [Ecto.UUID.dump!(item.id), Atom.to_string(label), Map.fetch!(@reasons, label)]
    )

    item
  end

  # Sets the item's arrival `seconds` from the start of the current hour.
  defp arrived(item, seconds) do
    hour = %{DateTime.utc_now() | minute: 0, second: 0, microsecond: {0, 6}}

    Repo.query!(
      "UPDATE chainagent_app.research_sources SET inserted_at = $2 WHERE id = $1",
      [Ecto.UUID.dump!(item.id), DateTime.add(hour, seconds)]
    )
  end

  defp public_chain!(owner, sources) do
    chain = chain!(owner, %{title: "Chain #{Elixir.System.unique_integer([:positive])}"})
    evidence!(chain.id, owner, %{sources: sources})
    {:ok, chain} = publish(chain.id, owner)
    chain
  end

  defp published_at(chain, at) do
    Repo.query!(
      "UPDATE chainagent_app.research_chains SET published_at = $2 WHERE id = $1",
      [Ecto.UUID.dump!(chain.id), at]
    )
  end

  defp id_of(%{url: url}), do: Research.get_source_by_url!(url, actor: %System{}).id

  defp ids(items), do: Enum.map(items, & &1.id)
end
