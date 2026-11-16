defmodule Chainagent.Research.Source.ReadAgain do
  @moduledoc """
  A try at a source's page failed in a way another try may change
  (`Chainagent.Research.SourcePage` `{:again, reason}`), so the job tries again;
  after its last try the source is recorded unavailable for this `reason`
  (`Chainagent.Research.Source.ReadFailed`).
  """
  use Splode.Error, fields: [:reason], class: :unknown

  def message(%{reason: reason}), do: "The page could not be read: #{reason}"
end
