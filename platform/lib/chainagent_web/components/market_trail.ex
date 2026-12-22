defmodule ChainagentWeb.Components.MarketTrail do
  @moduledoc """
  Follows a recurring contract on a public chain. The author owns the timeline.
  Later observations live in the public Lake and never write to the author's draft.
  """
  use ChainagentWeb, :html
  require Ash.Query

  alias Chainagent.Research
  alias Chainagent.Research.{LiveQuotes, Polymarket, Source}
  alias ChainagentWeb.Components.{ChainParts, ResearchDesk}

  def series(chain) do
    with %{slug: slug} = series <- Polymarket.series(chain) do
      cited =
        for n <- chain.nodes,
            %{source: source} <- n.citations,
            String.starts_with?(source.url, Polymarket.url(slug) <> "?day="),
            do: source

      Map.put(series, :cited, cited)
    end
  end

  def arrivals(series) do
    prefix = Polymarket.url(series.slug) <> "?day="
    query = Ash.Query.filter(Source, contains(url, ^prefix))
    cited = MapSet.new(series.cited, & &1.id)

    with {:ok, page} <-
           Research.list_lake(series.source.inserted_at, DateTime.utc_now(), %{},
             actor: nil,
             query: query,
             page: [limit: 50]
           ) do
      {:ok,
       Enum.filter(
         page.results,
         &(&1.id not in cited and String.starts_with?(&1.url, prefix))
       )}
    end
  end

  def prices(slug) do
    odds = LiveQuotes.polymarket_quote(slug)
    btc = if String.starts_with?(slug, "will-bitcoin-"), do: LiveQuotes.hyperliquid_quote("BTC")

    {:ok,
     %{
       odds: if(odds && odds.slug == slug, do: LiveQuotes.format_pm_marker(odds)),
       btc: if(btc, do: LiveQuotes.format_hl_marker(btc)),
       at: Calendar.strftime(DateTime.utc_now(), "%H:%M UTC")
     }}
  end

  # A classification is recorded by Jev. Interpretation of the signed change
  # uses the sweep's stored summary, which survives a later page title refresh.
  def reading(%{label: nil}), do: "No classification yet"

  def reading(%{label: :signal, label_reason: :market_move, summary: summary})
      when is_binary(summary) do
    case Polymarket.movement(summary) do
      %{odds: odds, change: move} ->
        direction =
          cond do
            move > 0 -> "up #{move} points"
            move < 0 -> "down #{abs(move)} points"
            true -> "unchanged"
          end

        "Yes #{odds} · #{direction} in 24h"

      _ ->
        "No comparable Yes price"
    end
  end

  def reading(_), do: "No directional signal"

  # Use the contract's matching series, never a comparison contract.
  def stream(nil, _, _), do: nil

  def stream(series, arrivals, quotes) do
    latest = List.first(arrivals || []) || series.source
    odds = quotes && quotes.odds
    closed? = is_map(odds) and Map.get(odds, :closed, false)

    %{
      history: history(series.cited ++ (arrivals || []), odds),
      parent: series.node,
      value: if(odds, do: odds.price_text, else: reading(latest) |> String.split(" · ") |> hd()),
      at: if(odds, do: quotes.at, else: ResearchDesk.stamp(latest.inserted_at)),
      closed: closed?,
      href: if(odds, do: odds.url, else: ~p"/sources/#{latest.id}")
    }
  end

  defp history(sources, odds) do
    prices =
      for s <- Enum.uniq_by(sources, & &1.id),
          %{odds: value} <- [Polymarket.movement(s.summary)],
          {percent, "%"} <- [Float.parse(value)] do
        {DateTime.to_unix(s.inserted_at), percent}
      end

    prices =
      if odds && odds.outcome == "Yes",
        do: [{System.system_time(:second), Decimal.to_float(odds.raw_price)} | prices],
        else: prices

    prices |> Enum.sort() |> Enum.take(-32) |> Enum.map(&Tuple.to_list/1)
  end

  def latest_stream(chain) do
    with series when not is_nil(series) <- series(chain) do
      case arrivals(series) do
        {:ok, updates} -> stream(series, updates, nil)
        _ -> stream(series, [], nil)
      end
    end
  end

  def panel(assigns) do
    arrivals = Enum.uniq_by(assigns.arrivals.value || [], & &1.id)
    latest = List.first(arrivals) || assigns.series.source

    assigns =
      assign(assigns,
        latest: latest,
        earlier: Enum.drop(arrivals, 1),
        prices: assigns.quotes.value
      )

    ~H"""
    <section class="market-trail" aria-label="Market updates">
      <div>
        <small>Polymarket · latest observation</small>
        <a class="rd-link" href={~p"/sources/#{@latest.id}"}>{reading(@latest)} ↗</a>
        <span>
          {ResearchDesk.stamp(@latest.inserted_at)}
          <span :if={@latest.label}> · Jev · {elem(ChainParts.label_mark(@latest.label), 0)} · {ChainParts.label_reason(
            @latest.label_reason
          )}</span>
        </span>
      </div>
      <div :if={@prices && @prices.odds}>
        <small>{if Map.get(@prices.odds, :closed), do: "Closed · final odds", else: "Current odds"}</small>
        <a href={@prices.odds.url} target="_blank" rel="noopener noreferrer">{@prices.odds.price_text} ↗</a>
        <span>Checked {@prices.at}</span>
      </div>
      <div :if={@prices && @prices.btc}>
        <small>Bitcoin · Hyperliquid</small>
        <a href={@prices.btc.url} target="_blank" rel="noopener noreferrer">{@prices.btc.price_text} ↗</a>
        <span>Futures · checked {@prices.at}</span>
      </div>
      <details :if={@earlier != []}>
        <summary>
          {ChainagentWeb.Format.count(length(@earlier), "earlier observation", "earlier observations")} since the last citation
        </summary>
        <a :for={s <- @earlier} href={~p"/sources/#{s.id}"}>
          {ResearchDesk.stamp(s.inserted_at)} · {reading(s)} ↗
        </a>
      </details>
      <p :if={@arrivals.state in [:error, :stale] || @quotes.state in [:error, :stale]} role="status">
        Some market updates are unavailable.
      </p>
    </section>
    """
  end
end
