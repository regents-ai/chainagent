defmodule Chainagent.Research.Market.Add do
  @moduledoc """
  A market added from a polymarket.com link or its slug (`link`) and one of its
  outcomes by name (`outcome`), looked up at Polymarket before the transaction
  (`Chainagent.Research.Polymarket`): its question, its own address, the
  outcome's token and when it ends are kept. A link Polymarket has no market
  for, a market already closed, or an outcome it does not list is refused in
  plain words, and nothing is saved.
  """

  use Ash.Resource.Change

  alias Chainagent.Research.{Hyperliquid, OutsideRead, Polymarket}

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_transaction(changeset, fn changeset ->
      link = Ash.Changeset.get_argument(changeset, :link)
      outcome = Ash.Changeset.get_argument(changeset, :outcome)

      case Hyperliquid.parse_ref(link) do
        {:ok, symbol} ->
          add_hyperliquid(changeset, symbol)

        :error ->
          add_polymarket(changeset, link, outcome)
      end
    end)
  end

  defp add_hyperliquid(changeset, symbol) do
    case Hyperliquid.quote(symbol) do
      {:ok, quote} ->
        Ash.Changeset.force_change_attributes(changeset, %{
          venue: :hyperliquid,
          unit: :usd,
          slug: String.downcase(quote.symbol),
          name: "#{quote.symbol}-USD Perpetual",
          url: quote.url,
          outcome: "Mark USD",
          token: quote.symbol,
          ends_at: nil
        })

      {:unavailable, :not_found} ->
        Ash.Changeset.add_error(changeset,
          field: :link,
          message: "Hyperliquid has no active perp market for #{symbol}."
        )

      {_failed, _reason} ->
        Ash.Changeset.add_error(changeset,
          field: :link,
          message: "Hyperliquid couldn’t be reached. Try again in a minute."
        )
    end
  end

  defp add_polymarket(changeset, link, outcome) do
    with {:ok, slug} <- slug(link),
         {:ok, market} <- look_up(slug),
         {:ok, chosen} <- outcome(market, outcome),
         {:ok, name} <- name(market) do
      Ash.Changeset.force_change_attributes(changeset, %{
        venue: :polymarket,
        unit: :percent,
        slug: market.slug,
        name: name,
        url: Polymarket.url(market.slug),
        outcome: chosen.name,
        token: chosen.token,
        ends_at: market.ends_at
      })
    else
      {:refused, field, message} ->
        Ash.Changeset.add_error(changeset, field: field, message: message)
    end
  end

  defp slug(link) do
    case Polymarket.slug(link) do
      {:ok, slug} -> {:ok, slug}
      :error -> {:refused, :link, "Paste a polymarket.com market link or its slug."}
    end
  end

  defp look_up(slug) do
    case Polymarket.market(slug) do
      {:ok, %{closed: true}} ->
        {:refused, :link, "That market has closed."}

      {:ok, market} ->
        {:ok, market}

      {:unavailable, :not_found} ->
        {:refused, :link,
         "Polymarket has no market at that link. Open the market itself and paste its link."}

      {_failed, _reason} ->
        {:refused, :link, "Polymarket couldn’t be reached. Try again in a minute."}
    end
  end

  defp outcome(market, wanted) do
    wanted = wanted |> String.trim() |> String.downcase()

    case Enum.find(market.outcomes, &(String.downcase(&1.name) == wanted)) do
      nil ->
        names = market.outcomes |> Enum.map(& &1.name) |> words()
        {:refused, :outcome, "This market’s outcomes are #{names}."}

      chosen ->
        {:ok, chosen}
    end
  end

  defp name(market) do
    case OutsideRead.line(market.name, 300) do
      nil -> {:refused, :link, "Polymarket gave this market no question."}
      name -> {:ok, name}
    end
  end

  defp words([one]), do: one
  defp words(names), do: Enum.join(Enum.drop(names, -1), ", ") <> " and " <> List.last(names)
end
