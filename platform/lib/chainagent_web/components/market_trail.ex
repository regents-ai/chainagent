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

  def series(%{visibility: :public} = chain) do
    # Each sweep appends ?day= to the venue URL. Two distinct dates distinguish a
    # series from a single comparison, even if the claims or strikes look alike.
    for node <- chain.nodes,
        %{source: s} <- node.citations,
        {:ok, slug} <- [Polymarket.slug(s.url)],
        String.starts_with?(s.url, Polymarket.url(slug) <> "?day=") do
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

  def arrivals(series) do
    prefix = Polymarket.url(series.slug) <> "?day="
    query = Ash.Query.filter(Source, contains(url, ^prefix))

    with {:ok, page} <-
           Research.list_lake(series.source.inserted_at, DateTime.utc_now(), %{},
             actor: nil,
             query: query,
             page: [limit: 50]
           ) do
      {:ok,
       Enum.filter(
         page.results,
         &(&1.id != series.source.id and String.starts_with?(&1.url, prefix))
       )}
    end
  end

  def prices(slug) do
    odds = LiveQuotes.polymarket_quote(slug)
    btc = if String.starts_with?(slug, "will-bitcoin-"), do: LiveQuotes.hyperliquid_quote("BTC")

    {:ok,
     %{
       odds: if(odds && odds.slug == slug && !odds.closed, do: LiveQuotes.format_pm_marker(odds)),
       btc: if(btc, do: LiveQuotes.format_hl_marker(btc)),
       at: Calendar.strftime(DateTime.utc_now(), "%H:%M UTC")
     }}
  end

  # A classification is recorded by Jev. Interpretation of the signed change
  # uses the sweep's stored summary, which survives a later page title refresh.
  def reading(%{label: nil}), do: "No classification yet"

  def reading(%{label: :signal, label_reason: :market_move, summary: summary})
      when is_binary(summary) do
    case Regex.run(
           ~r/market odds: Yes (\d+(?:\.\d+)?%), .*24h shift ([+-]?\d+(?:\.\d+)?) percentage points/,
           summary
         ) do
      [_, odds, delta] ->
        {move, _} = Float.parse(delta)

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

  def panel(assigns) do
    latest = List.first(assigns.arrivals.value || []) || assigns.series.source
    assigns = assign(assigns, latest: latest, prices: assigns.quotes.value)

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
        <small>Current odds</small>
        <a href={@prices.odds.url} target="_blank" rel="noopener noreferrer">{@prices.odds.price_text} ↗</a>
        <span>Checked {@prices.at}</span>
      </div>
      <div :if={@prices && @prices.btc}>
        <small>Bitcoin · Hyperliquid</small>
        <a href={@prices.btc.url} target="_blank" rel="noopener noreferrer">{@prices.btc.price_text} ↗</a>
        <span>Futures · checked {@prices.at}</span>
      </div>
      <details :if={@arrivals.value not in [nil, []]}>
        <summary>
          {ChainagentWeb.Format.count(length(@arrivals.value), "new observation", "new observations")} since the last citation
        </summary>
        <a :for={s <- @arrivals.value} href={~p"/sources/#{s.id}"}>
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
