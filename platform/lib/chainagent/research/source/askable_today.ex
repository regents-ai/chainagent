defmodule Chainagent.Research.Source.AskableToday do
  @moduledoc """
  The items Jev may be asked about now (`Chainagent.Research.Source`
  `:awaiting_label`, of those it may be asked about at all, `askable`): those
  not asked yet today (`LakeLabels.today/0`), so an item Jev gave no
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
      Ash.Query.filter(query, is_nil(label_asked_at) or label_asked_at < ^LakeLabels.today())
    else
      Ash.Query.do_filter(query, false)
    end
  end
end
