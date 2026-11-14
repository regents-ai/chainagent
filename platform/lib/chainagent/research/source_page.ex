defmodule Chainagent.Research.SourcePage do
  @moduledoc """
  Reads a source's page once, for `Chainagent.Research.Source` `:retrieve`: its
  title, the site's name, a short excerpt and the date it was published, when the
  page states them.

  Every request goes through `RegentHttp.Public`, the safe outbound client every
  Regent site shares: secure (https) links only, every address the host resolves
  to must be public, and it connects to that checked address. Redirects are
  followed here, at most `@redirects`, each one checked again from the start, so a
  redirect to a private address is refused like a link to one. The whole read,
  redirects included, has `@total_ms`; the answer is at most `@max_bytes`; only
  HTML and plain text are read, and nothing on the page runs. The page is parsed
  with bounds on its depth, memory, attributes and time.

  What comes back is plain text, cut to its bound, with control and formatting
  characters taken out. It is the page's own words, shown as text and never
  followed as an instruction.

  The answer is `{:ok, page}`, `{:unavailable, reason}` for a failure that
  another try will not change, or `{:again, reason}` for one that it may
  (`Chainagent.Research.Source` lists the reasons).
  """

  @max_bytes 2_000_000
  @total_ms 10_000
  @redirects 4
  @excerpt_length 300
  @parse [max_depth: 512, max_memory: 64_000_000, max_attributes: 256, timeout: 2_000]

  @type reason :: atom()
  @type page :: %{
          title: String.t() | nil,
          publisher: String.t() | nil,
          excerpt: String.t() | nil,
          published_on: Date.t() | nil
        }

  @doc "Reads the page at `url`, following its redirects."
  @spec read(String.t()) :: {:ok, page()} | {:unavailable, reason()} | {:again, reason()}
  def read(url), do: get(url, @redirects, System.monotonic_time(:millisecond) + @total_ms)

  defp get(url, redirects, deadline) do
    with :ok <- readable(URI.parse(url)),
         {:ok, timeout} <- left(deadline) do
      url
      |> RegentHttp.Public.get(max_bytes: @max_bytes, timeout: timeout, headers: headers())
      |> answer(url, redirects, deadline)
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

  defp headers do
    [
      {"accept", "text/html, application/xhtml+xml, text/plain;q=0.9"},
      {"user-agent", "Chainagent (+#{ChainagentWeb.Endpoint.url()})"}
    ]
  end

  defp answer({:ok, %{status: status} = response}, url, redirects, deadline)
       when status in 300..399 do
    case List.keyfind(response.headers, "location", 0) do
      {_location, _to} when redirects == 0 -> {:unavailable, :too_many_redirects}
      {_location, to} -> get(URI.to_string(URI.merge(url, to)), redirects - 1, deadline)
      nil -> {:unavailable, :site_error}
    end
  end

  defp answer({:ok, %{status: status} = response}, _url, _redirects, _deadline)
       when status in 200..299,
       do: page(media_type(response.headers), response.body)

  defp answer({:ok, %{status: status}}, _url, _redirects, _deadline) when status in [404, 410],
    do: {:unavailable, :not_found}

  defp answer({:ok, %{status: 429}}, _url, _redirects, _deadline), do: {:again, :refused}

  defp answer({:ok, %{status: status}}, _url, _redirects, _deadline) when status in 400..499,
    do: {:unavailable, :refused}

  defp answer({:ok, %{status: _status}}, _url, _redirects, _deadline), do: {:again, :site_error}
  defp answer({:error, :too_large}, _url, _redirects, _deadline), do: {:unavailable, :too_large}
  defp answer({:error, :timeout}, _url, _redirects, _deadline), do: {:again, :timed_out}

  defp answer({:error, :non_public_address}, _url, _redirects, _deadline),
    do: {:unavailable, :private_address}

  # A host the safe client will not call, or a certificate it does not trust.
  defp answer({:error, reason}, _url, _redirects, _deadline)
       when reason in [:invalid_url, :tls_error],
       do: {:unavailable, :unreachable}

  defp answer({:error, _no_connection}, _url, _redirects, _deadline), do: {:again, :unreachable}

  defp media_type(headers) do
    case List.keyfind(headers, "content-type", 0) do
      {_name, value} -> value |> String.split(";") |> hd() |> String.trim() |> String.downcase()
      nil -> nil
    end
  end

  defp page(type, body) when type in ["text/html", "application/xhtml+xml"] do
    html = LazyHTML.from_document(text(body), @parse)

    {:ok,
     %{
       title: line(meta(html, ~s(meta[property="og:title"])) || first_text(html, "title"), 300),
       publisher: line(meta(html, ~s(meta[property="og:site_name"])), 200),
       excerpt: line(excerpt(html), @excerpt_length),
       published_on: published_on(html)
     }}
  rescue
    RuntimeError -> {:unavailable, :unreadable}
  end

  defp page("text/plain", body),
    do:
      {:ok,
       %{
         title: nil,
         publisher: nil,
         excerpt: line(text(body), @excerpt_length),
         published_on: nil
       }}

  defp page(_type, _body), do: {:unavailable, :not_a_page}

  # The body as UTF-8: as it came, or, when it is not UTF-8, read as Latin-1.
  defp text(body) do
    if String.valid?(body), do: body, else: :unicode.characters_to_binary(body, :latin1)
  end

  defp meta(html, selector) do
    html |> LazyHTML.query(selector) |> LazyHTML.attribute("content") |> Enum.find(&(&1 != ""))
  end

  defp first_text(html, selector) do
    case Enum.take(LazyHTML.query(html, selector), 1) do
      [node] -> LazyHTML.text(node)
      [] -> nil
    end
  end

  # The page's description, or else its opening paragraphs.
  defp excerpt(html) do
    meta(html, ~s(meta[property="og:description"])) ||
      meta(html, ~s(meta[name="description"])) ||
      paragraphs(html)
  end

  defp paragraphs(html) do
    html
    |> LazyHTML.query("article p, main p")
    |> Enum.take(3)
    |> case do
      [] -> html |> LazyHTML.query("p") |> Enum.take(3)
      found -> found
    end
    |> Enum.map_join(" ", &LazyHTML.text/1)
  end

  # The first date the page states it was published on, in its markup or in its
  # structured data, read as text.
  defp published_on(html) do
    stated =
      [
        ~s(meta[property="article:published_time"]),
        ~s(meta[itemprop="datePublished"]),
        ~s(meta[name="date"])
      ]
      |> Enum.map(&meta(html, &1))
      |> Enum.concat(structured_dates(html))

    Enum.find_value(stated, &date/1)
  end

  defp structured_dates(html) do
    html
    |> LazyHTML.query(~s(script[type="application/ld+json"]))
    |> Enum.flat_map(fn script ->
      Regex.scan(~r/"datePublished"\s*:\s*"([^"]{10,40})"/, LazyHTML.text(script),
        capture: :all_but_first
      )
    end)
    |> List.flatten()
  end

  defp date(<<day::binary-size(10), _rest::binary>>) do
    case Date.from_iso8601(day) do
      {:ok, date} -> date
      {:error, _not_a_date} -> nil
    end
  end

  defp date(_none), do: nil

  # One line of plain text at most `length` long: control and formatting
  # characters out, runs of spacing as one space, cut at a word with an ellipsis.
  defp line(nil, _length), do: nil

  defp line(text, length) do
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
