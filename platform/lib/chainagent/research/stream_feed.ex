defmodule Chainagent.Research.StreamFeed do
  @moduledoc """
  Reads a Stream's feed once, for `Chainagent.Research.Stream` `:collect`: who
  publishes it and its first entries, each with its link, title, summary and the
  time it was published.

  RSS 2.0, RSS 1.0, Atom 1.0 and JSON Feed 1.x are read. The feed is read as every
  link is (`Chainagent.Research.OutsideRead`): secure links only, public addresses
  only, at most 2 MB. XML is parsed by OTP's own SAX parser (`:xmerl_sax_parser`)
  with no DTD read from elsewhere, no entity declared and no external entity
  opened, so a feed can't make it read a file, call another address or grow its
  text without bound; JSON is parsed by Jason. Only the first `limit` entries
  are kept, as a feed lists its newest first.

  An entry's link is put in the site's one spelling
  (`Chainagent.Research.SourceUrl`); one without a link is left out, and one
  without a title takes the start of its summary. A summary is the entry's text
  with any markup and anything never shown as text (a script, a style) taken out,
  at most `@summary_length` characters. Every word is
  other people's: kept as text and never followed as an instruction.

  The answer is `{:ok, %{publisher, entries}}`, or `{:unavailable, reason}` and
  `{:again, reason}` as `OutsideRead` gives them, with `not_a_feed` for an answer
  that is none of these feeds and `unreadable` for a feed that breaks its own form.
  """

  import Chainagent.Research.OutsideRead, only: [line: 2]

  alias Chainagent.Research.{OutsideRead, SourceUrl}

  @accept "application/rss+xml, application/atom+xml, application/feed+json, " <>
            "application/xml;q=0.9, text/xml;q=0.9, application/json;q=0.8"
  @title_length 300
  @publisher_length 200
  @summary_length 1_000
  @markup [max_depth: 256, max_memory: 16_000_000, max_attributes: 256, timeout: 1_000]
  @unshown ~w(script style template noscript iframe object embed svg math head title)
  @blocks ~w(p div br li ul ol dl dt dd h1 h2 h3 h4 h5 h6 tr td th table blockquote pre
             section article header footer aside figure figcaption hr)

  @atom ~c"http://www.w3.org/2005/Atom"
  @rss1 ~c"http://purl.org/rss/1.0/"
  @rdf ~c"http://www.w3.org/1999/02/22-rdf-syntax-ns#"
  @dc ~c"http://purl.org/dc/elements/1.1/"
  @xml [:skip_external_dtd, :disallow_entities, {:external_entities, :none}]

  @months ~w(jan feb mar apr may jun jul aug sep oct nov dec)
  # RFC 822's zones, in hours from UTC.
  @zones %{
    "GMT" => 0,
    "UT" => 0,
    "UTC" => 0,
    "Z" => 0,
    "EST" => -5,
    "EDT" => -4,
    "CST" => -6,
    "CDT" => -5,
    "MST" => -7,
    "MDT" => -6,
    "PST" => -8,
    "PDT" => -7
  }
  @rfc822 ~r/\A(?:[A-Za-z]{3},?\s*)?(\d{1,2})\s+([A-Za-z]{3})\s+(\d{2,4})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([A-Za-z]{1,3}|[+-]\d{4})\z/

  @type entry :: %{
          url: String.t(),
          title: String.t(),
          summary: String.t() | nil,
          published_at: DateTime.t() | nil
        }
  @type feed :: %{publisher: String.t() | nil, entries: [entry()]}
  @type fetched :: %{
          publisher: String.t() | nil,
          entries: [entry()],
          etag: String.t() | nil,
          last_modified: String.t() | nil
        }

  @doc "Reads the feed at `url` and keeps its first `limit` entries."
  @spec read(String.t(), pos_integer()) ::
          {:ok, feed()} | {:unavailable, atom()} | {:again, atom()}
  def read(url, limit) do
    with {:ok, %{body: body, final_url: final_url}} <- OutsideRead.get(url, @accept),
         do: parse(body, final_url, limit)
  end

  @doc """
  Fetches the feed at `url` with optional conditional GET headers (`:if_none_match`,
  `:if_modified_since`) and returns its parsed entries plus updated validators, or
  `{:not_modified, validators}` on HTTP 304.
  """
  @spec fetch(String.t(), pos_integer(), keyword()) ::
          {:ok, fetched()}
          | {:not_modified, OutsideRead.validators()}
          | {:unavailable, atom()}
          | {:again, atom()}
  def fetch(url, limit, opts \\ []) do
    case OutsideRead.get(url, @accept, :site, opts) do
      {:not_modified, validators} ->
        {:not_modified, validators}

      {:ok, %{body: body, final_url: final_url, etag: etag, last_modified: lm}} ->
        with {:ok, feed} <- parse(body, final_url, limit) do
          {:ok, Map.merge(feed, %{etag: etag, last_modified: lm})}
        end

      error ->
        error
    end
  end

  @doc "The feed in `body`, read from `url`: its publisher and its first `limit` entries."
  @spec parse(binary(), String.t(), pos_integer()) :: {:ok, feed()} | {:unavailable, atom()}
  def parse(body, url, limit) do
    body = String.replace_prefix(body, "\uFEFF", "")

    result =
      case String.trim_leading(body) do
        "{" <> _ -> json(body, url, limit)
        "<" <> _ -> xml(body, url, limit)
        _other -> {:unavailable, :not_a_feed}
      end

    with {:ok, feed} <- result do
      {:ok, enrich_github_releases(feed, url)}
    end
  end

  defp enrich_github_releases(feed, url) do
    case github_releases_repo(url) do
      nil ->
        feed

      {owner, repo} ->
        down_repo = String.downcase(repo)
        prefix = "#{owner}/#{repo} "
        %{feed | entries: Enum.map(feed.entries, &enrich_github_entry(&1, down_repo, prefix))}
    end
  end

  defp enrich_github_entry(entry, down_repo, prefix) do
    if String.contains?(String.downcase(entry.title), down_repo) do
      entry
    else
      %{entry | title: line(prefix <> entry.title, @title_length)}
    end
  end

  defp github_releases_repo(url) when is_binary(url) do
    case URI.parse(url) do
      %URI{host: host, path: path} when is_binary(host) and is_binary(path) ->
        clean_host = host |> String.downcase() |> String.replace_prefix("www.", "")

        case {clean_host, Regex.run(~r/\A\/([^\/]+)\/([^\/]+)\/releases\.atom\/?\z/i, path)} do
          {"github.com", [_, owner, repo]} -> {owner, repo}
          _ -> nil
        end

      _ ->
        nil
    end
  end

  defp github_releases_repo(_), do: nil

  defp json(body, url, limit) do
    case Jason.decode(body) do
      {:ok, %{"version" => "https://jsonfeed.org/version/1" <> _, "items" => items} = feed}
      when is_list(items) ->
        entries = items |> Enum.take(limit) |> Enum.flat_map(&json_entry(&1, url))
        {:ok, %{publisher: line(string(feed["title"]), @publisher_length), entries: entries}}

      {:ok, _other} ->
        {:unavailable, :not_a_feed}

      {:error, _not_json} ->
        {:unavailable, :unreadable}
    end
  end

  defp json_entry(%{} = item, url) do
    summary =
      string(item["summary"]) || string(item["content_text"]) ||
        markup_text(string(item["content_html"]))

    entry(
      url,
      string(item["url"]) || string(item["external_url"]),
      string(item["title"]),
      summary,
      iso(string(item["date_published"]))
    )
  end

  defp json_entry(_not_an_item, _url), do: []

  defp string(value) when is_binary(value), do: value
  defp string(_value), do: nil

  defp xml(body, url, limit) do
    state = %{
      stack: [],
      depth: 0,
      root: nil,
      publisher: nil,
      entry: nil,
      capture: nil,
      entries: [],
      count: 0,
      limit: limit
    }

    case :xmerl_sax_parser.stream(body, [{:event_fun, &event/3}, {:event_state, state} | @xml]) do
      {:ok, %{root: :feed} = state, _rest} ->
        entries = state.entries |> Enum.reverse() |> Enum.flat_map(&xml_entry(&1, url))
        {:ok, %{publisher: line(state.publisher, @publisher_length), entries: entries}}

      {:ok, _not_a_feed, _rest} ->
        {:unavailable, :not_a_feed}

      {:fatal_error, _location, _reason, _end_tags, %{root: :feed}} ->
        {:unavailable, :unreadable}

      {:fatal_error, _location, _reason, _end_tags, _not_a_feed} ->
        {:unavailable, :not_a_feed}
    end
  end

  defp xml_entry(fields, url) do
    entry(
      url,
      fields[:link],
      fields[:title],
      markup_text(fields[:summary] || fields[:content]),
      rfc822(fields[:rfc822]) || iso(fields[:published]) || iso(fields[:updated])
    )
  end

  # One entry, or none without a link the site can keep.
  defp entry(feed_url, link, title, summary, published_at) when is_binary(link) do
    summary = line(summary, @summary_length)

    with {:ok, url} <- SourceUrl.normalize(URI.to_string(URI.merge(feed_url, String.trim(link)))),
         title when is_binary(title) <- line(title, @title_length) || line(summary, @title_length) do
      [%{url: url, title: title, summary: summary, published_at: published_at}]
    else
      _none -> []
    end
  end

  defp entry(_feed_url, _no_link, _title, _summary, _published_at), do: []

  # The parser's events, as `{:event_fun, fun}` takes them. Names come as
  # charlists, each with its namespace.
  defp event({:startElement, uri, name, _qname, attributes}, _location, state) do
    state = %{state | stack: [{uri, name} | state.stack], depth: state.depth + 1}

    cond do
      state.capture -> state
      state.depth == 1 -> %{state | root: root(uri, name)}
      state.root != :feed -> state
      true -> start(state, {uri, name}, attributes)
    end
  end

  defp event({:characters, chars}, _location, %{capture: {key, depth, text}} = state),
    do: %{state | capture: {key, depth, [text | chars]}}

  defp event({:endElement, _uri, _name, _qname}, _location, state) do
    state
    |> finish_capture()
    |> finish_entry()
    |> then(&%{&1 | stack: tl(&1.stack), depth: &1.depth - 1})
  end

  defp event(_event, _location, state), do: state

  defp root([], ~c"rss"), do: :feed
  defp root(@rdf, ~c"RDF"), do: :feed
  defp root(@atom, ~c"feed"), do: :feed
  defp root(_uri, _name), do: :other

  defp start(%{entry: nil} = state, _element, _attributes) do
    cond do
      entry?(state.stack) and state.count < state.limit ->
        %{state | entry: %{depth: state.depth, fields: %{}}}

      publisher?(state.stack) ->
        %{state | capture: {:publisher, state.depth, []}}

      true ->
        state
    end
  end

  defp start(%{entry: %{depth: depth}} = state, element, attributes)
       when state.depth == depth + 1 do
    case field(element, attributes) do
      {:capture, key} -> %{state | capture: {key, state.depth, []}}
      {:link, href} -> update_in(state.entry.fields, &Map.put_new(&1, :link, href))
      nil -> state
    end
  end

  defp start(state, _element, _attributes), do: state

  # An item of an RSS 2.0 channel or of an RSS 1.0 document, or an Atom entry.
  defp entry?([{[], ~c"item"}, {[], ~c"channel"} | _]), do: true
  defp entry?([{@rss1, ~c"item"}, {@rdf, ~c"RDF"}]), do: true
  defp entry?([{@atom, ~c"entry"}, {@atom, ~c"feed"}]), do: true
  defp entry?(_stack), do: false

  # The channel's or the feed's own title.
  defp publisher?([{[], ~c"title"}, {[], ~c"channel"}, {[], ~c"rss"}]), do: true
  defp publisher?([{@rss1, ~c"title"}, {@rss1, ~c"channel"}, {@rdf, ~c"RDF"}]), do: true
  defp publisher?([{@atom, ~c"title"}, {@atom, ~c"feed"}]), do: true
  defp publisher?(_stack), do: false

  defp field({uri, ~c"title"}, _attributes) when uri in [[], @rss1, @atom], do: {:capture, :title}
  defp field({uri, ~c"link"}, _attributes) when uri in [[], @rss1], do: {:capture, :link}
  defp field({@atom, ~c"link"}, attributes), do: alternate(attributes)

  defp field({uri, ~c"description"}, _attributes) when uri in [[], @rss1],
    do: {:capture, :summary}

  defp field({@atom, ~c"summary"}, _attributes), do: {:capture, :summary}
  defp field({@atom, ~c"content"}, _attributes), do: {:capture, :content}
  defp field({[], ~c"pubDate"}, _attributes), do: {:capture, :rfc822}
  defp field({@dc, ~c"date"}, _attributes), do: {:capture, :published}
  defp field({@atom, ~c"published"}, _attributes), do: {:capture, :published}
  defp field({@atom, ~c"updated"}, _attributes), do: {:capture, :updated}
  defp field(_element, _attributes), do: nil

  # An Atom link to the entry itself: no rel, or rel="alternate".
  defp alternate(attributes) do
    found = Map.new(attributes, fn {_uri, _prefix, name, value} -> {name, value} end)

    if Map.get(found, ~c"rel", ~c"alternate") == ~c"alternate" and found[~c"href"],
      do: {:link, List.to_string(found[~c"href"])}
  end

  defp finish_capture(%{capture: {key, depth, text}, depth: depth} = state) do
    text = :unicode.characters_to_binary(text)

    case key do
      :publisher -> %{state | capture: nil, publisher: text}
      key -> %{state | capture: nil} |> update_in([:entry, :fields], &Map.put_new(&1, key, text))
    end
  end

  defp finish_capture(state), do: state

  defp finish_entry(%{entry: %{depth: depth, fields: fields}, depth: depth} = state),
    do: %{state | entry: nil, entries: [fields | state.entries], count: state.count + 1}

  defp finish_entry(state), do: state

  # A summary given as markup, as RSS and JSON Feed often give it, as its text.
  defp markup_text(nil), do: nil

  defp markup_text(markup) do
    markup
    |> LazyHTML.from_fragment(@markup)
    |> LazyHTML.to_tree()
    |> words()
    |> IO.iodata_to_binary()
  rescue
    RuntimeError -> nil
  end

  # The words a reader sees: none from a script, a style or anything else never
  # shown as text, and a space between blocks so their words don't run together.
  defp words(nodes) when is_list(nodes), do: Enum.map(nodes, &words/1)
  defp words(text) when is_binary(text), do: text
  defp words({tag, _attributes, _children}) when tag in @unshown, do: []
  defp words({tag, _attributes, children}) when tag in @blocks, do: [" ", words(children), " "]
  defp words({_tag, _attributes, children}), do: words(children)
  defp words({:comment, _text}), do: []

  defp iso(nil), do: nil

  defp iso(text) do
    text = String.trim(text)

    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} ->
        at

      {:error, _not_a_time} ->
        case Date.from_iso8601(text) do
          {:ok, day} -> DateTime.new!(day, ~T[00:00:00])
          {:error, _not_a_day} -> nil
        end
    end
  end

  # RSS 2.0's dates, as RFC 822 writes them: "Sat, 14 Nov 2026 09:30:00 GMT".
  defp rfc822(nil), do: nil

  defp rfc822(text) do
    with [_all, day, month, year, hour, minute, second, zone] <-
           Regex.run(@rfc822, String.trim(text)),
         month when is_integer(month) <- month(month),
         offset when is_integer(offset) <- offset(zone),
         {:ok, at} <-
           NaiveDateTime.new(
             year(String.to_integer(year)),
             month,
             String.to_integer(day),
             String.to_integer(hour),
             String.to_integer(minute),
             if(second == "", do: 0, else: String.to_integer(second))
           ) do
      at |> DateTime.from_naive!("Etc/UTC") |> DateTime.add(-offset, :second)
    else
      _not_a_date -> nil
    end
  end

  defp month(name) do
    case Enum.find_index(@months, &(&1 == String.downcase(name))) do
      nil -> nil
      index -> index + 1
    end
  end

  defp year(year) when year < 100, do: 2000 + year
  defp year(year), do: year

  defp offset(<<sign, hours::binary-size(2), minutes::binary-size(2)>>) when sign in [?+, ?-] do
    seconds = String.to_integer(hours) * 3600 + String.to_integer(minutes) * 60
    if sign == ?+, do: seconds, else: -seconds
  end

  defp offset(zone) do
    case Map.fetch(@zones, String.upcase(zone)) do
      {:ok, hours} -> hours * 3600
      :error -> nil
    end
  end
end
