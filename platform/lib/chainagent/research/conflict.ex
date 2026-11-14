defmodule Chainagent.Research.Conflict do
  @moduledoc """
  A change to a chain sent with an `expected_revision` the chain is no longer at:
  someone else's change landed first. Nothing was written. The caller reads the
  chain again and decides whether to send its change on top of `revision`.

  It is its own error, apart from refused input (`Chainagent.Research.Refused`,
  `Ash.Error.Changes.InvalidAttribute`), so every surface can answer it as a
  conflict. Ash files every error under one of four classes; this one sits under
  `Ash.Error.Invalid`. `field` is `:revision`, the attribute the check runs
  against; Ash sets it when the check is compiled into the update.
  """
  use Splode.Error,
    fields: [:chain_id, :expected_revision, :revision, :field],
    class: :invalid

  def message(%{expected_revision: expected, revision: revision}),
    do: "The chain is at revision #{revision}, not #{expected}"
end
