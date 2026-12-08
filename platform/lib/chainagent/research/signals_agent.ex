defmodule Chainagent.Research.SignalsAgent do
  @moduledoc """
  Shared agent operations for Daily Signals, Live Hyperliquid/Polymarket Quotes,
  Signal-to-Thesis Routing, Wallet Watchlist, and Threshold Alerts/Webhooks.

  Drives HTTP (`ChainagentWeb.SignalsController`), hosted MCP (`/mcp` and public
  `/mcp/research`), WebMCP browser tools, and `regents-cli` identically.
  """

  alias Chainagent.{Accounts, Agents, Research}
  alias Chainagent.Actors.{Agent, Human, System}
  alias Chainagent.Agents.{Operation, ToolRefused}

  alias Chainagent.Research.{
    DailyBrief,
    Heartbeat,
    LiveQuotes,
    MarketPrice,
    PushDispatcher,
    SignalRouter,
    WalletSync
  }

  alias ChainagentWeb.{FormErrors, Plugs.AgentWallet}

  @public_ops ~w(stream_daily_signals markets_live stream_heartbeat)a
  @system %System{}

  @doc "Ash action runner entry point used by `Chainagent.Research.SignalTool`."
  def run_tool(%{action: %{name: name}}, %{actor: %Agent{pairing: pairing} = actor})
      when name not in @public_ops and pairing != :active do
    code = AgentWallet.not_person_code(actor)
    {_status, message, hint} = Map.fetch!(AgentWallet.not_person_refusals(), code)
    {:error, ToolRefused.exception(error: %{code: code, message: message, hint: hint})}
  end

  def run_tool(%{action: %{name: name}, arguments: args}, %{actor: actor}) do
    params = Map.new(args, fn {k, v} -> {Atom.to_string(k), wire(v)} end)

    case run(name, params, actor) do
      {:ok, _status, body} -> {:ok, body}
      {:error, _status, %{error: err}} -> {:error, ToolRefused.exception(error: err)}
    end
  end

  @doc "Runs one named operation with string-keyed params and an actor (or nil for public reads)."
  @spec run(atom(), map(), map() | nil) :: {:ok, integer(), map()} | {:error, integer(), map()}
  def run(:stream_daily_signals, params, _actor) do
    filter = normalize_filter(params["filter"])
    q = params["q"] || ""
    limit = parse_limit(params["limit"], 24)
    brief = DailyBrief.list(filter: filter, q: q, limit: limit)

    {:ok, 200,
     %{
       events: Enum.map(brief.events, &serialize_daily_event/1),
       counts: brief.counts,
       sweep: serialize_sweep(brief.sweep)
     }}
  end

  def run(:markets_live, params, _actor) do
    symbols = parse_symbols(params["symbols"])
    pulse = LiveQuotes.pulse(symbols)

    {:ok, 200,
     %{
       hyperliquid: Enum.map(pulse.hyperliquid, &serialize_marker/1),
       polymarket: Enum.map(pulse.polymarket, &serialize_marker/1)
     }}
  end

  def run(:stream_heartbeat, params, _actor) do
    {:ok, 200, Heartbeat.public_digest(params)}
  end

  def run(op, params, actor) do
    with {:ok, authed} <- require_paired_or_human(actor) do
      run_authed(op, params, authed)
    end
  end

  defp run_authed(:chains_route_signal, params, actor) do
    with {:ok, op_id} <- require_uuid(params["operation_id"], "operation_id"),
         {:ok, chain_id} <- require_uuid(params["chain"], "chain"),
         {:ok, source_id} <- require_uuid(params["source_id"], "source_id"),
         {:ok, stance} <- require_stance(params["stance"]) do
      reason = non_blank(params["reason"]) || "Routed by agent from Daily Signals"
      fp = %{chain: chain_id, source: source_id, stance: stance}

      run_idempotent(actor, "chains_route_signal", op_id, fp, fn ->
        do_route_signal(actor, chain_id, source_id, stance, reason)
      end)
    end
  end

  defp run_authed(:lake_watchlist_mine, params, actor) do
    sync_summary =
      if params["sync_wallet"] in [true, "true"] do
        sync_actor_wallets(actor)
      end

    case Research.list_my_watchlist(actor: actor) do
      {:ok, items} ->
        body = %{items: Enum.map(items, &serialize_watchlist_item/1)}
        body = if sync_summary, do: Map.put(body, :wallet_sync, sync_summary), else: body
        {:ok, 200, body}

      {:error, _} ->
        refusal(500, "watchlist_unavailable", "Could not read your person's watchlist.")
    end
  end

  defp run_authed(:lake_watchlist_add, params, actor) do
    with {:ok, op_id} <- require_uuid(params["operation_id"], "operation_id"),
         {:ok, symbol} <- require_non_empty(params["symbol"], "symbol") do
      kind = parse_watch_kind(params["kind"])
      note = non_blank(params["note"])
      attrs = %{symbol: symbol, kind: kind, source: :manual, note: note}

      run_idempotent(actor, "lake_watchlist_add", op_id, %{symbol: symbol, kind: kind}, fn ->
        do_add_watchlist(actor, attrs)
      end)
    end
  end

  defp run_authed(:markets_alerts_mine, _params, actor) do
    rules =
      case Research.list_my_alert_rules(actor: actor) do
        {:ok, list} -> Enum.map(list, &serialize_alert_rule/1)
        _ -> []
      end

    deliveries =
      case Research.list_my_alert_deliveries(actor: actor) do
        {:ok, list} -> Enum.map(list, &serialize_alert_delivery/1)
        _ -> []
      end

    {:ok, 200, %{rules: rules, deliveries: deliveries}}
  end

  defp run_authed(:markets_alerts_create, params, actor) do
    with {:ok, op_id} <- require_uuid(params["operation_id"], "operation_id"),
         {:ok, attrs} <- parse_alert_attrs(params) do
      fp = Map.take(attrs, [:name, :kind, :symbol, :chain_id])

      run_idempotent(actor, "markets_alerts_create", op_id, fp, fn ->
        do_create_alert(actor, attrs)
      end)
    end
  end

  defp run_authed(:stream_heartbeat_checkin, params, actor) do
    case Heartbeat.agent_checkin(actor, params) do
      {:ok, digest} ->
        {:ok, 200, digest}

      {:error, _err} ->
        refusal(500, "heartbeat_unavailable", "Could not record agent heartbeat check-in.")
    end
  end

  defp run_authed(:markets_push_mine, _params, actor) do
    subs =
      case Research.list_my_push_subscriptions(actor: actor) do
        {:ok, list} -> Enum.map(list, &serialize_push_subscription/1)
        _ -> []
      end

    dispatches =
      case Research.list_my_push_dispatches(actor: actor) do
        {:ok, list} -> Enum.map(list, &serialize_push_dispatch/1)
        _ -> []
      end

    {:ok, 200, %{subscriptions: subs, dispatches: dispatches}}
  end

  defp run_authed(:markets_push_subscribe, params, actor) do
    with {:ok, op_id} <- require_uuid(params["operation_id"], "operation_id"),
         {:ok, channel} <- require_push_channel(params["channel"]),
         {:ok, dest} <- require_non_empty(params["destination"], "destination") do
      fp = %{channel: channel, destination: dest, cadence: params["cadence"] || "breaking"}

      run_idempotent(actor, "markets_push_subscribe", op_id, fp, fn ->
        do_push_subscribe(actor, params)
      end)
    end
  end

  defp do_push_subscribe(actor, params) do
    case PushDispatcher.subscribe(params, actor) do
      {:ok, %{subscription: sub, dispatch: dispatch}} ->
        {:ok, 201,
         %{
           outcome: "accepted",
           subscription: serialize_push_subscription(sub),
           welcome_dispatch: serialize_push_dispatch(dispatch)
         }}

      {:error, :rate_limited} ->
        refusal(429, "rate_limited", "Too many push channel signups. Try again later.")

      {:error, :already_claimed} ->
        refusal(409, "destination_claimed", "That push destination belongs to another account.")

      {:error, msg} when is_binary(msg) ->
        refusal(422, "invalid_push", msg)

      {:error, _err} ->
        refusal(422, "invalid_push", "Push subscription was refused.")
    end
  end

  defp do_route_signal(actor, chain_id, source_id, stance, reason) do
    case SignalRouter.route(actor, chain_id, source_id, stance, reason: reason) do
      {:ok, %{chain: chain, keep: keep, bearing: bearing}} ->
        {:ok, 201,
         %{
           outcome: "accepted",
           chain_id: chain.id,
           source_id: source_id,
           keep_id: keep.id,
           node_id: keep.node_id,
           bearing: Atom.to_string(bearing)
         }}

      {:error, :chain_not_found} ->
        refusal(404, "chain_not_found", "No C&E Chain with that id belongs to your person.")

      {:error, _other} ->
        refusal(422, "invalid_signal", "Could not route that signal onto the C&E Chain.")
    end
  end

  defp do_add_watchlist(actor, attrs) do
    case Research.add_watchlist_item(attrs, actor: actor) do
      {:ok, item} ->
        {:ok, 201, %{outcome: "accepted", item: serialize_watchlist_item(item)}}

      {:error, err} ->
        refusal(422, "invalid_watchlist", "Watchlist item was refused.", %{
          details: FormErrors.details(err)
        })
    end
  end

  defp do_create_alert(actor, attrs) do
    case Research.create_alert_rule(attrs, actor: actor) do
      {:ok, rule} ->
        {:ok, 201, %{outcome: "accepted", rule: serialize_alert_rule(rule)}}

      {:error, err} ->
        refusal(422, "invalid_alert", "Alert rule was refused.", %{
          details: FormErrors.details(err)
        })
    end
  end

  @doc false
  def input_refusal(_action, error) do
    {:error, _status, body} =
      refusal(422, "invalid_input", "The request holds input this tool does not take.", %{
        details: FormErrors.details(error)
      })

    Jason.encode!(body)
  end

  defp sync_actor_wallets(actor) do
    case Accounts.points_account(actor.human_account_id, actor: @system) do
      {:ok, account} when not is_nil(account) ->
        {:ok, summary} = WalletSync.sync_account(account)
        summary

      _ ->
        %{wallets_checked: 0, discovered_count: 0, synced_count: 0, symbols: []}
    end
  end

  defp run_idempotent(actor, capability, op_id, fp_data, fun) do
    principal = principal_key(actor)
    fp = :crypto.hash(:sha256, :erlang.term_to_binary(fp_data)) |> Base.encode16(case: :lower)

    case Agents.get_operation(principal, capability, op_id, actor: @system) do
      {:ok, nil} ->
        execute_and_record(principal, capability, op_id, fp, fun)

      {:ok, %Operation{fingerprint: ^fp} = op} ->
        {:ok, 200, %{outcome: "duplicate", id: op.result_id}}

      {:ok, _other} ->
        refusal(
          409,
          "idempotency_conflict",
          "This operation_id was already used for another change."
        )

      {:error, _} ->
        execute_and_record(principal, capability, op_id, fp, fun)
    end
  end

  defp execute_and_record(principal, capability, op_id, fp, fun) do
    case fun.() do
      {:ok, status, body} ->
        result_id =
          body[:keep_id] ||
            get_in(body, [:item, :id]) ||
            get_in(body, [:rule, :id]) ||
            get_in(body, [:subscription, :id])

        _ =
          Agents.record_operation(
            %{
              principal: principal,
              capability: capability,
              operation_key: op_id,
              fingerprint: fp,
              result_id: result_id
            },
            actor: @system
          )

        {:ok, status, body}

      other ->
        other
    end
  end

  defp principal_key(%Agent{agent_id: id}), do: id
  defp principal_key(%Human{human_account_id: id}), do: "human:#{id}"

  defp require_paired_or_human(%Human{} = actor), do: {:ok, actor}
  defp require_paired_or_human(%Agent{pairing: :active} = actor), do: {:ok, actor}

  defp require_paired_or_human(%Agent{} = actor) do
    code = AgentWallet.not_person_code(actor)
    {status, message, hint} = Map.fetch!(AgentWallet.not_person_refusals(), code)
    {:error, status, %{error: %{code: code, message: message, hint: hint}}}
  end

  defp require_paired_or_human(_other) do
    refusal(401, "agent_auth_required", "Sign in or sign this request with a paired agent key.")
  end

  defp parse_alert_attrs(params) do
    with {:ok, name} <- require_non_empty(params["name"], "name"),
         {:ok, kind} <- parse_alert_kind(params["kind"]),
         {:ok, threshold} <- parse_decimal(params["threshold"]) do
      venue = parse_alert_venue(params["venue"], kind)

      {:ok,
       %{
         name: name,
         kind: kind,
         venue: venue,
         symbol: non_blank(params["symbol"]),
         chain_id: non_blank(params["chain_id"]),
         threshold: threshold,
         webhook_url: non_blank(params["webhook_url"]),
         signing_secret: non_blank(params["signing_secret"])
       }}
    end
  end

  defp serialize_daily_event(ev) do
    s = ev.source

    %{
      source_id: s.id,
      title: s.title,
      url: s.url,
      publisher: s.publisher,
      summary: s.summary || s.excerpt,
      published_at: iso(s.published_at || s.inserted_at),
      label: s.label && Atom.to_string(s.label),
      hype_score: s.hype_score,
      fact_score: s.fact_score,
      signal_score: s.signal_score,
      suspect_combo: s.suspect_combo,
      rank_score: ev.rank_score,
      tickers: ev.tickers,
      market_mover: ev.market_mover?,
      price_markers: Enum.map(ev.price_markers, &serialize_marker/1)
    }
  end

  defp serialize_sweep(nil), do: nil

  defp serialize_sweep(run) do
    %{
      id: run.id,
      status: Atom.to_string(run.status),
      sources_checked: run.sources_checked,
      items_gathered: run.items_gathered,
      polymarket_movers: run.polymarket_movers,
      hyperliquid_movers: run.hyperliquid_movers,
      alerts_triggered: run.alerts_triggered,
      summary: run.summary,
      finished_at: iso(run.finished_at)
    }
  end

  defp serialize_marker(m) do
    %{
      id: m.id,
      venue: Atom.to_string(m.venue),
      label: m.label,
      price: m.price_text,
      raw_price: m.raw_price && Decimal.to_string(m.raw_price),
      delta: m.delta_text,
      funding: m.funding_text,
      url: m.url
    }
  end

  defp serialize_watchlist_item(item) do
    quote =
      case item.kind do
        k when k in [:token, :perp] -> LiveQuotes.hyperliquid_quote(item.symbol)
        :polymarket -> LiveQuotes.polymarket_quote(item.symbol)
        _ -> nil
      end

    %{
      id: item.id,
      symbol: item.symbol,
      kind: Atom.to_string(item.kind),
      source: Atom.to_string(item.source),
      note: item.note,
      live_price: quote && format_quote_price(quote),
      inserted_at: iso(item.inserted_at)
    }
  end

  defp format_quote_price(%{venue: :hyperliquid, mark_px: px}), do: MarketPrice.figure(px, :usd)
  defp format_quote_price(%{venue: :polymarket, price: p}), do: MarketPrice.figure(p, :percent)

  defp serialize_alert_rule(r) do
    %{
      id: r.id,
      name: r.name,
      kind: Atom.to_string(r.kind),
      venue: Atom.to_string(r.venue),
      symbol: r.symbol,
      chain_id: r.chain_id,
      threshold: Decimal.to_string(r.threshold),
      enabled: r.enabled,
      has_webhook: is_binary(r.webhook_url) and r.webhook_url != "",
      trigger_count: r.trigger_count,
      last_triggered_at: iso(r.last_triggered_at),
      last_delivery_status: r.last_delivery_status && Atom.to_string(r.last_delivery_status)
    }
  end

  defp serialize_alert_delivery(d) do
    %{
      id: d.id,
      rule_id: d.rule_id,
      event_type: d.event_type,
      headline: d.headline,
      delivery_status: Atom.to_string(d.delivery_status),
      http_status: d.http_status,
      delivered_at: iso(d.delivered_at),
      inserted_at: iso(d.inserted_at)
    }
  end

  defp serialize_push_subscription(sub) do
    %{
      id: sub.id,
      channel: Atom.to_string(sub.channel),
      destination_masked: sub.destination_masked,
      cadence: Atom.to_string(sub.cadence),
      topics: sub.topics || [],
      status: Atom.to_string(sub.status),
      sent_count: sub.sent_count,
      last_sent_at: iso(sub.last_sent_at),
      inserted_at: iso(sub.inserted_at)
    }
  end

  defp serialize_push_dispatch(d) do
    %{
      id: d.id,
      subscription_id: d.subscription_id,
      channel: Atom.to_string(d.channel),
      event_type: d.event_type,
      headline: d.headline,
      message_body: d.message_body,
      status: Atom.to_string(d.status),
      http_status: d.http_status,
      sent_at: iso(d.sent_at),
      inserted_at: iso(d.inserted_at)
    }
  end

  defp require_push_channel(ch) when ch in ["sms", "telegram", "webhook"], do: {:ok, ch}

  defp require_push_channel(_),
    do: refusal(422, "invalid_push", "channel must be sms, telegram, or webhook.")

  defp normalize_filter(f) when f in ["all", "signal", "fact", "movers"], do: f
  defp normalize_filter(_), do: "all"

  defp parse_limit(n, _default) when is_integer(n) and n in 1..50, do: n

  defp parse_limit(n, default) when is_binary(n) do
    case Integer.parse(n) do
      {i, ""} when i in 1..50 -> i
      _ -> default
    end
  end

  defp parse_limit(_, default), do: default

  defp parse_symbols(nil), do: []

  defp parse_symbols(str) when is_binary(str) do
    str |> String.split(",", trim: true) |> Enum.map(&String.trim/1) |> Enum.take(10)
  end

  defp parse_symbols(_), do: []

  defp require_uuid(val, field) when is_binary(val) do
    case Ecto.UUID.cast(val) do
      {:ok, uuid} -> {:ok, uuid}
      :error -> refusal(422, "invalid_input", "#{field} must be a valid UUID.")
    end
  end

  defp require_uuid(_val, field), do: refusal(422, "invalid_input", "#{field} is required.")

  defp require_stance(s) when s in ["agree", "disagree"], do: {:ok, s}

  defp require_stance(_),
    do: refusal(422, "invalid_stance", "stance must be agree or disagree.")

  defp require_non_empty(val, field) when is_binary(val) do
    case String.trim(val) do
      "" -> refusal(422, "invalid_input", "#{field} is required.")
      clean -> {:ok, clean}
    end
  end

  defp require_non_empty(_, field), do: refusal(422, "invalid_input", "#{field} is required.")

  defp parse_watch_kind("perp"), do: :perp
  defp parse_watch_kind("polymarket"), do: :polymarket
  defp parse_watch_kind("keyword"), do: :keyword
  defp parse_watch_kind(_), do: :token

  defp parse_alert_kind("price_above"), do: {:ok, :price_above}
  defp parse_alert_kind("price_below"), do: {:ok, :price_below}
  defp parse_alert_kind("chain_disputed"), do: {:ok, :chain_disputed}
  defp parse_alert_kind("watchlist_signal"), do: {:ok, :watchlist_signal}

  defp parse_alert_kind(_),
    do:
      refusal(
        422,
        "invalid_alert",
        "kind must be price_above, price_below, chain_disputed, or watchlist_signal."
      )

  defp parse_alert_venue("polymarket", _), do: :polymarket
  defp parse_alert_venue("hyperliquid", _), do: :hyperliquid
  defp parse_alert_venue("chain", _), do: :chain
  defp parse_alert_venue("lake", _), do: :lake
  defp parse_alert_venue(_, :chain_disputed), do: :chain
  defp parse_alert_venue(_, :watchlist_signal), do: :lake
  defp parse_alert_venue(_, _), do: :hyperliquid

  defp parse_decimal(val) when is_binary(val) do
    case Decimal.parse(String.trim(val)) do
      {dec, ""} -> {:ok, dec}
      _ -> refusal(422, "invalid_alert", "threshold must be a decimal number string.")
    end
  end

  defp parse_decimal(val) when is_number(val), do: {:ok, Decimal.from_float(val * 1.0)}
  defp parse_decimal(_), do: refusal(422, "invalid_alert", "threshold is required.")

  defp non_blank(val) when is_binary(val) do
    case String.trim(val) do
      "" -> nil
      v -> v
    end
  end

  defp non_blank(_), do: nil

  defp iso(%DateTime{} = dt), do: DateTime.to_iso8601(dt)
  defp iso(_), do: nil

  defp wire(val) when is_atom(val) and val not in [nil, true, false], do: Atom.to_string(val)
  defp wire(val), do: val

  defp refusal(status, code, message, extra \\ %{}) do
    hint = "Read /capabilities.json and /openapi.json for the exact inputs."
    {:error, status, %{error: Map.merge(%{code: code, message: message, hint: hint}, extra)}}
  end
end
