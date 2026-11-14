defmodule Chainagent.Research.SourceUrl do
  @moduledoc """
  The one spelling of a source link, so that every spelling of the same link
  finds the same `Chainagent.Research.Source`.

  Only `http` and `https` links with a host are taken, and a link carrying a user
  name or password is refused, since sources are shared with everyone. Then:

  - the scheme and the host are lowercased;
  - the fragment (`#...`) is dropped;
  - the scheme's default port (80, 443) is dropped;
  - every query parameter whose name starts with `utm_`, in any case, is dropped,
    and the others keep their order and spelling; an empty query is dropped;
  - the path loses its trailing slashes, and an empty path is `/`.

  Normalising a normalised link gives it back unchanged.
  """

  @max_length 2048

  @doc """
  The normalised link, or `:error` when `text` is not an http(s) link.

      iex> Chainagent.Research.SourceUrl.normalize("HTTPS://News.Example.COM:443/story/?utm_source=x&id=7#top")
      {:ok, "https://news.example.com/story?id=7"}

      iex> Chainagent.Research.SourceUrl.normalize("ftp://example.com/file")
      :error
  """
  @spec normalize(String.t()) :: {:ok, String.t()} | :error
  def normalize(text) when is_binary(text) do
    with trimmed when byte_size(trimmed) in 1..@max_length <- String.trim(text),
         {:ok, %URI{scheme: scheme, host: host, userinfo: nil} = uri}
         when scheme in ["http", "https"] and is_binary(host) and host != "" <-
           URI.new(trimmed),
         url when byte_size(url) <= @max_length <- spell(uri) do
      {:ok, url}
    else
      _ -> :error
    end
  end

  def normalize(_text), do: :error

  defp spell(uri) do
    URI.to_string(%URI{
      scheme: uri.scheme,
      host: String.downcase(uri.host),
      port: uri.port,
      path: path(uri.path),
      query: query(uri.query)
    })
  end

  defp path(nil), do: "/"

  defp path(path) do
    case String.trim_trailing(path, "/") do
      "" -> "/"
      path -> path
    end
  end

  defp query(nil), do: nil

  defp query(query) do
    query
    |> String.split("&")
    |> Enum.reject(&(&1 == "" or tracking?(&1)))
    |> case do
      [] -> nil
      kept -> Enum.join(kept, "&")
    end
  end

  defp tracking?(parameter),
    do: parameter |> String.downcase() |> String.starts_with?("utm_")
end
