defmodule Chainagent.Research.Source.TakeQuestion do
  @moduledoc """
  Takes the day's question to Jev for a Lake item (`Chainagent.Research.Source`
  `:take_question`), in the action's own short transaction: the whole site's lock
  first (`Chainagent.Research.LakeLabels.lock/0`), then the day's count, then the
  item marked asked (`label_asked_at`), so two jobs never both take the last one.

  An item already asked today keeps its question, so a retry after Jev failed to
  answer counts once. Past the day's number (`LakeLabels.daily_questions/0`,
  UTC), nothing is written and the job waits until the next day starts
  (`AshOban.Errors.SnoozeJob`).
  """

  use Ash.Resource.Change

  alias AshOban.Errors.SnoozeJob
  alias Chainagent.Research.LakeLabels

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      :ok = LakeLabels.lock()
      now = DateTime.utc_now()
      today = DateTime.new!(DateTime.to_date(now), ~T[00:00:00])
      asked_at = changeset.data.label_asked_at

      cond do
        asked_at && DateTime.compare(asked_at, today) != :lt ->
          changeset

        LakeLabels.asked_since(today) >= LakeLabels.daily_questions() ->
          seconds = DateTime.diff(DateTime.add(today, 1, :day), now) + 1
          Ash.Changeset.add_error(changeset, SnoozeJob.exception(snooze_for: seconds))

        true ->
          Ash.Changeset.force_change_attribute(changeset, :label_asked_at, now)
      end
    end)
  end
end
