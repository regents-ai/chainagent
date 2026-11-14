defmodule Chainagent.Research.Stream.FeedUrl do
  @moduledoc """
  A Stream's address in the one spelling every link here takes
  (`Chainagent.Research.SourceUrl`), and only a secure one: the site reads only
  https feeds.
  """

  use Ash.Resource.Change

  alias Chainagent.Research.SourceUrl

  @not_secure "Use a full https link."

  @impl true
  def change(changeset, _opts, _context) do
    case Ash.Changeset.get_attribute(changeset, :url) do
      url when is_binary(url) ->
        case SourceUrl.normalize(url) do
          {:ok, "https://" <> _ = url} ->
            Ash.Changeset.force_change_attribute(changeset, :url, url)

          _not_secure ->
            Ash.Changeset.add_error(changeset, field: :url, message: @not_secure)
        end

      nil ->
        changeset
    end
  end
end
