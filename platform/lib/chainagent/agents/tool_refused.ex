defmodule Chainagent.Agents.ToolRefused do
  @moduledoc "A refusal with the same public code, message and hint as the HTTP operation."
  use Splode.Error, fields: [:error], class: :invalid

  def message(%{error: %{message: message}}), do: message
end
