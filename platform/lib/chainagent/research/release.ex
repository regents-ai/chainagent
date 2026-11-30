defmodule Chainagent.Research.Release do
  @moduledoc """
  Identifies canonical GitHub package release URLs (`github.com/:owner/:repo/releases/tag/:tag`)
  with semver tags, so rapid patch-release bursts (`v1.2.1`, `v1.2.2`, `v1.2.3`)
  can be grouped under one `release_key` and collapsed to the latest release head.

  Ordinary articles that merely mention version numbers are never matched.
  """

  @tag_pattern ~r/\A\/([^\/]+)\/([^\/]+)\/releases\/tag\/(.+?)\/?\z/
  @semver_pattern ~r/\A(.*?)(?:v)?(\d+\.\d+\.\d+(?:-[\da-zA-Z.-]+)?(?:\+[\da-zA-Z.-]+)?)\z/

  @type parsed :: %{key: String.t(), version: String.t()}

  @doc """
  Parses a GitHub semver release tag URL into `%{key, version}`, or `:none` for
  any non-release URL, non-semver tag, or malformed percent encoding.

      iex> Chainagent.Research.Release.parse("https://github.com/ash-project/ash/releases/tag/v3.37.7")
      {:ok, %{key: "github:ash-project/ash:", version: "3.37.7"}}

      iex> Chainagent.Research.Release.parse("https://github.com/org/mono/releases/tag/pkg-v1.2.3-rc.1")
      {:ok, %{key: "github:org/mono:pkg", version: "1.2.3-rc.1"}}

      iex> Chainagent.Research.Release.parse("https://github.com/org/repo/releases/tag/nightly")
      :none
  """
  @spec parse(String.t() | nil) :: {:ok, parsed()} | :none
  def parse(url) when is_binary(url) do
    with {:ok, %URI{scheme: scheme, host: host, path: path}}
         when scheme in ["http", "https"] and is_binary(host) and is_binary(path) <-
           URI.new(String.trim(url)),
         true <- host |> String.downcase() |> String.replace_prefix("www.", "") == "github.com",
         [_, owner, repo, raw_tag] <- Regex.run(@tag_pattern, path),
         {:ok, tag} <- safe_decode(raw_tag),
         [_, raw_prefix, version] <- Regex.run(@semver_pattern, tag) do
      prefix =
        raw_prefix
        |> String.replace(~r/[-@\/]\z/, "")
        |> String.downcase()

      key =
        "github:#{String.downcase(owner)}/#{String.downcase(repo)}:#{prefix}"
        |> String.slice(0, 200)

      {:ok, %{key: key, version: String.slice(version, 0, 80)}}
    else
      _ -> :none
    end
  end

  def parse(_other), do: :none

  @doc """
  Compares two release items to determine which is newer (`:gt` means `a` is newer than `b`).
  Compares parsed semver versions first, falling back to publish time, then `inserted_at`,
  then `id` so missing dates always sort behind known dates.
  """
  @spec compare(map(), map()) :: :lt | :eq | :gt
  def compare(a, b) do
    case compare_semver(Map.get(a, :release_version), Map.get(b, :release_version)) do
      :eq -> compare_published(a, b)
      order -> order
    end
  end

  @doc """
  Collapses a list of sources so only the highest/newest release head is kept per
  non-nil `release_key`, preserving the relative order of all non-release sources
  and winning release heads.
  """
  @spec collapse_heads([map()]) :: [map()]
  def collapse_heads(sources) when is_list(sources) do
    heads = latest_by_key(sources)

    Enum.filter(sources, fn source ->
      case Map.get(source, :release_key) do
        nil -> true
        key -> Map.fetch!(heads, key).id == source.id
      end
    end)
  end

  @doc """
  Returns `%{superseded_source_id => latest_head_source}` for any release item in
  `sources` that has a newer release sharing the same `release_key`.
  """
  @spec superseded_map([map()]) :: %{term() => map()}
  def superseded_map(sources) when is_list(sources) do
    heads = latest_by_key(sources)
    Enum.reduce(sources, %{}, &put_superseded(&1, &2, heads))
  end

  defp put_superseded(%{release_key: nil}, acc, _heads), do: acc

  defp put_superseded(%{release_key: key, id: id}, acc, heads) do
    head = Map.fetch!(heads, key)
    if head.id == id, do: acc, else: Map.put(acc, id, head)
  end

  defp put_superseded(_other, acc, _heads), do: acc

  defp latest_by_key(sources), do: Enum.reduce(sources, %{}, &put_latest/2)

  defp put_latest(%{release_key: nil}, acc), do: acc

  defp put_latest(%{release_key: key} = source, acc) do
    Map.update(acc, key, source, &newer(source, &1))
  end

  defp put_latest(_other, acc), do: acc

  defp newer(candidate, current) do
    if compare(candidate, current) == :gt, do: candidate, else: current
  end

  defp safe_decode(tag) do
    {:ok, URI.decode(tag)}
  rescue
    ArgumentError -> :error
  end

  defp compare_semver(a, b) when is_binary(a) and is_binary(b) do
    case {Version.parse(a), Version.parse(b)} do
      {{:ok, va}, {:ok, vb}} -> Version.compare(va, vb)
      _ -> :eq
    end
  end

  defp compare_semver(_, _), do: :eq

  defp compare_published(a, b) do
    case {timestamp(a), timestamp(b)} do
      {nil, nil} -> compare_id(a, b)
      {nil, _} -> :lt
      {_, nil} -> :gt
      {ta, tb} -> compare_datetime(ta, tb, a, b)
    end
  end

  defp compare_datetime(ta, tb, a, b) do
    case DateTime.compare(ta, tb) do
      :eq -> compare_id(a, b)
      order -> order
    end
  end

  defp timestamp(%{published_at: %DateTime{} = dt}), do: dt
  defp timestamp(%{published_on: %Date{} = date}), do: DateTime.new!(date, ~T[00:00:00])
  defp timestamp(%{inserted_at: %DateTime{} = dt}), do: dt
  defp timestamp(_), do: nil

  defp compare_id(a, b) do
    ia = Map.get(a, :id)
    ib = Map.get(b, :id)

    cond do
      ia == ib -> :eq
      ia > ib -> :gt
      true -> :lt
    end
  end
end
