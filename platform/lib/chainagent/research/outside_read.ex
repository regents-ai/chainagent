defmodule Chainagent.Research.OutsideRead do
  @moduledoc """
  One read of a page on another website, the way the site reads every link it is
  given: a source's page (`Chainagent.Research.SourcePage`) and a Stream's feed
  (`Chainagent.Research.StreamFeed`), as the site, naming itself in the user
  agent; and a market venue's public API (`Chainagent.Research.Polymarket`),
  with no user agent at all, so the venue is told nothing of the site.

  Every request goes through `RegentHttp.Public`, the safe outbound client every
  Regent site shares: secure (https) links only, every address the host resolves
  to must be public, and it connects to that checked address. Redirects are
  followed here, at most `@redirects`, each one checked again from the start, so a
  redirect to a private address is refused like a link to one. The whole read,
  redirects included, has `@total_ms`, and the answer is at most `@max_bytes`.

  The answer is `{:ok, %{type, body}}`, the media type the site named and the
  body as it came; `{:unavailable, reason}` for a failure that another try will
  not change; or `{:again, reason}` for one that it may
  (`Chainagent.Research.Source` lists the reasons).

  `line/2` makes text from another website one line of plain text, cut to its
  bound: the words are other people's, shown as text and never followed as an
  instruction.
  """

  @max_bytes 2_000_000
  @total_ms 10_000
  @redirects 4

  @type reason :: atom()
  @type answer :: %{type: String.t() | nil, body: binary()}

  @doc """
  Reads `url`, following its redirects, asking for the media types in `accept`,
  as the site (`:site`) or with no user agent (`:unnamed`).
  """
  @spec get(String.t(), String.t(), :site | :unnamed) ::
          {:ok, answer()} | {:unavailable, reason()} | {:again, reason()}
  def get(url, accept, as \\ :site),
    do: get(url, {accept, as}, @redirects, System.monotonic_time(:millisecond) + @total_ms)

  defp get(url, ask, redirects, deadline) do
    with :ok <- readable(URI.parse(url)),
         {:ok, timeout} <- left(deadline) do
      url
      |> RegentHttp.Public.get(max_bytes: @max_bytes, timeout: timeout, headers: headers(ask))
      |> answer(url, ask, redirects, deadline)
    end
  end

  # Only a secure link is read; a literal private address is refused here, and a
  # name that resolves to one by `RegentHttp.Public`.
  defp readable(%URI{scheme: "https", host: host}) when is_binary(host) do
    case :inet.parse_strict_address(String.to_charlist(host)) do
      {:ok, address} ->
        if RegentHttp.Public.public_ip?(address), do: :ok, else: {:unavailable, :private_address}

      {:error, _not_an_address} ->
        :ok
    end
  end

  defp readable(%URI{}), do: {:unavailable, :not_secure}

  defp left(deadline) do
    case deadline - System.monotonic_time(:millisecond) do
      ms when ms > 0 -> {:ok, ms}
      _none -> {:again, :timed_out}
    end
  end

  defp headers({accept, :site}),
    do: [{"accept", accept}, {"user-agent", "Chainagent (+#{ChainagentWeb.Endpoint.url()})"}]

  defp headers({accept, :unnamed}), do: [{"accept", accept}]

  defp answer({:ok, %{status: status} = response}, url, ask, redirects, deadline)
       when status in 300..399 do
    case List.keyfind(response.headers, "location", 0) do
      {_location, _to} when redirects == 0 -> {:unavailable, :too_many_redirects}
      {_location, to} -> get(URI.to_string(URI.merge(url, to)), ask, redirects - 1, deadline)
      nil -> {:unavailable, :site_error}
    end
  end

  defp answer({:ok, %{status: status} = response}, _url, _ask, _redirects, _deadline)
       when status in 200..299,
       do: {:ok, %{type: media_type(response.headers), body: response.body}}

  defp answer({:ok, %{status: status}}, _url, _ask, _redirects, _deadline)
       when status in [404, 410],
       do: {:unavailable, :not_found}

  defp answer({:ok, %{status: 429}}, _url, _ask, _redirects, _deadline), do: {:again, :refused}

  defp answer({:ok, %{status: status}}, _url, _ask, _redirects, _deadline)
       when status in 400..499,
       do: {:unavailable, :refused}

  defp answer({:ok, %{status: _status}}, _url, _ask, _redirects, _deadline),
    do: {:again, :site_error}

  defp answer({:error, :too_large}, _url, _ask, _redirects, _deadline),
    do: {:unavailable, :too_large}

  defp answer({:error, :timeout}, _url, _ask, _redirects, _deadline), do: {:again, :timed_out}

  defp answer({:error, :non_public_address}, _url, _ask, _redirects, _deadline),
    do: {:unavailable, :private_address}

  # A host the safe client will not call, or a certificate it does not trust.
  defp answer({:error, reason}, _url, _ask, _redirects, _deadline)
       when reason in [:invalid_url, :tls_error],
       do: {:unavailable, :unreachable}

  defp answer({:error, _no_connection}, _url, _ask, _redirects, _deadline),
    do: {:again, :unreachable}

  defp media_type(headers) do
    case List.keyfind(headers, "content-type", 0) do
      {_name, value} -> value |> String.split(";") |> hd() |> String.trim() |> String.downcase()
      nil -> nil
    end
  end

  @doc "The body as UTF-8: as it came, or, when it is not UTF-8, read as Latin-1."
  @spec text(binary()) :: String.t()
  def text(body) do
    if String.valid?(body), do: body, else: :unicode.characters_to_binary(body, :latin1)
  end

  @doc """
  One line of plain text at most `length` long, or nil when nothing is left:
  control and formatting characters out, runs of spacing as one space, cut at a
  word with an ellipsis.
  """
  @spec line(String.t() | nil, pos_integer()) :: String.t() | nil
  def line(nil, _length), do: nil

  def line(text, length) do
    text
    |> String.replace(~r/\p{Cf}/u, "")
    |> String.replace(~r/[\p{Cc}\p{Z}\s]+/u, " ")
    |> String.trim()
    |> cut(length)
    |> case do
      "" -> nil
      line -> line
    end
  end

  defp cut(text, length) do
    if String.length(text) <= length do
      text
    else
      kept = String.slice(text, 0, length - 1)

      case String.split(kept, " ") do
        [_one_word] ->
          kept <> "…"

        words ->
          words |> Enum.drop(-1) |> Enum.join(" ") |> String.trim_trailing() |> Kernel.<>("…")
      end
    end
  end
end
