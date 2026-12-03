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
  @json "application/json"
  @window_days 14
  @slug ~r/\A[a-z0-9][a-z0-9-]{0,199}\z/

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

  @doc "The market with this slug, as Gamma states it."
  @spec market(String.t()) :: {:ok, market()} | {:unavailable, atom()} | {:again, atom()}
  def market(slug) do
    url = @gamma <> "/markets?" <> URI.encode_query(slug: slug)

    with {:ok, %{body: body}} <- OutsideRead.get(url, @json, :unnamed) do
      case Jason.decode(body) do
        {:ok, [found | _]} -> market_of(found)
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
