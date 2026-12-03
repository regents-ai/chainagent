defmodule Chainagent.Research.Lookup do
  @moduledoc """
  A chain owner's lookup (`Chainagent.Research.Chain` `:look_up`): the possible
  items for one of their chains that some words find, as

      %{events: [event], streams: [stream]}

  - an **event** (`Chainagent.Research.Lookup.Events`) is something that
    happened, `%{title, on, url, page_title, publisher}`: a title of a few
    words, its day (`Date`, never after today), the secure link of the page
    reporting it, that page's own title, and its publisher (nil when none
    could be read); one for each page, at most `results` of them
    (`config :chainagent, :lookup`);
  - a **stream** is an open Polymarket market the event search's topic words
    find, `%{name, slug, outcome, url, listed?}`: its question, its slug, its
    first outcome (normally "Yes"), its page (`Chainagent.Research.Polymarket.url/1`),
    and whether the site lists that market and outcome; at most five.

  Each lookup spends one of the person's `chain_lookup` allowance and one of the
  site's `chain_lookup_site`, everyone's lookups a day together
  (`Chainagent.Limits`), refused past either in plain words. The events come from
  one model call and the streams from one market search, both outside any
  transaction and never retried. A lookup whose model call fails is refused in
  one plain sentence; a market search that fails leaves the streams empty.

  Each lookup within the allowance emits `[:chainagent, :research, :lookup]`
  with its `duration` (native units), the counts of `events` and `streams`, and
  `cost_usd` as OpenRouter billed it; its metadata names the `model`, the
  `outcome` (`:ok`, or why the model call failed) and `markets`, how the market
  search went (`:ok`, `:skipped` with no topic words, or why it failed).
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  alias Ash.Error.Changes.InvalidArgument
  alias Chainagent.Limits
  alias Chainagent.Research.Lookup.Events
  alias Chainagent.Research.{Market, OutsideRead, Polymarket}

  @streams 5
  @limited "That’s today’s limit. Try again tomorrow."
  @unreachable "The lookup couldn’t be reached. Try again in a minute."

  @impl true
  def run(input, _opts, context) do
    with :ok <- spend(context.actor) do
      started = System.monotonic_time()
      found = Events.find(input.arguments.words)
      {markets, streams} = streams(found, context)
      emit(found, markets, streams, System.monotonic_time() - started)

      case found do
        {:ok, %{events: events}} ->
          {:ok, %{events: events, streams: streams}}

        {:error, _failure} ->
          {:error, InvalidArgument.exception(field: :words, message: @unreachable)}
      end
    end
  end

  # The person's own day first, so someone past theirs spends none of the site's.
  defp spend(actor) do
    with :ok <- Limits.spend_until(:chain_lookup, Limits.writer(actor)),
         :ok <- Limits.spend_until(:chain_lookup_site, :everyone) do
      :ok
    else
      {:limited, seconds} ->
        {:error,
         InvalidArgument.exception(
           field: :words,
           message: @limited,
           vars: [retry_after: seconds]
         )}
    end
  end

  defp streams({:ok, %{topic: topic}}, context) when is_binary(topic) do
    case Polymarket.search(topic) do
      {:ok, found} ->
        streams =
          found
          |> Enum.flat_map(&stream/1)
          |> Enum.uniq_by(& &1.slug)
          |> Enum.take(@streams)

        {:ok, listed(streams, context)}

      {_failed, reason} ->
        {reason, []}
    end
  end

  defp streams(_no_topic, _context), do: {:skipped, []}

  defp stream(%{slug: slug, name: name, outcomes: [outcome | _]}) do
    case OutsideRead.line(name, 300) do
      nil ->
        []

      name ->
        [%{name: name, slug: slug, outcome: outcome, url: Polymarket.url(slug), listed?: false}]
    end
  end

  defp listed([], _context), do: []

  defp listed(streams, context) do
    slugs = Enum.map(streams, & &1.slug)

    listed =
      Market
      |> Ash.Query.for_read(:listed, %{}, scope: context)
      |> Ash.Query.filter(venue == :polymarket and slug in ^slugs)
      |> Ash.read!()
      |> MapSet.new(&{&1.slug, &1.outcome})

    Enum.map(streams, &%{&1 | listed?: MapSet.member?(listed, {&1.slug, &1.outcome})})
  end

  defp emit(found, markets, streams, duration) do
    {outcome, events, cost_usd} =
      case found do
        {:ok, %{events: events, cost_usd: cost_usd}} -> {:ok, length(events), cost_usd}
        {:error, %{reason: reason, cost_usd: cost_usd}} -> {reason, 0, cost_usd}
      end

    :telemetry.execute(
      [:chainagent, :research, :lookup],
      %{
        duration: duration,
        events: events,
        streams: length(streams),
        cost_usd: Decimal.to_float(cost_usd)
      },
      %{
        model: Application.fetch_env!(:chainagent, :lookup)[:model],
        outcome: outcome,
        markets: markets
      }
    )
  end
end
