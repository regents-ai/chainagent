defmodule Chainagent.Research.Market.Move do
  @moduledoc """
  A large move of a market's price, noted as one Lake item, at most one a
  market a UTC day.

  After each read that worked, the newest price kept is set against the price
  as it stood 24 hours before it (the last hour kept at or before then). When
  the two differ by at least the venue's `large_move_points` percentage points
  (`Chainagent.Research.Market.large_move_points/1`), and the market has no
  item for the day yet, one is added to the Lake as the system
  (`Chainagent.Research.Source` `:market_move`):

  - its link is the market's own page on this site for that day (`url/2`), so
    each day's move has a link of its own that opens the market, the move's
    prices and its venue, and the database's one row a link holds the day to
    one item;
  - the venue publishes it, its title says the outcome's move ("Will X happen?
    Yes moved from 41% to 55% in a day") and its excerpt both prices and their
    times;
  - it was published when the move was observed, the time of the read, and is
    retrieved then: its words are the prices the site read, so no page is ever
    fetched for it, and Jev labels it from its title, publisher and excerpt
    like any other item.
  """

  alias Chainagent.Actors.System
  alias Chainagent.Research
  alias Chainagent.Research.{Market, MarketPrice}

  @title_length 300

  @doc "Notes the market's large move observed `now`, if it made one."
  @spec note(Market.t(), DateTime.t()) :: :ok
  def note(%Market{} = market, now) do
    url = url(market, DateTime.to_date(now))

    with {:ok, %MarketPrice{} = latest} <- as_of(market, now),
         {:ok, %MarketPrice{} = before} <- as_of(market, DateTime.add(latest.hour, -24, :hour)),
         true <- large?(market, before, latest),
         {:ok, nil} <- Research.get_source_by_url(url, actor: %System{}) do
      Research.note_market_move!(item(market, url, before, latest, now), actor: %System{})
      :ok
    else
      _no_move -> :ok
    end
  end

  @doc "The address of the market's page on this site for `day`: each day's move's own link."
  @spec url(Market.t(), Date.t()) :: String.t()
  def url(%Market{id: id}, %Date{} = day),
    do: "#{Chainagent.SiteUrl.base()}/markets/#{id}/#{Date.to_iso8601(day)}"

  defp as_of(market, at),
    do: Research.market_price_as_of(market.id, DateTime.truncate(at, :second), actor: %System{})

  defp large?(%Market{venue: :hyperliquid} = market, before, latest) do
    if Decimal.positive?(before.price) do
      pct =
        latest.price
        |> Decimal.sub(before.price)
        |> Decimal.abs()
        |> Decimal.div(before.price)
        |> Decimal.mult(100)

      Decimal.compare(pct, Market.large_move_points(market.venue)) != :lt
    else
      false
    end
  end

  defp large?(market, before, latest) do
    moved = latest.price |> Decimal.sub(before.price) |> Decimal.abs()
    Decimal.compare(moved, Market.large_move_points(market.venue)) != :lt
  end

  defp item(market, url, before, latest, now) do
    unit = market.unit || :percent

    move =
      "#{market.outcome} moved from #{MarketPrice.figure(before.price, unit)} " <>
        "to #{MarketPrice.figure(latest.price, unit)} in a day"

    %{
      url: url,
      title: title(market.name, move),
      publisher: Market.venue_name(market.venue),
      excerpt:
        "#{market.outcome} was #{MarketPrice.figure(before.price, unit)} at #{time(before.hour)} " <>
          "and #{MarketPrice.figure(latest.price, unit)} at #{time(latest.hour)}, " <>
          "on #{Market.venue_name(market.venue)}.",
      published_at: now,
      published_on: DateTime.to_date(now),
      read_at: now,
      market_id: market.id
    }
  end

  # The market's question, cut to leave the move room, then the move.
  defp title(name, move) do
    joint = if String.ends_with?(name, "?"), do: " ", else: ": "
    room = @title_length - String.length(joint <> move)
    Research.OutsideRead.line(name, room) <> joint <> move
  end

  defp time(at), do: Calendar.strftime(at, "%H:%M UTC on %-d %b %Y")
end
