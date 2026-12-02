defmodule Chainagent.Research.Node.SeriesStart do
  @moduledoc """
  A Series starts no later than today (UTC), on a day its market already had a
  price: its reading is the move from the price at the end of that day
  (`Chainagent.Research.Series`).
  """

  use Ash.Resource.Validation

  alias Chainagent.Research.{MarketPrice, Series}

  @impl true
  def validate(changeset, _opts, _context) do
    on = Ash.Changeset.get_attribute(changeset, :event_on)

    if Date.after?(on, Date.utc_today()),
      do: {:error, field: :event_on, message: "Start is after today."},
      else: priced(Ash.Changeset.get_attribute(changeset, :market_id), on)
  end

  defp priced(market_id, on) do
    case Series.start_price(market_id, on) do
      {:ok, %MarketPrice{}} -> :ok
      {:ok, nil} -> {:error, field: :event_on, message: "The market has no price on that day."}
      {:error, error} -> {:error, error}
    end
  end
end
