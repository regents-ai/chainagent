defmodule Chainagent.Research.Node.FoundSeries do
  @moduledoc """
  A Series of a market a lookup found (`Chainagent.Research.Node`
  `:add_found_series`), in three steps as the actor, each under its own rules:

  1. the market: the one the site lists with that `slug` and `outcome`, or, when
     it lists none, the market listed now (`Chainagent.Research.Market` `:bring`,
     looked up at Polymarket and counted against `market_bring`);
  2. its prices: read now (`:collect`) when the market was never read, rather
     than waiting for the sweep;
  3. the Series: added at `expected_revision` through the chain's own add
     (`:add`), titled by the market's question, with the `rise` given, starting
     on the first day the market has a price, so it reads the whole move the
     site holds.

  Nothing runs inside a transaction but the add itself, so the calls to
  Polymarket hold no database connection. A market listed in step 1 stays
  listed when a later step is refused; nothing else is written then. A market
  with no price yet is refused in plain words.
  """

  use Ash.Resource.Actions.Implementation

  require Ash.Query

  alias Ash.Error.Changes.InvalidArgument
  alias Chainagent.Research
  alias Chainagent.Research.Market

  @no_prices "Polymarket has no prices for this market yet. Try again in a minute."

  @impl true
  def run(input, _opts, context) do
    %{chain_id: chain_id, slug: slug, outcome: outcome} = input.arguments

    with {:ok, market} <- market(chain_id, slug, outcome, context),
         {:ok, market} <- prices(market, context),
         {:ok, day} <- start(market, context) do
      Research.add_node(
        chain_id,
        %{
          kind: :series,
          market_id: market.id,
          title: market.name,
          rise: input.arguments.rise,
          event_on: day,
          expected_revision: input.arguments.expected_revision
        },
        scope: context
      )
    end
  end

  defp market(chain_id, slug, outcome, context) do
    Market
    |> Ash.Query.for_read(:listed, %{}, scope: context)
    |> Ash.Query.filter(venue == :polymarket and slug == ^slug and outcome == ^outcome)
    |> Ash.read_one()
    |> case do
      {:ok, nil} ->
        Research.bring_market(%{chain_id: chain_id, link: slug, outcome: outcome},
          scope: context
        )

      found ->
        found
    end
  end

  defp prices(%Market{checked_at: nil} = market, context),
    do: Research.collect_market(market, scope: context)

  defp prices(market, _context), do: {:ok, market}

  defp start(market, context) do
    case Ash.load(market, [:first_hour], scope: context) do
      {:ok, %Market{first_hour: %DateTime{} = hour}} ->
        {:ok, DateTime.to_date(hour)}

      {:ok, _no_price} ->
        {:error, InvalidArgument.exception(field: :slug, message: @no_prices)}

      {:error, error} ->
        {:error, error}
    end
  end
end
