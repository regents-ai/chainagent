defmodule Chainagent.Research.AlertEvaluator do
  @moduledoc """
  Evaluates active `Chainagent.Research.AlertRule`s against live Hyperliquid /
  Polymarket quotes, C&E Chain disputing counts, and high-signal Lake items.

  Respects each rule's `cooldown_minutes`, records an in-app
  `Chainagent.Activity.Notification` (updating the header bell over PubSub), and
  creates a `Chainagent.Research.AlertDelivery` row that queues an SSRF-safe
  outbound HTTPS webhook job when `webhook_url` is configured.
  """

  require Ash.Query

  alias Chainagent.Activity.Notification
  alias Chainagent.Actors.{Human, System}
  alias Chainagent.Research

  alias Chainagent.Research.{
    AlertRule,
    LiveQuotes,
    MarketPrice,
    Polymarket,
    PushDispatcher,
    WatchlistMatcher
  }

  @system %System{}

  @doc "Evaluates all enabled alert rules. Returns the number of rules triggered."
  @spec evaluate_all(keyword()) :: {:ok, non_neg_integer()}
  def evaluate_all(opts \\ []) do
    now = Keyword.get(opts, :now, DateTime.utc_now())

    case Research.list_active_alert_rules(actor: @system) do
      {:ok, rules} ->
        triggered =
          Enum.count(rules, fn rule ->
            evaluate_rule(rule, now, opts) == :triggered
          end)

        {:ok, triggered}

      _ ->
        {:ok, 0}
    end
  end

  @doc "Evaluates active `:chain_disputed` rules watching `chain_id`."
  @spec evaluate_for_chain(Ecto.UUID.t(), keyword()) :: :ok
  def evaluate_for_chain(chain_id, opts \\ []) when is_binary(chain_id) do
    now = Keyword.get(opts, :now, DateTime.utc_now())

    AlertRule
    |> Ash.Query.for_read(:active, %{}, actor: @system)
    |> Ash.Query.filter(kind == :chain_disputed and chain_id == ^chain_id)
    |> Ash.read(actor: @system)
    |> case do
      {:ok, rules} ->
        Enum.each(rules, &evaluate_rule(&1, now, opts))
        :ok

      _ ->
        :ok
    end
  end

  @doc "Evaluates active `:watchlist_signal` rules against one newly Jev-labelled Lake source."
  @spec evaluate_for_source(map(), keyword()) :: :ok
  def evaluate_for_source(source, opts \\ [])

  def evaluate_for_source(%{label: :signal, suspect_combo: false} = source, opts) do
    now = Keyword.get(opts, :now, DateTime.utc_now())
    score = source.signal_score || 67

    AlertRule
    |> Ash.Query.for_read(:active, %{}, actor: @system)
    |> Ash.Query.filter(kind == :watchlist_signal)
    |> Ash.read(actor: @system)
    |> case do
      {:ok, rules} ->
        Enum.each(rules, &maybe_fire_source_rule(&1, source, score, now))
        :ok

      _ ->
        :ok
    end
  end

  def evaluate_for_source(_source, _opts), do: :ok

  defp maybe_fire_source_rule(rule, source, score, now) do
    eligible? =
      not cooling_down?(rule, now) and
        Decimal.compare(Decimal.new(score), rule.threshold) != :lt and
        source_matches_rule?(source, rule)

    if eligible? do
      fire(rule, Decimal.new(score), source_signal_details(rule, source, score), now)
    end
  end

  defp source_signal_details(rule, source, score) do
    %{
      event_type: "alert.watchlist_signal",
      headline: "Signal (#{score}): #{String.slice(source.title || "", 0, 140)}",
      body: "#{source.publisher || "Daily Sweep"} matched #{rule.symbol || "your watchlist"}",
      path: "/sources/#{source.id}",
      extra: %{
        source_id: source.id,
        source_title: source.title,
        source_url: source.url,
        signal_score: score,
        fact_score: source.fact_score,
        hype_score: source.hype_score
      }
    }
  end

  @doc "Sends a single test delivery for an owner's alert rule immediately."
  @spec test_rule(AlertRule.t()) :: {:ok, struct()} | {:error, term()}
  def test_rule(%AlertRule{} = rule) do
    now = DateTime.utc_now()
    status = if has_webhook?(rule), do: :pending, else: :in_app

    payload = %{
      event: "alert.test",
      rule_id: rule.id,
      rule_name: rule.name,
      kind: Atom.to_string(rule.kind),
      venue: Atom.to_string(rule.venue),
      symbol: rule.symbol,
      threshold: Decimal.to_string(rule.threshold),
      triggered_at: DateTime.to_iso8601(now),
      site: Chainagent.SiteUrl.base()
    }

    _ =
      Ash.create(
        Notification,
        %{
          human_account_id: rule.owner_id,
          title: "Test alert: #{rule.name}",
          body:
            if(has_webhook?(rule),
              do: "Queued test webhook delivery.",
              else: "In-app alert active."
            ),
          path: rule_path(rule)
        },
        action: :notify,
        actor: @system
      )

    Research.record_alert_delivery(
      %{
        rule_id: rule.id,
        owner_id: rule.owner_id,
        event_type: "alert.test",
        headline: "Test alert: #{rule.name}",
        payload: payload,
        webhook_url: rule.webhook_url,
        delivery_status: status
      },
      actor: @system
    )
  end

  @doc false
  def evaluate_rule(%AlertRule{} = rule, now, _opts \\ []) do
    if cooling_down?(rule, now) do
      :skipped
    else
      case check_condition(rule) do
        {:hit, current_value, details} ->
          fire(rule, current_value, details, now)
          :triggered

        :no_hit ->
          :ok
      end
    end
  end

  defp check_condition(%AlertRule{kind: kind, venue: :hyperliquid, symbol: sym} = rule)
       when kind in [:price_above, :price_below] and is_binary(sym) do
    case LiveQuotes.hyperliquid_quote(sym) do
      %{mark_px: px} = q -> check_hl_rule(rule, q, px)
      _ -> :no_hit
    end
  end

  defp check_condition(%AlertRule{kind: kind, venue: :polymarket} = rule)
       when kind in [:price_above, :price_below] do
    slug = rule_polymarket_slug(rule)

    case LiveQuotes.polymarket_quote(slug) do
      %{price: pct} = q ->
        if Polymarket.ended?(q), do: :no_hit, else: check_pm_rule(rule, q, pct)

      _ ->
        :no_hit
    end
  end

  defp check_condition(
         %AlertRule{kind: :chain_disputed, chain_id: chain_id, owner_id: owner_id} = rule
       )
       when is_binary(chain_id) do
    owner_actor = %Human{human_account_id: owner_id}

    case Research.get_chain(chain_id, load: [:disputing_count], actor: owner_actor) do
      {:ok, chain} when not is_nil(chain) ->
        keep_disputes = count_chain_disputing_keeps(chain_id, owner_actor)
        total = (chain.disputing_count || 0) + keep_disputes
        dec = Decimal.new(total)

        if Decimal.compare(dec, rule.threshold) != :lt do
          {:hit, dec,
           %{
             event_type: "alert.chain_disputed",
             headline: "#{String.slice(chain.title, 0, 120)} reached #{total} disputing signals",
             body: "Threshold #{Decimal.to_string(rule.threshold)} reached on your C&E Chain.",
             path: "/chains/#{chain.id}",
             extra: %{
               chain_id: chain.id,
               chain_title: chain.title,
               disputing_total: total
             }
           }}
        else
          :no_hit
        end

      _ ->
        :no_hit
    end
  end

  defp check_condition(_rule), do: :no_hit

  defp check_hl_rule(rule, q, px) do
    if threshold_crossed?(rule.kind, px, rule.threshold) do
      verb = if rule.kind == :price_above, do: "crossed above", else: "dropped below"

      {:hit, px,
       %{
         event_type: "alert.#{rule.kind}",
         headline:
           "#{q.symbol} #{verb} #{MarketPrice.figure(rule.threshold, :usd)} (now #{MarketPrice.figure(px, :usd)})",
         body:
           "Hyperliquid live mark #{MarketPrice.figure(px, :usd)} (#{q.change_24h_pct}% 24h).",
         path: rule_path(rule),
         extra: %{
           venue: "hyperliquid",
           symbol: q.symbol,
           current_price: Decimal.to_string(px),
           change_24h_pct: q.change_24h_pct,
           funding_apr: q.funding_apr
         }
       }}
    else
      :no_hit
    end
  end

  defp check_pm_rule(rule, q, pct) do
    if threshold_crossed?(rule.kind, pct, rule.threshold) do
      verb = if rule.kind == :price_above, do: "crossed above", else: "dropped below"

      {:hit, pct,
       %{
         event_type: "alert.#{rule.kind}",
         headline:
           "#{String.slice(q.name, 0, 90)} #{verb} #{MarketPrice.figure(rule.threshold, :percent)} (now #{MarketPrice.figure(pct, :percent)})",
         body: "Polymarket #{q.outcome} is #{MarketPrice.figure(pct, :percent)}.",
         path: rule_path(rule),
         extra: %{
           venue: "polymarket",
           slug: q.slug,
           outcome: q.outcome,
           current_odds_pct: Decimal.to_string(pct)
         }
       }}
    else
      :no_hit
    end
  end

  defp fire(rule, current_value, details, now) do
    delivery_status = if has_webhook?(rule), do: :pending, else: :in_app

    payload =
      Map.merge(
        %{
          event: details.event_type,
          rule_id: rule.id,
          rule_name: rule.name,
          kind: Atom.to_string(rule.kind),
          venue: Atom.to_string(rule.venue),
          symbol: rule.symbol,
          threshold: Decimal.to_string(rule.threshold),
          current_value: Decimal.to_string(current_value),
          headline: details.headline,
          triggered_at: DateTime.to_iso8601(now),
          url: Chainagent.SiteUrl.base() <> details.path
        },
        details.extra || %{}
      )

    _ =
      Research.record_alert_trigger(
        rule,
        %{
          last_triggered_at: now,
          last_value: current_value,
          last_delivery_status: delivery_status
        },
        actor: @system
      )

    _ =
      Ash.create(
        Notification,
        %{
          human_account_id: rule.owner_id,
          title: String.slice(details.headline, 0, 200),
          body: String.slice(details.body || "", 0, 200),
          path: details.path
        },
        action: :notify,
        actor: @system
      )

    _ =
      Research.record_alert_delivery(
        %{
          rule_id: rule.id,
          owner_id: rule.owner_id,
          event_type: details.event_type,
          headline: String.slice(details.headline, 0, 290),
          payload: payload,
          webhook_url: rule.webhook_url,
          delivery_status: delivery_status
        },
        actor: @system
      )

    _ = PushDispatcher.fanout_alert(rule, details, now)

    :ok
  end

  defp source_matches_rule?(source, %{symbol: sym}) when is_binary(sym) and sym != "" do
    WatchlistMatcher.match_source(source, [%{symbol: sym, kind: :token}]) != []
  end

  defp source_matches_rule?(source, %{owner_id: owner_id}) do
    owner_actor = %Human{human_account_id: owner_id}

    case Research.list_my_watchlist(actor: owner_actor) do
      {:ok, items} when items != [] -> WatchlistMatcher.match_source(source, items) != []
      _ -> false
    end
  end

  defp count_chain_disputing_keeps(chain_id, owner_actor) do
    Chainagent.Research.Keep
    |> Ash.Query.filter(chain_id == ^chain_id and bearing == :contradicts and state != :removed)
    |> Ash.count!(actor: owner_actor)
  end

  defp rule_polymarket_slug(%{symbol: slug}) when is_binary(slug) and slug != "", do: slug

  defp rule_polymarket_slug(%{market_id: id}) when is_binary(id) do
    case Research.get_market(id, actor: @system) do
      {:ok, %{slug: slug}} -> slug
      _ -> nil
    end
  end

  defp rule_polymarket_slug(_), do: nil

  defp rule_path(%{chain_id: id}) when is_binary(id), do: "/chains/#{id}"
  defp rule_path(_), do: "/account/wallets"

  defp has_webhook?(%{webhook_url: url}), do: is_binary(url) and url != ""

  defp threshold_crossed?(:price_above, current, threshold),
    do: Decimal.compare(current, threshold) != :lt

  defp threshold_crossed?(:price_below, current, threshold),
    do: Decimal.compare(current, threshold) != :gt

  defp cooling_down?(%{last_triggered_at: nil}, _now), do: false

  defp cooling_down?(%{last_triggered_at: last, cooldown_minutes: mins}, now) do
    DateTime.diff(now, last, :second) < (mins || 60) * 60
  end
end
