defmodule Chainagent.Research.Source.AskableToday do
  @moduledoc """
  The items Jev may be asked about now (`Chainagent.Research.Source`
  `:awaiting_label`): those not asked yet today (UTC), so an item Jev gave no
  label is asked again on a later day and never twice in one; and none while the
  server has no Jev key (`Chainagent.Research.LakeLabels.asking?/0`), so the
  label's scheduler queues nothing until one is set, and then finds every item
  still waiting.
  """

  use Ash.Resource.Preparation

  require Ash.Query

  alias Chainagent.Research.LakeLabels

  @impl true
  def prepare(query, _opts, _context) do
    if LakeLabels.asking?() do
      today = DateTime.new!(Date.utc_today(), ~T[00:00:00])
      Ash.Query.filter(query, is_nil(label_asked_at) or label_asked_at < ^today)
    else
      Ash.Query.do_filter(query, false)
    end
  end
end
