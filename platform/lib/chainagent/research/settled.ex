defmodule Chainagent.Research.Settled do
  @moduledoc """
  An answer to a suggestion or dispute that is no longer open: someone answered
  or withdrew it first. Nothing was written. `state` is the one it is in now, as
  the database names it (`"accepted"`).

  Raised from inside the row's own `UPDATE` (`Chainagent.Research.StillOpen`), so
  of two answers at once the second waits on the first's row lock, then finds it
  settled.
  """
  use Splode.Error, fields: [:id, :state, :field], class: :invalid

  def message(%{state: state}), do: "Already #{state}"
end
