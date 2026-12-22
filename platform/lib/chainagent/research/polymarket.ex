defmodule Chainagent.Research.Polymarket do
  @moduledoc """
  Polymarket, the market venue the site reads (`Chainagent.Research.Market`),
  through the two public APIs Polymarket documents and nothing else of it:

  - Gamma (`https://gamma-api.polymarket.com/markets?slug=`): a market's
    question, its outcomes with each one's token, when it ends and whether it
    has closed; and its search (`/public-search?q=`), the markets whose events
    match some words;
  - the order book's price history (`https://clob.polymarket.com/prices-history`):
    one outcome's price, a point an hour, as a probability from 0 to 1, read 14
    days a request (it answers at most 15).

  Every read goes through `Chainagent.Research.OutsideRead` with no user agent,
  so a request names neither the site nor anyone on it; nothing is signed in and
  no account is used. No page of polymarket.com is read: a link an admin pastes
  is only taken apart for its market's slug, and `url/1` is the market's own
  address for readers to open.

  A price is kept as a percentage, a `Decimal` from 0 to 100 to two places, for
  the UTC hour it falls in; of two points in one hour, the later stands.
  """

  alias Chainagent.Research.OutsideRead

  @gamma "https://gamma-api.polymarket.com"
  @clob "https://clob.polymarket.com"
  @data_api "https://data-api.polymarket.com"
  @json "application/json"
  @window_days 14
  @slug ~r/\A[a-z0-9][a-z0-9-]{0,199}\z/
  @wallet_re ~r/\A0x[a-fA-F0-9]{40}\z/

  @type outcome :: %{name: String.t(), token: String.t()}
  @type market :: %{
          slug: String.t(),
          name: String.t(),
          outcomes: [outcome()],
          ends_at: DateTime.t() | nil,
          closed: boolean()
        }
  @type point :: %{hour: DateTime.t(), price: Decimal.t()}
  @type found :: %{slug: String.t(), name: String.t(), outcomes: [String.t()]}

  @doc """
  The market slug in a polymarket.com link (its last path segment) or in the
  slug itself, or `:error`.
  """
  @spec slug(String.t()) :: {:ok, String.t()} | :error
  def slug(text) when is_binary(text) do
    text = String.trim(text)

    case URI.new(text) do
      {:ok, %URI{scheme: scheme, host: host, path: path}}
      when scheme in ["http", "https"] and host in ["polymarket.com", "www.polymarket.com"] ->
        (path || "") |> String.split("/", trim: true) |> List.last() |> plain_slug()

      _not_a_link ->
        plain_slug(text)
    end
  end

  defp plain_slug(slug) when is_binary(slug),
    do: if(Regex.match?(@slug, slug), do: {:ok, slug}, else: :error)

  defp plain_slug(nil), do: :error

  @doc "The market's own page on polymarket.com."
  @spec url(String.t()) :: String.t()
  def url(slug), do: "https://polymarket.com/market/" <> slug

  @doc "The most frequently cited market with dated snapshots on a public chain."
  def series(%{visibility: :public} = chain) do
    # Each sweep appends ?day= to the venue URL. Two distinct dates distinguish a
    # series from a single comparison, even if the claims or strikes look alike.
    for node <- chain.nodes,
        %{source: s} <- node.citations,
        {:ok, slug} <- [slug(s.url)],
        String.starts_with?(s.url, url(slug) <> "?day=") do
      %{slug: slug, node: node.id, source: s}
    end
    |> Enum.uniq_by(& &1.source.id)
    |> Enum.group_by(& &1.slug)
    |> Map.values()
    |> Enum.filter(&match?([_, _ | _], &1))
    |> Enum.max_by(&length/1, fn -> [] end)
    |> Enum.max_by(& &1.source.inserted_at, DateTime, fn -> nil end)
  end

  def series(_), do: nil

  @doc "Yes price and signed 24-hour change as observed at the time of the sweep."
  def movement(summary) when is_binary(summary) do
    case Regex.run(
           ~r/market odds: Yes (\d+(?:\.\d+)?%), .*24h shift ([+-]?\d+(?:\.\d+)?) percentage points/,
           summary
         ) do
      [_, odds, delta] ->
        {move, _} = Float.parse(delta)

        %{odds: odds, change: move}

      _ ->
        nil
    end
  end

  def movement(_), do: nil

  @doc "The market with this slug, as Gamma states it."
  @spec market(String.t()) :: {:ok, market()} | {:unavailable, atom()} | {:again, atom()}
  def market(slug) do
    with {:ok, found} <- fetch_market_by_slug(slug) do
      market_of(found)
    end
  end

  defp fetch_market_by_slug(slug) do
    url = @gamma <> "/markets?" <> URI.encode_query(slug: slug)

    with {:ok, %{body: body}} <- OutsideRead.get(url, @json, :unnamed) do
      case Jason.decode(body) do
        {:ok, [found | _]} -> {:ok, found}
        {:ok, []} -> fetch_closed_market_by_slug(slug)
        _other -> {:unavailable, :unreadable}
      end
    end
  end

  # Gamma's `/markets?slug=` omits closed contracts unless `closed=true` is passed.
  defp fetch_closed_market_by_slug(slug) do
    url = @gamma <> "/markets?" <> URI.encode_query(slug: slug, closed: "true")

    with {:ok, %{body: body}} <- OutsideRead.get(url, @json, :unnamed) do
      case Jason.decode(body) do
        {:ok, [found | _]} -> {:ok, found}
        {:ok, []} -> {:unavailable, :not_found}
        _other -> {:unavailable, :unreadable}
      end
    end
  end

  defp market_of(%{"slug" => slug, "question" => question, "closed" => closed} = found)
       when is_binary(slug) and is_binary(question) and is_boolean(closed) do
    with {:ok, names} <- listed(found["outcomes"]),
         {:ok, tokens} <- listed(found["clobTokenIds"]),
         true <- length(names) == length(tokens) and names != [],
         {:ok, ends_at} <- ends_at(found["endDate"]) do
      {:ok,
       %{
         slug: slug,
         name: question,
         outcomes: Enum.zip_with(names, tokens, &%{name: &1, token: &2}),
         ends_at: ends_at,
         closed: closed
       }}
    else
      _unreadable -> {:unavailable, :unreadable}
    end
  end

  defp market_of(_unreadable), do: {:unavailable, :unreadable}

  @doc """
  The open markets of the open events Gamma's search finds for `words`, in its
  order, each with its question and its outcomes' names. An open event may hold
  closed markets, which are left out.
  """
  @spec search(String.t()) :: {:ok, [found()]} | {:unavailable, atom()} | {:again, atom()}
  def search(words) do
    query = URI.encode_query(q: words, limit_per_type: 5, events_status: "active")
    url = @gamma <> "/public-search?" <> query

    with {:ok, %{body: body}} <- OutsideRead.get(url, @json, :unnamed) do
      case Jason.decode(body) do
        {:ok, %{"events" => events}} when is_list(events) -> {:ok, open_markets(events)}
        {:ok, %{"events" => nil}} -> {:ok, []}
        _other -> {:unavailable, :unreadable}
      end
    end
  end

  defp open_markets(events) do
    for %{"markets" => markets} when is_list(markets) <- events,
        %{"slug" => slug, "question" => question, "active" => true, "closed" => false} = found <-
          markets,
        is_binary(slug) and is_binary(question),
        {:ok, slug} <- [plain_slug(slug)],
        {:ok, [_one | _] = outcomes} <- [listed(found["outcomes"])],
        do: %{slug: slug, name: question, outcomes: outcomes}
  end

  # Gamma sends these lists as JSON text inside the JSON.
  defp listed(text) when is_binary(text) do
    case Jason.decode(text) do
      {:ok, list} when is_list(list) ->
        if Enum.all?(list, &is_binary/1), do: {:ok, list}, else: :error

      _other ->
        :error
    end
  end

  defp listed(_other), do: :error

  defp ends_at(nil), do: {:ok, nil}

  defp ends_at(text) when is_binary(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} -> {:ok, at}
      _other -> :error
    end
  end

  @doc """
  The outcome `token`'s hourly prices from `from` to `to`, read a window at a
  time, oldest first. Any window failing fails the whole read, so a read keeps
  every price or none.
  """
  @spec history(String.t(), DateTime.t(), DateTime.t()) ::
          {:ok, [point()]} | {:unavailable, atom()} | {:again, atom()}
  def history(token, from, to) do
    windows(DateTime.to_unix(from), DateTime.to_unix(to))
    |> Enum.reduce_while({:ok, []}, fn {start, stop}, {:ok, points} ->
      case window(token, start, stop) do
        {:ok, more} -> {:cont, {:ok, points ++ more}}
        failed -> {:halt, failed}
      end
    end)
    |> case do
      {:ok, points} -> {:ok, hourly(points)}
      failed -> failed
    end
  end

  defp windows(start, stop) when start >= stop, do: []

  defp windows(start, stop) do
    step = @window_days * 86_400
    for from <- start..(stop - 1)//step, do: {from, min(from + step, stop)}
  end

  defp window(token, start, stop) do
    query = URI.encode_query(market: token, startTs: start, endTs: stop, fidelity: 60)

    with {:ok, %{body: body}} <-
           OutsideRead.get(@clob <> "/prices-history?" <> query, @json, :unnamed) do
      case Jason.decode(body, floats: :decimals) do
        {:ok, %{"history" => history}} when is_list(history) -> points(history, start, stop)
        _other -> {:unavailable, :unreadable}
      end
    end
  end

  # The window's own points: the answer also carries the price as it is now.
  defp points(history, start, stop) do
    Enum.reduce_while(history, {:ok, []}, fn
      %{"t" => t, "p" => p}, {:ok, kept} when is_integer(t) and t >= start and t <= stop ->
        case percent(p) do
          {:ok, price} -> {:cont, {:ok, [%{at: t, price: price} | kept]}}
          :error -> {:halt, {:unavailable, :unreadable}}
        end

      %{"t" => t, "p" => _p}, acc when is_integer(t) ->
        {:cont, acc}

      _unreadable, _acc ->
        {:halt, {:unavailable, :unreadable}}
    end)
    |> case do
      {:ok, kept} -> {:ok, Enum.reverse(kept)}
      failed -> failed
    end
  end

  defp percent(p) when is_integer(p), do: percent(Decimal.new(p))

  defp percent(%Decimal{} = p) do
    if Decimal.compare(p, 0) != :lt and Decimal.compare(p, 1) != :gt,
      do: {:ok, p |> Decimal.mult(100) |> Decimal.round(2)},
      else: :error
  end

  defp percent(_other), do: :error

  @doc """
  Fetches a live quote for a single Polymarket market slug from Gamma, returning
  live outcome probabilities (0..100%), 24h delta in percentage points, and 24h volume.
  """
  @spec live_quote(String.t()) :: {:ok, map()} | {:unavailable, atom()} | {:again, atom()}
  def live_quote(slug) when is_binary(slug) do
    with {:ok, found} <- fetch_market_by_slug(slug) do
      parse_live_market(found)
    end
  end

  @doc """
  Fetches active high-volume Polymarket markets from Gamma sorted by 24h volume and
  returns live odds, 24h percentage-point delta, and volume.
  """
  @spec top_movers(keyword()) :: {:ok, [map()]} | {:unavailable, atom()} | {:again, atom()}
  def top_movers(opts \\ []) do
    limit = Keyword.get(opts, :limit, 24)

    query =
      URI.encode_query(
        active: "true",
        closed: "false",
        order: "volume24hr",
        ascending: "false",
        limit: limit
      )

    with {:ok, %{body: body}} <- OutsideRead.get(@gamma <> "/markets?" <> query, @json, :unnamed) do
      parse_top_movers(body)
    end
  end

  defp parse_top_movers(body) do
    case Jason.decode(body) do
      {:ok, list} when is_list(list) -> {:ok, Enum.flat_map(list, &wrap_live_market/1)}
      _ -> {:unavailable, :unreadable}
    end
  end

  defp wrap_live_market(item) do
    case parse_live_market(item) do
      {:ok, market} -> [market]
      _ -> []
    end
  end

  @doc """
  Keyless read of open Polymarket positions for a public 0x wallet via
  `https://data-api.polymarket.com/positions`. Never sends credentials.
  """
  @spec user_positions(String.t()) :: {:ok, [map()]} | {:unavailable, atom()} | {:again, atom()}
  def user_positions(wallet) when is_binary(wallet) do
    clean = String.trim(wallet)

    if Regex.match?(@wallet_re, clean) do
      query = URI.encode_query(user: clean, sizeThreshold: "1", limit: "25")

      case OutsideRead.get(@data_api <> "/positions?" <> query, @json, :unnamed) do
        {:ok, %{body: body}} -> {:ok, parse_user_positions(body, clean)}
        other -> other
      end
    else
      {:unavailable, :invalid_wallet}
    end
  end

  def user_positions(_), do: {:unavailable, :invalid_wallet}

  defp parse_user_positions(body, wallet) do
    case Jason.decode(body) do
      {:ok, rows} when is_list(rows) ->
        rows |> Enum.flat_map(&position_row(&1, wallet)) |> Enum.uniq_by(& &1.symbol)

      _ ->
        []
    end
  end

  defp position_row(%{"slug" => slug} = row, wallet) when is_binary(slug) do
    case plain_slug(slug) do
      {:ok, valid_slug} ->
        title = OutsideRead.line(row["title"], 90) || valid_slug
        outcome = OutsideRead.line(row["outcome"], 24) || "Yes"

        [
          %{
            symbol: valid_slug,
            kind: :polymarket,
            wallet_address: wallet,
            note: "Polymarket #{outcome}: #{title}" |> String.slice(0, 140)
          }
        ]

      :error ->
        []
    end
  end

  defp position_row(_row, _wallet), do: []

  @doc "Whether a live or stored Polymarket market has closed or passed its `ends_at` timestamp."
  @spec ended?(map(), DateTime.t()) :: boolean()
  def ended?(market, now \\ DateTime.utc_now())

  def ended?(%{closed: true}, _now), do: true

  def ended?(%{ends_at: %DateTime{} = ends_at}, now),
    do: DateTime.before?(ends_at, now)

  def ended?(_, _now), do: false

  @doc "Extracts the UTC snapshot `Date` from a `?day=YYYY-MM-DD` Polymarket URL, or `nil`."
  @spec snapshot_day(String.t() | nil) :: Date.t() | nil
  def snapshot_day(url) when is_binary(url) do
    with %URI{query: query} when is_binary(query) <- URI.parse(url),
         %{"day" => day} <- URI.decode_query(query),
         {:ok, date} <- Date.from_iso8601(day) do
      date
    else
      _ -> nil
    end
  end

  def snapshot_day(_), do: nil

  @doc "Formats a concise title for a Polymarket source snapshot (open or closed)."
  @spec snapshot_title(map(), DateTime.t()) :: String.t()
  def snapshot_title(m, now \\ DateTime.utc_now()) do
    price = Chainagent.Research.MarketPrice.figure(m.price, :percent)

    if ended?(m, now) do
      "Polymarket (Closed): #{m.name} · Final #{m.outcome} #{price}"
    else
      "Polymarket: #{m.name} at #{m.outcome} #{price}#{format_delta_suffix(m.change_24h_pts)}"
    end
    |> String.slice(0, 290)
  end

  defp format_delta_suffix(pts) when is_number(pts) and abs(pts) >= 0.5 do
    sign = if pts > 0, do: "+", else: ""
    " (#{sign}#{:erlang.float_to_binary(pts * 1.0, decimals: 1)}pt 24h)"
  end

  defp format_delta_suffix(_), do: ""

  @doc "Formats a summary compatible with `Polymarket.movement/1` and closed-market detection."
  @spec snapshot_summary(map(), DateTime.t()) :: String.t()
  def snapshot_summary(m, now \\ DateTime.utc_now()) do
    price = Chainagent.Research.MarketPrice.figure(m.price, :percent)
    vol_m = :erlang.float_to_binary((m.volume_24h_usd || 0.0) / 1_000_000.0, decimals: 2)
    prefix = if ended?(m, now), do: "Closed Polymarket final", else: "Polymarket"

    ("#{prefix} market odds: #{m.outcome} #{price}, " <>
       "24h volume $#{vol_m}M, 24h shift #{m.change_24h_pts} percentage points.")
    |> String.slice(0, 950)
  end

  @doc "Formats a short plain-English excerpt for a Polymarket source snapshot."
  @spec snapshot_excerpt(map(), DateTime.t()) :: String.t()
  def snapshot_excerpt(m, now \\ DateTime.utc_now()) do
    price = Chainagent.Research.MarketPrice.figure(m.price, :percent)
    vol_m = :erlang.float_to_binary((m.volume_24h_usd || 0.0) / 1_000_000.0, decimals: 2)

    if ended?(m, now) do
      "Market closed on Polymarket. Final #{m.outcome} odds: #{price} (24h volume $#{vol_m}M)."
    else
      "Open on Polymarket: #{m.outcome} #{price}, 24h shift #{m.change_24h_pts} pts, 24h volume $#{vol_m}M. Updates until closed."
    end
    |> String.slice(0, 295)
  end

  defp parse_live_market(%{"slug" => slug, "question" => question} = found)
       when is_binary(slug) and is_binary(question) do
    with {:ok, valid_slug} <- plain_slug(slug),
         {:ok, names} <- listed(found["outcomes"]),
         {:ok, prices} <- listed(found["outcomePrices"]),
         true <- names != [] and length(names) == length(prices),
         {:ok, yes_prob} <- parse_prob_percent(hd(prices)) do
      delta_pts = parse_delta_pts(found["oneDayPriceChange"])
      volume = parse_float_num(found["volume24hr"])

      ends_at =
        case ends_at(found["endDate"]) do
          {:ok, dt} -> dt
          _ -> nil
        end

      {:ok,
       %{
         slug: valid_slug,
         venue: :polymarket,
         unit: :percent,
         name: OutsideRead.line(question, 220) || question,
         outcome: hd(names),
         price: yes_prob,
         change_24h_pts: delta_pts,
         volume_24h_usd: volume,
         ends_at: ends_at,
         closed: found["closed"] == true,
         url: url(valid_slug)
       }}
    else
      _ -> {:unavailable, :unreadable}
    end
  end

  defp parse_live_market(_), do: {:unavailable, :unreadable}

  defp parse_prob_percent(str) when is_binary(str) do
    case Decimal.parse(str) do
      {dec, ""} -> percent(dec)
      _ -> :error
    end
  end

  defp parse_prob_percent(_), do: :error

  defp parse_delta_pts(val) when is_number(val), do: Float.round(val * 100.0, 1)

  defp parse_delta_pts(val) when is_binary(val) do
    case Float.parse(val) do
      {f, _} -> Float.round(f * 100.0, 1)
      :error -> 0.0
    end
  end

  defp parse_delta_pts(_), do: 0.0

  defp parse_float_num(val) when is_float(val), do: val
  defp parse_float_num(val) when is_integer(val), do: val * 1.0

  defp parse_float_num(val) when is_binary(val) do
    case Float.parse(val) do
      {f, _} -> f
      :error -> 0.0
    end
  end

  defp parse_float_num(_), do: 0.0

  @doc """
  Returns true when a Polymarket market or Lake source is a sports or esports match
  rather than a macro, crypto, tech, finance, or policy catalyst market.
  """
  @sports_slug_prefixes ~w(
    cs2- csgo- atp- wta- itf- lol- dota- val- valorant- nba- wnba- nfl- nhl- mlb-
    ncaa- cbb- cfb- ufc- mma- epl- ucl- uel- f1- tennis- soccer- football- esports-
    cricket- ipl- golf- pga- boxing- nascar- bun- lal- ser- lig1- mls- khl-
  )
  @sports_re ~r/\b(vs\.?|versus|nfl|nba|wnba|mlb|nhl|ncaa|ufc|fifa|atp|wta|itf|cs2|csgo|counter-strike|dota|valorant|league of legends|esl|bo3|bo5|playoffs|challenger league|super bowl|world series|premier league|champions league|europa league|bundesliga|la liga|serie a|ligue 1|grand slam|wimbledon|roland garros|cricket|ipl|pga|nascar|boxing|mma|esports|moneyline|spread)\b/i

  @spec sports_or_esports?(map()) :: boolean()
  def sports_or_esports?(%{slug: slug, name: name}) do
    slug_low = String.downcase(to_string(slug || ""))
    text = "#{slug_low} #{name}"

    Enum.any?(@sports_slug_prefixes, &String.starts_with?(slug_low, &1)) or
      Regex.match?(@sports_re, text)
  end

  def sports_or_esports?(%{publisher: pub, url: url, title: title}) do
    if String.downcase(to_string(pub || "")) == "polymarket" do
      slug_part =
        url
        |> to_string()
        |> URI.parse()
        |> Map.get(:path)
        |> to_string()
        |> String.split("/", trim: true)
        |> List.last()
        |> to_string()

      sports_or_esports?(%{slug: slug_part, name: title || ""})
    else
      false
    end
  end

  def sports_or_esports?(_), do: false

  defp hourly(points) do
    points
    |> Enum.sort_by(& &1.at)
    |> Enum.group_by(&div(&1.at, 3600))
    |> Enum.map(fn {hour, in_hour} ->
      %{hour: DateTime.from_unix!(hour * 3600), price: List.last(in_hour).price}
    end)
    |> Enum.sort_by(& &1.hour, DateTime)
  end
end
