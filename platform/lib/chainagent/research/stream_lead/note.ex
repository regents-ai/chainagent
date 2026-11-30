defmodule Chainagent.Research.StreamLead.Note do
  @moduledoc """
  Records or increments a `Chainagent.Research.StreamLead` when a public Lake
  source from an unwatched, non-aggregator site receives positive signal (is
  brought, labelled `:signal`, or has a keep approved).

  Never records leads for private sources (outside the Lake) or sites already
  watched by a `Stream`.
  """

  alias Chainagent.Actors.System
  alias Chainagent.Research
  alias Chainagent.Research.Source
  alias Chainagent.Research.Stream.Discover

  @doc """
  Best-effort lead recording for a public Lake `Source`. Returns `:ok` or `:skipped`.
  """
  @spec note_source(Source.t() | nil) :: :ok | :skipped
  def note_source(%Source{stream_id: nil, market_id: nil, url: "https://" <> _ = url} = source) do
    with true <- public_in_lake?(source),
         false <- Discover.aggregator?(url),
         {:ok, site} <- Discover.site_key(url),
         false <- already_watched?(url),
         {:ok, lead} <- upsert_lead(site, source) do
      maybe_bump(lead, source)
      :ok
    else
      _ -> :skipped
    end
  end

  def note_source(_other), do: :skipped

  defp public_in_lake?(%Source{brought_at: %DateTime{}}), do: true
  defp public_in_lake?(%Source{in_lake: true}), do: true

  defp public_in_lake?(%Source{} = source) do
    case Ash.load(source, [:in_lake], actor: %System{}) do
      {:ok, %{in_lake: true}} -> true
      _ -> false
    end
  end

  defp already_watched?(url) do
    case Research.list_streams(actor: %System{}) do
      {:ok, streams} -> not is_nil(Discover.watching(streams, url))
      _ -> false
    end
  end

  defp upsert_lead(site, source) do
    Research.note_stream_lead(
      %{
        site: site,
        sample_url: source.url,
        sample_title: source.title,
        source_id: source.id
      },
      actor: %System{}
    )
  end

  defp maybe_bump(%{__metadata__: %{upsert_skipped: true}, status: :open} = lead, source) do
    Research.bump_stream_lead(
      lead,
      %{sample_url: source.url, sample_title: source.title, source_id: source.id},
      actor: %System{}
    )
  end

  defp maybe_bump(_lead, _source), do: :ok
end
