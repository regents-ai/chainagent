defmodule Chainagent.Research.Chain.CurrentRevision do
  @moduledoc """
  Refuses a change sent against a revision the chain is no longer at, with
  `Chainagent.Research.Conflict`.

  It runs only inside the chain's `UPDATE`, never against the copy of the chain
  the caller holds: it has no `validate/3`, so Ash compiles it into the SQL even
  in an action that is not atomic otherwise. Of two changes sent against the same
  revision, the second waits on the first's row lock, then finds the revision
  moved on and fails; nothing it wrote stays.
  """

  use Ash.Resource.Validation

  import Ash.Expr

  @impl true
  def atomic(_changeset, _opts, _context) do
    {:atomic, [:revision], expr(revision != ^arg(:expected_revision)),
     expr(
       error(Chainagent.Research.Conflict, %{
         chain_id: id,
         expected_revision: ^arg(:expected_revision),
         revision: revision
       })
     )}
  end
end
