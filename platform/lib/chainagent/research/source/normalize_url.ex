defmodule Chainagent.Research.Source.NormalizeUrl do
  @moduledoc """
  A source's link in its one spelling (`Chainagent.Research.SourceUrl`), so any
  spelling of a link already here finds that row.
  """

  use Ash.Resource.Change

  alias Chainagent.Research.SourceUrl

  @impl true
  def change(changeset, _opts, _context) do
    url = Ash.Changeset.get_attribute(changeset, :url)

    case is_binary(url) && SourceUrl.normalize(url) do
      {:ok, url} ->
        Ash.Changeset.force_change_attribute(changeset, :url, url)

      :error ->
        Ash.Changeset.add_error(changeset, field: :url, message: "Use a full http or https link.")

      false ->
        changeset
    end
  end
end
