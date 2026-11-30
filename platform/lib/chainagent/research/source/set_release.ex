defmodule Chainagent.Research.Source.SetRelease do
  @moduledoc """
  Populates `release_key` and `release_version` on a `Chainagent.Research.Source`
  when its normalized link is a GitHub semver release tag URL
  (`Chainagent.Research.Release`).
  """

  use Ash.Resource.Change

  alias Chainagent.Research.Release

  @impl true
  def change(changeset, _opts, _context) do
    case Ash.Changeset.get_attribute(changeset, :url) |> Release.parse() do
      {:ok, %{key: key, version: version}} ->
        Ash.Changeset.force_change_attributes(changeset, %{
          release_key: key,
          release_version: version
        })

      :none ->
        changeset
    end
  end
end
