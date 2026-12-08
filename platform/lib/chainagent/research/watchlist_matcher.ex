defmodule Chainagent.Research.WatchlistMatcher do
  @moduledoc """
  Extracts crypto, perp, macro, and onchain-equity symbols from research text and
  matches incoming events or C&E Chains against an owner's private `WatchlistItem`s.
  """

  @ticker_aliases [
    {"BTC", ~w(bitcoin btc wbtc cbbtc satoshi)},
    {"ETH", ~w(ethereum eth ether weth steth vitalik eip rollup blob)},
    {"SOL", ~w(solana sol jito firedancer)},
    {"HYPE", ~w(hyperliquid hype hypercore hyperevm)},
    {"LINK", ~w(chainlink link ccip)},
    {"AAVE", ~w(aave gho)},
    {"ARB", ~w(arbitrum arb)},
    {"OP", ~w(optimism superchain)},
    {"SUI", ~w(sui mysten)},
    {"AVAX", ~w(avalanche avax)},
    {"DOGE", ~w(dogecoin doge)},
    {"XRP", ~w(ripple xrp)},
    {"UNI", ~w(uniswap uni)},
    {"ENA", ~w(ethena ena usde)},
    {"PENDLE", ~w(pendle)},
    {"TAO", ~w(bittensor tao)},
    {"ONDO", ~w(ondo rwa)},
    {"MSTR", ~w(microstrategy strategy mstr mstrc)},
    {"CRCL", ~w(circle usdc crcl)},
    {"NVDA", ~w(nvidia nvda nvdac blackwell)},
    {"PLTR", ~w(palantir pltr)},
    {"MSFT", ~w(microsoft msft msftc azure)},
    {"GOOGL", ~w(google alphabet googl googlc deepmind)},
    {"AAPL", ~w(apple aapl aaplc)},
    {"TSLA", ~w(tesla tsla tslac)},
    {"TSM", ~w(tsmc tsm foundry)},
    {"AMD", ~w(amd mi300)},
    {"SPY", ~w(s&p500 spy equities)},
    {"QQQ", ~w(nasdaq qqq)},
    {"USO", ~w(crude oil opec hormuz brent)},
    {"GOLD", ~w(gold bullion xau)},
    {"FED", ~w(fomc powell federal reserve interest rates rate cut rate hike)}
  ]

  @alias_lookup Map.new(@ticker_aliases)

  @doc "Extracts canonical ticker symbols mentioned in `text`."
  @spec extract_tickers(String.t() | nil) :: [String.t()]
  def extract_tickers(nil), do: []
  def extract_tickers(""), do: []

  def extract_tickers(text) when is_binary(text) do
    down = String.downcase(text)
    words = down |> String.replace(~r/[^a-z0-9&$]+/, " ") |> String.split() |> MapSet.new()

    cashtags =
      Regex.scan(~r/\$([A-Za-z]{2,8})\b/, text)
      |> Enum.map(fn [_, sym] -> String.upcase(sym) end)

    matched =
      for {ticker, aliases} <- @ticker_aliases,
          alias_list_matches?(aliases, down, words) do
        ticker
      end

    (cashtags ++ matched)
    |> Enum.uniq()
    |> Enum.take(6)
  end

  @doc """
  Returns the subset of watchlist symbols (uppercase or keyword strings) that match
  `text` (including alias expansion, cashtags, and Polymarket slug fragments).
  """
  @spec match_text(String.t() | nil, [map()]) :: [String.t()]
  def match_text(_text, []), do: []
  def match_text(nil, _items), do: []

  def match_text(text, watchlist_items) when is_binary(text) and is_list(watchlist_items) do
    down = String.downcase(text)
    words = down |> String.replace(~r/[^a-z0-9-]+/, " ") |> String.split() |> MapSet.new()
    extracted = MapSet.new(extract_tickers(text))

    watchlist_items
    |> Enum.filter(&item_matches?(&1, down, words, extracted))
    |> Enum.map(& &1.symbol)
    |> Enum.uniq()
  end

  @doc "Matches a `Source` struct (title + summary + excerpt + url + publisher) against watchlist."
  @spec match_source(map(), [map()]) :: [String.t()]
  def match_source(source, watchlist_items) do
    text = source_text(source)
    match_text(text, watchlist_items)
  end

  @doc "Extracts tickers from a `Source` struct."
  @spec source_tickers(map()) :: [String.t()]
  def source_tickers(source), do: extract_tickers(source_text(source))

  @doc "Matches a `Chain` struct (plus optional `TakeScaffold` impact) against watchlist."
  @spec match_chain(map(), [map()], map() | nil) :: [String.t()]
  def match_chain(chain, watchlist_items, impact \\ nil) do
    token_str =
      case impact do
        %{tokens_up: up, tokens_down: down} ->
          Enum.map_join(up ++ down, " ", &"#{&1.symbol} #{&1.name}")

        _ ->
          ""
      end

    text =
      Enum.join([chain.title || "", chain.claim || "", chain.description || "", token_str], " ")

    match_text(text, watchlist_items)
  end

  @doc """
  Picks the best-matching thesis (C&E Chain) from `my_chains` for an incoming event
  by shared tickers and meaningful keywords, falling back to `default_chain_id`.
  """
  @spec suggest_chain(map(), [map()], String.t() | nil) :: String.t() | nil
  def suggest_chain(_source, [], default_id), do: default_id

  def suggest_chain(source, my_chains, default_id) do
    src_text = source_text(source)
    src_tickers = MapSet.new(extract_tickers(src_text))
    src_words = meaningful_words(src_text)

    best =
      my_chains
      |> Enum.map(fn chain ->
        c_text = "#{chain.title} #{chain.claim}"
        c_tickers = MapSet.new(extract_tickers(c_text))
        c_words = meaningful_words(c_text)

        score =
          MapSet.size(MapSet.intersection(src_tickers, c_tickers)) * 5 +
            MapSet.size(MapSet.intersection(src_words, c_words))

        {score, chain.id}
      end)
      |> Enum.max_by(&elem(&1, 0), fn -> {0, default_id} end)

    case best do
      {score, chain_id} when score > 0 -> chain_id
      _ -> default_id || hd(my_chains).id
    end
  end

  defp item_matches?(%{kind: :polymarket, symbol: slug}, down, _words, _extracted) do
    slug_down = String.downcase(slug)
    slug_words = slug_down |> String.split("-") |> Enum.filter(&(String.length(&1) >= 4))

    String.contains?(down, slug_down) or
      (match?([_, _ | _], slug_words) and Enum.count(slug_words, &String.contains?(down, &1)) >= 2)
  end

  defp item_matches?(%{kind: :keyword, symbol: kw}, down, _words, _extracted) do
    kw_down = String.downcase(String.trim(kw))
    kw_down != "" and String.contains?(down, kw_down)
  end

  defp item_matches?(%{symbol: sym}, down, words, extracted) do
    up = String.upcase(sym)
    base = String.trim_trailing(up, "C")
    aliases = Map.get(@alias_lookup, up) || Map.get(@alias_lookup, base) || []

    MapSet.member?(extracted, up) or
      MapSet.member?(extracted, base) or
      MapSet.member?(words, String.downcase(up)) or
      alias_list_matches?(aliases, down, words)
  end

  defp alias_list_matches?(aliases, down, words) do
    Enum.any?(aliases, &alias_term_matches?(&1, down, words))
  end

  defp alias_term_matches?(term, down, words) do
    if String.contains?(term, " "),
      do: String.contains?(down, term),
      else: MapSet.member?(words, term)
  end

  defp source_text(source) do
    [
      Map.get(source, :title),
      Map.get(source, :summary),
      Map.get(source, :excerpt),
      Map.get(source, :publisher),
      Map.get(source, :url)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  @stop_words MapSet.new(~w(
    the and for with that this from have will into over under after before about
    what when where which their there they them been were would could should
    market markets price prices chain chains token tokens crypto news today
  ))

  defp meaningful_words(text) do
    text
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9\s]/, " ")
    |> String.split()
    |> Enum.filter(&(String.length(&1) >= 4 and not MapSet.member?(@stop_words, &1)))
    |> MapSet.new()
  end
end
