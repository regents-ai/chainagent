defmodule Chainagent.Research.LakeFeedTest do
  # Invariant: anyone reads the Lake and the Feed by slice of time, a page at a
  # time, as every agent surface answers them (`Research.read_lake/read_feed`):
  # - the Lake lists the items that arrived in an hour or a day, newest first,
  #   with how many arrived and how many of each label, by label and by Stream;
  # - the Feed lists the items public chains placed in an hour, a day or a week,
  #   the most placed first, with the chains that placed them;
  # - a private chain is never counted or shown, in the Feed or in an item's
  #   count of chains, whoever reads;
  # - an item's label shows wherever the item is read.
  use ExUnit.Case, async: false

  import Chainagent.ResearchFixtures

  alias Chainagent.{Repo, Research}
  alias Chainagent.Actors.System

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

    assert {:ok, %{items: from_harbour, counts: counts}} = Research.read_lake(%{stream: harbour.id})
    assert ids(from_harbour) == [ships.id, strike.id]
    assert counts == %{arrived: 2, hype: 0, fact: 1, signal: 1}

    earlier = DateTime.add(page.slice.starts_at, -1, :second)
    assert {:ok, %{items: before, counts: %{arrived: 1, hype: 1}}} = Research.read_lake(%{at: earlier})
    assert ids(before) == [old.id]

    # A day holds the hour before too, unless that hour was yesterday.
    assert {:ok, %{counts: %{arrived: arrived}}} = Research.read_lake(%{slice: :day})
    assert arrived == if(DateTime.to_date(earlier) == Date.utc_today(), do: 4, else: 3)

    assert {:error, _bad_cursor} = Research.read_lake(%{after: "not-a-cursor"})
  end

  test "the Feed ranks what public chains placed, and a private chain is never counted or shown" do
    {owner, _account} = person()
    {reader, _account} = person()

    strike = source(%{url: "https://harbour.example.com/strike"})
    ships = source(%{url: "https://harbour.example.com/ships"})
    secret = source(%{url: "https://harbour.example.com/secret"})

    first = public_chain!(owner, [strike, ships])
    second = public_chain!(owner, [strike])
    private = chain!(owner, %{title: "Hidden"})
    evidence!(private.id, owner, %{sources: [ships, secret]})
    evidence!(private.id, owner, %{title: "Again", sources: [secret]})

    for actor <- [nil, reader, owner] do
      assert {:ok, %{items: items} = feed} = Research.read_feed(%{}, actor: actor)
      assert feed.slice.size == :day

      assert Enum.map(items, &{&1.item.url, &1.placements}) == [
               {"https://harbour.example.com/strike", 2},
               {"https://harbour.example.com/ships", 1}
             ]

      [placed_strike, placed_ships] = items
      assert placed_strike.chains |> Enum.map(& &1.id) |> Enum.sort() == Enum.sort([first.id, second.id])
      assert Enum.map(placed_ships.chains, & &1.id) == [first.id]
      assert placed_ships.item.public_chain_count == 1
      refute inspect(feed) =~ private.id
    end

    # The secret link is in the Lake, but no public chain counts it.
    assert {:ok, %{items: lake}} = Research.read_lake(%{})
    secret_item = Enum.find(lake, &(&1.url == "https://harbour.example.com/secret"))
    assert secret_item.public_chain_count == 0

    # A week holds the day; the slice before holds none of it.
    assert {:ok, %{items: [_, _]}} = Research.read_feed(%{slice: :week})
    yesterday = DateTime.add(DateTime.utc_now(), -1, :day)
    assert {:ok, %{items: []}} = Research.read_feed(%{at: yesterday})

    assert {:ok, %{items: [_one], pagination: %{has_more: true} = more}} = Research.read_feed(%{limit: 1})
    assert {:ok, %{items: [second_item]}} = Research.read_feed(%{limit: 1, after: more.next_cursor})
    assert second_item.item.url == "https://harbour.example.com/ships"
  end

  test "an item's label shows when its source is read" do
    item = item!("labelled", stream!("Harbour"), :signal)

    assert {:ok, %{source: source}} = Research.read_source(%{source: item.id})
    assert {source.label, source.label_model} == {:signal, "jev-test"}
    assert source.labelled_at
    assert source.summary == "What the feed says of labelled."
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
      SET label = $2, label_model = 'jev-test', labelled_at = now(), label_asked_at = now()
      WHERE id = $1
      """,
      [Ecto.UUID.dump!(item.id), Atom.to_string(label)]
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

  defp ids(items), do: Enum.map(items, & &1.id)
end
