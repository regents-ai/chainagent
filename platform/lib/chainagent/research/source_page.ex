defmodule Chainagent.Research.SourcePage do
  @moduledoc """
  Reads a source's page once, for `Chainagent.Research.Source` `:retrieve`: its
  title, the site's name, a short excerpt and the date it was published, when the
  page states them.

  The page is read as every link is (`Chainagent.Research.OutsideRead`): secure
  links only, public addresses only before and after each redirect, within one
  deadline and size. Only HTML and plain text are read, and nothing on the page
  runs. The page is parsed with bounds on its depth, memory, attributes and time.

  What comes back is plain text, cut to its bound, with control and formatting
  characters taken out. It is the page's own words, shown as text and never
  followed as an instruction.

  The answer is `{:ok, page}`, `{:unavailable, reason}` for a failure that
  another try will not change, or `{:again, reason}` for one that it may
  (`Chainagent.Research.Source` lists the reasons).
  """

  import Chainagent.Research.OutsideRead, only: [line: 2, text: 1]

  alias Chainagent.Research.OutsideRead

  @accept "text/html, application/xhtml+xml, text/plain;q=0.9"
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
  def read(url) do
    with {:ok, %{type: type, body: body}} <- OutsideRead.get(url, @accept), do: page(type, body)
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
end
