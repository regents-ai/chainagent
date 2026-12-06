defmodule Chainagent.Research.SourcePage do
  @moduledoc """
  Reads a source's page once, for `Chainagent.Research.Source` `:retrieve`: its
  title, the site's name, a short excerpt, the date it was published, and where
  that date came from (`date_source`: `:meta`, `:jsonld`, `:time`, `:url`, or
  `:unknown`).

  The page is read as every link is (`Chainagent.Research.OutsideRead`): secure
  links only, public addresses only before and after each redirect, within one
  deadline and size. Only HTML and plain text are read, and nothing on the page
  runs. The page is parsed with bounds on its depth, memory, attributes and time.

  Publish dates are extracted deterministically in four tiers:
  1. 15 standard HTML `<meta>` tags (`property`, `name`, or `itemprop`)
  2. Structured JSON-LD (`datePublished` / `dateCreated`, walking nested `@graph`
     / `mainEntity` / `mainEntityOfPage` safely up to depth 6)
  3. HTML `<time>` / `[itemprop="datePublished"]` markup
  4. A plausible date in the final or original URL path (`/YYYY/MM/DD` or `/YYYY-MM-DD`)

  Every candidate date is checked for plausibility (`1995-01-01` through one day
  ahead of UTC today), rejecting invalid calendar dates and garbage timestamps.
  """

  import Chainagent.Research.OutsideRead, only: [line: 2, text: 1]

  alias Chainagent.Research.OutsideRead

  @accept "text/html, application/xhtml+xml, text/plain;q=0.9"
  @excerpt_length 300
  @parse [max_depth: 512, max_memory: 64_000_000, max_attributes: 256, timeout: 2_000]
  @earliest_date ~D[1995-01-01]
  @max_jsonld_depth 6

  @date_meta_names [
    "article:published_time",
    "og:published_time",
    "og:article:published_time",
    "article:published",
    "datePublished",
    "parsely-pub-date",
    "sailthru.date",
    "dc.date.issued",
    "DC.date.issued",
    "dc.date",
    "citation_publication_date",
    "publish-date",
    "publish_date",
    "pubdate",
    "date"
  ]

  @months ~w(jan feb mar apr may jun jul aug sep oct nov dec)
  @iso_prefix ~r/\A(\d{4})-(\d{2})-(\d{2})(?:\z|[T\s])/
  @slash_date ~r/\A(\d{4})\/(\d{1,2})\/(\d{1,2})(?:\z|\s)/
  @rfc822_date ~r/\A(?:[A-Za-z]{3},?\s*)?(\d{1,2})\s+([A-Za-z]{3})\s+(\d{2,4})\b/
  @url_date ~r/(?:^|\/)(199[5-9]|20\d{2})[\/-](\d{1,2})[\/-](\d{1,2})(?=[\/\-_.]|$)/

  @type reason :: atom()
  @type date_source :: :meta | :jsonld | :time | :url | :unknown
  @type page :: %{
          title: String.t() | nil,
          publisher: String.t() | nil,
          excerpt: String.t() | nil,
          plain_text: String.t(),
          published_on: Date.t() | nil,
          date_source: date_source()
        }

  @doc "Reads the page at `url`, following its redirects."
  @spec read(String.t(), keyword()) ::
          {:ok, page()} | {:unavailable, reason()} | {:again, reason()}
  def read(url, opts \\ []) do
    today = Keyword.get(opts, :today, Date.utc_today())

    with {:ok, %{type: type, body: body, final_url: final_url}} <- OutsideRead.get(url, @accept) do
      page(type, body, [final_url, url], today)
    end
  end

  @doc "Extracts a plausible publish date from a URL path (`/YYYY/MM/DD` or `/YYYY-MM-DD`)."
  @spec date_in_url(String.t() | nil, Date.t()) :: Date.t() | nil
  def date_in_url(url, today \\ Date.utc_today())

  def date_in_url(url, today) when is_binary(url) do
    case URI.parse(url) do
      %URI{path: path} when is_binary(path) ->
        case Regex.run(@url_date, path) do
          [_, y, m, d] -> build_plausible(y, m, d, today)
          _ -> nil
        end

      _ ->
        nil
    end
  end

  def date_in_url(_other, _today), do: nil

  @doc "Parses an ISO-8601, `YYYY/MM/DD`, or RFC 822 date string if plausible (`1995..today+1d`)."
  @spec plausible_date(term(), Date.t()) :: Date.t() | nil
  def plausible_date(value, today \\ Date.utc_today())

  def plausible_date(value, today) when is_binary(value) do
    trimmed = String.trim(value)

    cond do
      trimmed == "" ->
        nil

      match = Regex.run(@iso_prefix, trimmed) ->
        [_, y, m, d] = match
        build_plausible(y, m, d, today)

      match = Regex.run(@slash_date, trimmed) ->
        [_, y, m, d] = match
        build_plausible(y, m, d, today)

      match = Regex.run(@rfc822_date, trimmed) ->
        [_, day, mon, year] = match
        parse_rfc822(year, mon, day, today)

      true ->
        nil
    end
  end

  def plausible_date(_other, _today), do: nil

  defp page(type, body, urls, today) when type in ["text/html", "application/xhtml+xml"] do
    html = LazyHTML.from_document(text(body), @parse)
    {published_on, date_source} = extract_date(html, urls, today)

    {:ok,
     %{
       title: line(meta(html, ~s(meta[property="og:title"])) || first_text(html, "title"), 300),
       publisher: line(meta(html, ~s(meta[property="og:site_name"])), 200),
       excerpt: line(excerpt(html), @excerpt_length),
       plain_text: plain_text(html),
       published_on: published_on,
       date_source: date_source
     }}
  rescue
    RuntimeError -> {:unavailable, :unreadable}
  end

  defp page("text/plain", body, urls, today) do
    plain = text(body)

    {published_on, date_source} =
      case first_url_date(urls, today) do
        %Date{} = d -> {d, :url}
        nil -> {nil, :unknown}
      end

    {:ok,
     %{
       title: nil,
       publisher: nil,
       excerpt: line(plain, @excerpt_length),
       plain_text: plain,
       published_on: published_on,
       date_source: date_source
     }}
  end

  defp page(_type, _body, _urls, _today), do: {:unavailable, :not_a_page}

  defp extract_date(html, urls, today) do
    with nil <- date_from_meta(html, today),
         nil <- date_from_jsonld(html, today),
         nil <- date_from_time(html, today),
         nil <- date_from_urls(urls, today) do
      {nil, :unknown}
    end
  end

  defp date_from_meta(html, today) do
    Enum.find_value(@date_meta_names, fn name ->
      value =
        meta(html, ~s(meta[property="#{name}"])) ||
          meta(html, ~s(meta[name="#{name}"])) ||
          meta(html, ~s(meta[itemprop="#{name}"]))

      case plausible_date(value, today) do
        %Date{} = d -> {d, :meta}
        nil -> nil
      end
    end)
  end

  defp date_from_jsonld(html, today) do
    html
    |> LazyHTML.query(~s(script[type="application/ld+json"]))
    |> Enum.find_value(&decode_jsonld_date(&1, today))
  end

  defp decode_jsonld_date(script, today) do
    with {:ok, decoded} <- Jason.decode(LazyHTML.text(script)),
         %Date{} = date <- jsonld_date(decoded, 0, today) do
      {date, :jsonld}
    else
      _ -> nil
    end
  end

  defp jsonld_date(_value, depth, _today) when depth > @max_jsonld_depth, do: nil

  defp jsonld_date(list, depth, today) when is_list(list) do
    Enum.find_value(list, &jsonld_date(&1, depth + 1, today))
  end

  defp jsonld_date(%{} = map, depth, today) do
    plausible_date(Map.get(map, "datePublished"), today) ||
      Enum.find_value(["@graph", "mainEntity", "mainEntityOfPage"], fn key ->
        case Map.get(map, key) do
          nil -> nil
          nested -> jsonld_date(nested, depth + 1, today)
        end
      end) ||
      plausible_date(Map.get(map, "dateCreated"), today)
  end

  defp jsonld_date(_other, _depth, _today), do: nil

  defp date_from_time(html, today) do
    candidates = [
      attr_first(html, ~s([itemprop="datePublished"]), "datetime"),
      attr_first(html, ~s([itemprop="datePublished"]), "content"),
      attr_first(html, "article time[datetime]", "datetime"),
      attr_first(html, "time[pubdate]", "datetime"),
      attr_first(html, "time[datetime]", "datetime")
    ]

    case Enum.find_value(candidates, &plausible_date(&1, today)) do
      %Date{} = d -> {d, :time}
      nil -> nil
    end
  end

  defp date_from_urls(urls, today) do
    case first_url_date(urls, today) do
      %Date{} = d -> {d, :url}
      nil -> nil
    end
  end

  defp first_url_date(urls, today) do
    urls |> Enum.uniq() |> Enum.find_value(&date_in_url(&1, today))
  end

  defp meta(html, selector) do
    html |> LazyHTML.query(selector) |> LazyHTML.attribute("content") |> Enum.find(&(&1 != ""))
  end

  defp attr_first(html, selector, attr) do
    html |> LazyHTML.query(selector) |> LazyHTML.attribute(attr) |> Enum.find(&(&1 != ""))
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

  @skip_tags MapSet.new(~w(script style noscript template svg))
  @block_tags MapSet.new(
                ~w(p div section article main header footer nav aside blockquote pre li ul ol tr td th h1 h2 h3 h4 h5 h6 br hr title figcaption dd dt)
              )

  # Visible page text in memory only (never stored on Source), skipping script/style nodes.
  defp plain_text(html) do
    html
    |> LazyHTML.to_tree()
    |> collect_text([])
    |> Enum.reverse()
    |> IO.iodata_to_binary()
  end

  defp collect_text([], acc), do: acc

  defp collect_text([node | rest], acc),
    do: collect_text(rest, collect_node(node, acc))

  defp collect_node(text, acc) when is_binary(text), do: [text | acc]

  defp collect_node({tag, _attrs, children}, acc) when is_binary(tag) do
    down = String.downcase(tag)

    cond do
      MapSet.member?(@skip_tags, down) ->
        acc

      MapSet.member?(@block_tags, down) ->
        acc = collect_text(children, [" " | acc])
        [" " | acc]

      true ->
        collect_text(children, acc)
    end
  end

  defp collect_node(_other, acc), do: acc

  defp parse_rfc822(year, mon, day, today) do
    with month when is_integer(month) <- month_number(mon),
         {y, ""} <- Integer.parse(year),
         {d, ""} <- Integer.parse(day) do
      full_year = if y < 100, do: 2000 + y, else: y
      validate_plausible(full_year, month, d, today)
    else
      _ -> nil
    end
  end

  defp month_number(mon) do
    case Enum.find_index(@months, &(&1 == String.downcase(mon))) do
      nil -> nil
      idx -> idx + 1
    end
  end

  defp build_plausible(y_str, m_str, d_str, today) do
    with {y, ""} <- Integer.parse(y_str),
         {m, ""} <- Integer.parse(m_str),
         {d, ""} <- Integer.parse(d_str) do
      validate_plausible(y, m, d, today)
    else
      _ -> nil
    end
  end

  defp validate_plausible(y, m, d, today) do
    case Date.new(y, m, d) do
      {:ok, date} ->
        if Date.compare(date, @earliest_date) != :lt and
             Date.compare(date, Date.add(today, 1)) != :gt,
           do: date

      {:error, _invalid} ->
        nil
    end
  end
end
