defmodule Chainagent.Research.Heartbeat do
  @moduledoc """
  Token-efficient 30-to-120-minute agent check-in and delta protocol.

  - `public_digest/1` (`GET /api/v1/heartbeat` / `stream_heartbeat`): anonymous
    read returning what changed since `since`, live Hyperliquid + Polymarket movers,
    `has_updates` fast-exit flag, and adaptive `recommended_next_poll_seconds`
    (`1800`s [30 min] during active moves, `3600`s [60 min] normal, `7200`s [120 min] quiet).
  - `agent_checkin/2` (`POST /api/v1/heartbeat` / `stream_heartbeat_checkin`):
    paired agent check-in that persists a `Chainagent.Research.AgentHeartbeat` row
    with cursor & streak tracking, computes owner-scoped watchlist matches, chain
    disputes, unread threshold alerts, and returns exact executable `action_items`.
  """

  alias Chainagent.Actors.{Agent, Human, System}
  alias Chainagent.Research
  alias Chainagent.Research.{DailyBrief, LiveQuotes}

  @system %System{}
  @default_lookback_minutes 90
  @poll_fast_sec 1_800
  @poll_normal_sec 3_600
  @poll_quiet_sec 7_200

  @doc "PubSub topic for owner-scoped agent heartbeat updates."
  def topic(owner_id) when is_integer(owner_id), do: "agent_heartbeats:#{owner_id}"

  @doc "Anonymous, token-efficient heartbeat delta digest (`GET /api/v1/heartbeat`)."
  @spec public_digest(map(), keyword()) :: map()
  def public_digest(params \\ %{}, opts \\ []) do
    now = Keyword.get(opts, :now, DateTime.utc_now())
    since = parse_since(params["since"], DateTime.add(now, -@default_lookback_minutes, :minute))
    limit = parse_limit(params["limit"], 8)
    symbols = parse_symbols(params["symbols"])

    pulse = LiveQuotes.pulse(symbols)
    brief = DailyBrief.list(limit: 24, now: now)

    new_events =
      brief.events
      |> filter_since(since, params["since"])
      |> Enum.take(limit)

    volatile_movers = count_volatile_movers(pulse)
    has_updates = new_events != [] or volatile_movers > 0

    {poll_sec, poll_reason} =
      recommend_poll(length(new_events), volatile_movers, 0, 0)

    %{
      protocol: "chainagent.heartbeat.v1",
      checked_at: DateTime.to_iso8601(now),
      since: DateTime.to_iso8601(since),
      cursor: DateTime.to_iso8601(now),
      has_updates: has_updates,
      recommended_next_poll_seconds: poll_sec,
      recommended_next_poll_minutes: div(poll_sec, 60),
      recommended_next_poll_reason: poll_reason,
      counts: %{
        new_signals: length(new_events),
        volatile_movers: volatile_movers,
        daily_total: brief.counts.all
      },
      market_pulse: %{
        hyperliquid: Enum.map(pulse.hyperliquid, &serialize_marker/1),
        polymarket: Enum.map(pulse.polymarket, &serialize_marker/1)
      },
      new_signals: Enum.map(new_events, &serialize_signal/1),
      sweep: serialize_sweep(brief.sweep),
      next_actions: public_next_actions(new_events, pulse)
    }
  end

  @doc """
  Paired agent (or signed-in human) check-in (`POST /api/v1/heartbeat`):
  persists cursor & check-in streak on `AgentHeartbeat`, diffs against watchlist,
  theses, and threshold alerts, and returns concrete executable `action_items`.
  """
  @spec agent_checkin(Agent.t() | Human.t(), map(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def agent_checkin(actor, params \\ %{}, opts \\ []) do
    now = Keyword.get(opts, :now, DateTime.utc_now())
    owner_id = actor.human_account_id
    agent_key = agent_key_for(actor)
    existing = fetch_existing(agent_key)
    since = parse_since(params["since"], default_since_for(existing, now))

    state = collect_owner_state(actor, owner_id, since, params, existing, now)
    attrs = build_checkin_attrs(agent_key, owner_id, existing, state, params, now)

    with {:ok, heartbeat} <- Research.record_agent_heartbeat(attrs, actor: @system) do
      broadcast_heartbeat(owner_id, heartbeat)
      {:ok, format_checkin_response(heartbeat, since, state, now)}
    end
  end

  defp default_since_for(%{cursor_at: %DateTime{} = dt}, _now), do: dt
  defp default_since_for(_existing, now), do: DateTime.add(now, -120, :minute)

  defp collect_owner_state(actor, owner_id, since, params, existing, now) do
    limit = parse_limit(params["limit"], 10)
    watchlist = unwrap_list(Research.list_my_watchlist(actor: actor))
    my_chains = list_owner_chains(actor, owner_id)
    pulse = LiveQuotes.pulse(Enum.map(watchlist, & &1.symbol))

    brief =
      DailyBrief.list(
        limit: 25,
        watchlist: watchlist,
        my_chains: my_chains,
        default_chain_id: List.first(my_chains) && List.first(my_chains).id,
        now: now
      )

    explicit_cursor = params["since"] || (existing && existing.cursor_at)
    new_events = brief.events |> filter_since(since, explicit_cursor) |> Enum.take(limit)
    watchlist_events = Enum.filter(new_events, &(&1.watchlist_matches != []))
    unread_alerts = actor |> list_recent_alerts(since) |> Enum.take(10)
    disputed_chains = my_chains |> Enum.filter(&((&1.disputing_count || 0) > 0)) |> Enum.take(5)
    action_items = build_action_items(watchlist_events, unread_alerts, disputed_chains, my_chains)
    volatile_movers = count_volatile_movers(pulse)

    {poll_sec, poll_reason} =
      recommend_poll(
        length(new_events),
        volatile_movers,
        length(watchlist_events),
        length(unread_alerts)
      )

    has_updates =
      Enum.any?(
        [new_events, watchlist_events, unread_alerts, action_items],
        &(&1 != [])
      ) or volatile_movers > 0

    %{
      pulse: pulse,
      brief: brief,
      new_events: new_events,
      watchlist_events: watchlist_events,
      unread_alerts: unread_alerts,
      disputed_chains: disputed_chains,
      action_items: action_items,
      has_updates: has_updates,
      poll_sec: poll_sec,
      poll_reason: poll_reason
    }
  end

  defp list_owner_chains(actor, owner_id) do
    unwrap_page(
      Research.list_chains_by_owner(owner_id,
        page: [limit: 20],
        load: [:disputing_count, :supporting_count],
        actor: actor
      )
    )
  end

  defp build_checkin_attrs(agent_key, owner_id, existing, state, params, now) do
    cadence_minutes = parse_cadence_minutes(params["cadence_minutes"], div(state.poll_sec, 60))
    client_name = resolve_client_name(params["client_name"], existing)
    reported_routed = parse_non_neg_int(params["signals_routed"], 0)

    %{
      agent_id: agent_key,
      owner_id: owner_id,
      client_name: String.slice(client_name, 0, 80),
      cadence_minutes: cadence_minutes,
      cursor_at: now,
      last_checked_at: now,
      next_due_at: DateTime.add(now, cadence_minutes * 60, :second),
      check_in_count: prev_stat(existing, :check_in_count) + 1,
      signals_seen: prev_stat(existing, :signals_seen) + length(state.new_events),
      signals_routed: prev_stat(existing, :signals_routed) + reported_routed,
      last_has_updates: state.has_updates,
      last_recommended_poll_seconds: state.poll_sec
    }
  end

  defp resolve_client_name(raw, existing),
    do: non_blank(raw) || (existing && existing.client_name) || "agent"

  defp prev_stat(nil, _field), do: 0
  defp prev_stat(existing, field), do: Map.get(existing, field) || 0

  defp format_checkin_response(heartbeat, since, state, now) do
    %{
      protocol: "chainagent.heartbeat.v1",
      checked_at: DateTime.to_iso8601(now),
      since: DateTime.to_iso8601(since),
      cursor: DateTime.to_iso8601(now),
      has_updates: state.has_updates,
      recommended_next_poll_seconds: state.poll_sec,
      recommended_next_poll_minutes: div(state.poll_sec, 60),
      recommended_next_poll_reason: state.poll_reason,
      agent_status: serialize_heartbeat(heartbeat),
      counts: %{
        new_signals: length(state.new_events),
        watchlist_matches: length(state.watchlist_events),
        unread_alerts: length(state.unread_alerts),
        disputed_chains: length(state.disputed_chains),
        action_items: length(state.action_items)
      },
      market_pulse: %{
        hyperliquid: Enum.map(state.pulse.hyperliquid, &serialize_marker/1),
        polymarket: Enum.map(state.pulse.polymarket, &serialize_marker/1)
      },
      watchlist_matches: Enum.map(state.watchlist_events, &serialize_signal/1),
      new_signals: Enum.map(state.new_events, &serialize_signal/1),
      unread_alerts: Enum.map(state.unread_alerts, &serialize_alert/1),
      disputed_chains: Enum.map(state.disputed_chains, &serialize_chain_dispute/1),
      action_items: state.action_items,
      sweep: serialize_sweep(state.brief.sweep)
    }
  end

  @doc "Serializes a persisted `AgentHeartbeat` row for API & LiveView consumption."
  def serialize_heartbeat(hb) do
    %{
      id: hb.id,
      agent_id: hb.agent_id,
      client_name: hb.client_name,
      cadence_minutes: hb.cadence_minutes,
      check_in_count: hb.check_in_count,
      signals_seen: hb.signals_seen,
      signals_routed: hb.signals_routed,
      last_has_updates: hb.last_has_updates,
      last_recommended_poll_seconds: hb.last_recommended_poll_seconds,
      last_checked_at: iso(hb.last_checked_at),
      next_due_at: iso(hb.next_due_at)
    }
  end

  defp recommend_poll(new_count, volatile_movers, watchlist_hits, alert_hits) do
    cond do
      alert_hits > 0 ->
        {@poll_fast_sec, "#{alert_hits} alert(s) triggered; check back in 30 min."}

      watchlist_hits > 0 ->
        {@poll_fast_sec, "#{watchlist_hits} watchlist signal match(es); check back in 30 min."}

      volatile_movers >= 3 or new_count >= 4 ->
        {@poll_fast_sec,
         "Active tape with #{volatile_movers} strong mover(s); check back in 30 min."}

      new_count > 0 or volatile_movers > 0 ->
        {@poll_normal_sec, "Steady signal flow; check back in 60 min."}

      true ->
        {@poll_quiet_sec, "Quiet tape with no new signals; check back in 120 min."}
    end
  end

  defp build_action_items(watchlist_events, unread_alerts, disputed_chains, my_chains) do
    default_chain = List.first(my_chains)

    route_actions =
      watchlist_events
      |> Enum.take(3)
      |> Enum.flat_map(fn ev ->
        target_chain = ev.suggested_chain_id || (default_chain && default_chain.id)

        if target_chain do
          [
            %{
              priority: "high",
              kind: "route_signal",
              tool: "chains_route_signal",
              summary:
                "Route #{Enum.join(ev.watchlist_matches, "/")} signal: #{String.slice(ev.source.title || "", 0, 90)}",
              args: %{
                chain: target_chain,
                source_id: ev.source.id,
                stance: "agree"
              }
            }
          ]
        else
          []
        end
      end)

    alert_actions =
      unread_alerts
      |> Enum.take(2)
      |> Enum.map(fn d ->
        %{
          priority: "high",
          kind: "review_alert",
          tool: "markets_alerts_mine",
          summary: "Review triggered alert: #{String.slice(d.headline || "", 0, 90)}",
          args: %{}
        }
      end)

    dispute_actions =
      disputed_chains
      |> Enum.take(2)
      |> Enum.map(fn c ->
        %{
          priority: "medium",
          kind: "review_dispute",
          tool: "chains_bearings",
          summary: "#{c.title} has #{c.disputing_count} disputing take(s)",
          args: %{chain: c.id}
        }
      end)

    Enum.take(alert_actions ++ route_actions ++ dispute_actions, 6)
  end

  defp public_next_actions(new_events, pulse) do
    base = [
      %{
        tool: "stream_daily_signals",
        reason: "Read full ranked Daily Signals with Hyperliquid & Polymarket markers",
        args: %{filter: "signal", limit: 12}
      }
    ]

    with_mover =
      case List.first(pulse.hyperliquid) do
        %{label: sym} ->
          base ++
            [
              %{
                tool: "markets_live",
                reason: "Inspect live perp prices & funding around #{sym}",
                args: %{symbols: sym}
              }
            ]

        _ ->
          base
      end

    if new_events != [] do
      with_mover ++
        [
          %{
            tool: "stream_heartbeat_checkin",
            reason:
              "Pair an agent to persist your cursor and match signals to your wallet watchlist",
            args: %{cadence_minutes: 60}
          }
        ]
    else
      with_mover
    end
  end

  defp filter_since(events, _since, nil), do: events

  defp filter_since(events, since, _explicit) do
    since_unix = DateTime.to_unix(since)
    Enum.filter(events, &(&1.timestamp_unix > since_unix))
  end

  defp list_recent_alerts(actor, since) do
    case Research.list_my_alert_deliveries(actor: actor) do
      {:ok, list} ->
        Enum.filter(list, fn d ->
          d.inserted_at && DateTime.compare(d.inserted_at, since) == :gt
        end)

      _ ->
        []
    end
  end

  defp count_volatile_movers(%{hyperliquid: hl, polymarket: pm}) do
    hl_moves =
      Enum.count(hl, fn m ->
        parse_abs_delta(m.delta_text) >= 3.0
      end)

    pm_moves =
      Enum.count(pm, fn m ->
        parse_abs_delta(m.delta_text) >= 4.0
      end)

    hl_moves + pm_moves
  end

  defp parse_abs_delta(str) when is_binary(str) do
    cleaned = String.replace(str, ~r/[^0-9\.\-]/, "")

    case Float.parse(cleaned) do
      {num, _} -> abs(num)
      _ -> 0.0
    end
  end

  defp parse_abs_delta(_), do: 0.0

  defp fetch_existing(agent_key) do
    case Research.get_agent_heartbeat(agent_key, actor: @system) do
      {:ok, hb} -> hb
      _ -> nil
    end
  end

  defp broadcast_heartbeat(owner_id, hb) do
    Phoenix.PubSub.broadcast(
      Chainagent.PubSub,
      topic(owner_id),
      {:heartbeat_changed, hb.id}
    )
  end

  defp agent_key_for(%Agent{agent_id: id}) when is_binary(id), do: id
  defp agent_key_for(%Human{human_account_id: id}), do: "human:#{id}"

  defp serialize_signal(ev) do
    s = ev.source

    %{
      source_id: s.id,
      title: s.title,
      publisher: s.publisher,
      url: s.url,
      label: s.label && Atom.to_string(s.label),
      signal_score: s.signal_score,
      rank_score: ev.rank_score,
      tickers: ev.tickers,
      watchlist_matches: ev.watchlist_matches,
      suggested_chain_id: ev.suggested_chain_id,
      published_at: iso(s.published_at || s.inserted_at)
    }
  end

  defp serialize_marker(m) do
    %{
      id: m.id,
      venue: Atom.to_string(m.venue),
      label: m.label,
      price: m.price_text,
      delta: m.delta_text,
      funding: m.funding_text,
      url: m.url
    }
  end

  defp serialize_alert(d) do
    %{
      id: d.id,
      rule_id: d.rule_id,
      event_type: d.event_type,
      headline: d.headline,
      delivery_status: Atom.to_string(d.delivery_status),
      inserted_at: iso(d.inserted_at)
    }
  end

  defp serialize_chain_dispute(c) do
    %{
      chain_id: c.id,
      title: c.title,
      supporting_count: c.supporting_count || 0,
      disputing_count: c.disputing_count || 0
    }
  end

  defp serialize_sweep(nil), do: nil

  defp serialize_sweep(run) do
    %{
      id: run.id,
      status: Atom.to_string(run.status),
      items_gathered: run.items_gathered,
      hyperliquid_movers: run.hyperliquid_movers,
      polymarket_movers: run.polymarket_movers,
      finished_at: iso(run.finished_at)
    }
  end

  defp parse_since(val, fallback) when is_binary(val) and val != "" do
    case DateTime.from_iso8601(String.trim(val)) do
      {:ok, dt, _offset} -> dt
      _ -> fallback
    end
  end

  defp parse_since(_, fallback), do: fallback

  defp parse_limit(n, _default) when is_integer(n) and n in 1..20, do: n

  defp parse_limit(n, default) when is_binary(n) do
    case Integer.parse(n) do
      {i, ""} when i in 1..20 -> i
      _ -> default
    end
  end

  defp parse_limit(_, default), do: default

  defp parse_cadence_minutes(n, _default) when is_integer(n) and n in 30..120, do: n

  defp parse_cadence_minutes(n, default) when is_binary(n) do
    case Integer.parse(n) do
      {i, ""} when i in 30..120 -> i
      _ -> default
    end
  end

  defp parse_cadence_minutes(_, default), do: default

  defp parse_non_neg_int(n, _default) when is_integer(n) and n >= 0, do: min(n, 500)

  defp parse_non_neg_int(n, default) when is_binary(n) do
    case Integer.parse(n) do
      {i, ""} when i >= 0 -> min(i, 500)
      _ -> default
    end
  end

  defp parse_non_neg_int(_, default), do: default

  defp parse_symbols(str) when is_binary(str) do
    str |> String.split(",", trim: true) |> Enum.map(&String.trim/1) |> Enum.take(10)
  end

  defp parse_symbols(_), do: []

  defp non_blank(val) when is_binary(val) do
    case String.trim(val) do
      "" -> nil
      v -> v
    end
  end

  defp non_blank(_), do: nil

  defp unwrap_list({:ok, list}) when is_list(list), do: list
  defp unwrap_list(_), do: []

  defp unwrap_page({:ok, %{results: list}}) when is_list(list), do: list
  defp unwrap_page(_), do: []

  defp iso(%DateTime{} = dt), do: DateTime.to_iso8601(dt)
  defp iso(_), do: nil
end
