defmodule Chainagent.Research.StillOpen do
  @moduledoc """
  Refuses an answer to a suggestion or dispute that is no longer open, with
  `Chainagent.Research.Settled`.

  Like `Chainagent.Research.Chain.CurrentRevision`, it runs only inside the row's
  own `UPDATE`, never against the copy the caller holds: it has no `validate/3`,
  so Ash compiles it into the SQL. Of two answers sent at once, the second waits
  on the first's row lock, then finds the row settled and fails; nothing it
  wrote stays.
  """

  use Ash.Resource.Validation

  import Ash.Expr

  @impl true
  def atomic(_changeset, _opts, _context) do
    {:atomic, [:state], expr(state != :open),
     expr(error(Chainagent.Research.Settled, %{id: id, state: state}))}
  end
end
