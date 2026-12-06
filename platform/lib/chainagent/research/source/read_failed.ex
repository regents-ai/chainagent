defmodule Chainagent.Research.Source.ReadFailed do
  @moduledoc """
  Records a source unavailable when the job's last try at its page failed
  (`Chainagent.Research.Source` `:read_failed`, the read's `on_error`): for the
  reason that try gave (`Chainagent.Research.Source.ReadAgain`), else
  `unreadable`, such as when the try itself broke.
  """

  use Ash.Resource.Change

  alias Chainagent.Research.Citation.VerifyForSource
  alias Chainagent.Research.Source.ReadAgain

  @impl true
  def change(changeset, _opts, _context) do
    reason =
      changeset
      |> Ash.Changeset.get_argument(:error)
      |> Ash.Error.to_error_class()
      |> Map.get(:errors, [])
      |> Enum.find_value(:unreadable, fn
        %ReadAgain{reason: reason} -> reason
        _other -> nil
      end)

    changeset
    |> Ash.Changeset.force_change_attributes(%{
      unavailable_reason: reason,
      read_at: DateTime.utc_now()
    })
    |> Ash.Changeset.after_action(fn _changeset, updated ->
      VerifyForSource.verify(updated.id, nil)
      {:ok, updated}
    end)
  end
end
