defmodule Chainagent.Research.Changes do
  @moduledoc "What the steps of a change to a chain tell each other."

  @doc "Whether the change was answered by a row already there (`ReturnExisting`)."
  def existing?(changeset), do: Map.get(changeset.context, :research_existing, false)
end
