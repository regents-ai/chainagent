defmodule Chainagent.Research.Source.Bring do
  @moduledoc """
  A person, or an agent they paired, brings a link to the public Lake
  (`Chainagent.Research.Source` `:bring`), which publishes it: the source already
  here under the link in any spelling, or a new one read once
  (`:find_or_create`), then marked brought (`:mark_brought`) in the same
  transaction, unless it already was.

  A new link takes the title given, or the link itself until the site reads the
  page. The source answers with `brought: true` in its metadata when this call
  brought it, `false` when it was already in the Lake by being brought.
  """

  use Ash.Resource.Actions.Implementation

  alias Chainagent.Research.Source
  alias Chainagent.Research.StreamLead

  @impl true
  def run(input, _opts, %{actor: actor}) do
    %{url: url} = args = input.arguments
    title = args[:title] || String.slice(url, 0, 300)

    result =
      Ash.transact(Source, fn ->
        with {:ok, source} <-
               Ash.create(Source, %{url: url, title: title},
                 action: :find_or_create,
                 actor: actor
               ),
             {:ok, source} <- mark(source, actor),
             do: Ash.load!(source, :label_state, actor: actor)
      end)

    with {:ok, source} <- result do
      if Ash.Resource.get_metadata(source, :brought) == true do
        StreamLead.Note.note_source(source)
      end

      {:ok, source}
    end
  end

  defp mark(%Source{brought_at: %DateTime{}} = source, _actor),
    do: {:ok, Ash.Resource.put_metadata(source, :brought, false)}

  defp mark(source, actor) do
    with {:ok, source} <- Ash.update(source, %{}, action: :mark_brought, actor: actor) do
      brought? = Ash.Resource.get_metadata(source, :already_brought) != true
      {:ok, Ash.Resource.put_metadata(source, :brought, brought?)}
    end
  end
end
