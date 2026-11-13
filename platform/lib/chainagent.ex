defmodule Chainagent do
  @moduledoc "The domains and business logic behind Chainagent."

  @site Application.compile_env!(:chainagent, :site)

  @doc """
  The name this site goes by in the shared Regent libraries: the app a Points
  event or a payment comes from.
  """
  def site, do: @site
end
