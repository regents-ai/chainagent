defmodule Chainagent.Research.PushDispatcher do
  @moduledoc """
  Supertake-style outbound push subscription and fan-out engine for SMS text
  messages, Telegram chats, and signed HTTPS agent webhooks.

  Handles:
  - Frictionless subscription creation (both anonymous homepage capture and
    signed-in human / paired-agent subscriptions) with rate limiting.
  - Live welcome & test push composition backed by real Hyperliquid, Polymarket,
    and Daily Signals data.
  - Double opt-in verification (`verify/2`) and one-click unsubscribe
    (`unsubscribe_by_token/1`).
  - Automatic fan-out from `DailySweep`, `AlertEvaluator`, and periodic
    `PushDigest` jobs, plus real-time PubSub push frames for connected SSE agents
    on `GET /api/v1/feed`.
  """

  alias Chainagent.Actors.System
  alias Chainagent.{Limits, Research}
  alias Chainagent.Research.{DailyBrief, LiveQuotes, PushSubscription}

  @system %System{}
  @signals_topic "research:signals"
  @breaking_cooldown_sec 1_800
  @two_hour_cooldown_sec 6_900
  @daily_cooldown_sec 82_800

  @doc "PubSub topic broadcast whenever a durable DailySweep completes."
  def signals_topic, do: @signals_topic

  @doc "Owner-scoped PubSub topic broadcast whenever a threshold alert triggers."
  def alerts_topic(owner_id) when is_integer(owner_id), do: "research:alerts:#{owner_id}"

  @doc """
  Subscribes an SMS number, Telegram chat, or HTTPS webhook to Chainagent signal
  pushes and immediately generates a real live welcome/signal push.
  """
  @spec subscribe(map(), map() | nil, keyword()) :: {:ok, map()} | {:error, term()}
  def subscribe(params, actor \\ nil, opts \\ []) do
    input = normalize_params(params)
    rate_key = opts[:rate_key] || rate_key_for(actor)

    with :ok <- check_rate_limit(rate_key, opts[:skip_rate_limit]),
         {:ok, parsed} <- parse_subscribe_input(input),
         owner_id <- owner_id_for(actor),
         {:ok, sub} <- upsert_subscription(owner_id, parsed),
         {:ok, dispatch} <- dispatch_welcome(sub) do
      {:ok, build_subscribe_result(sub, dispatch)}
    end
  end

  defp normalize_params(params) when is_map(params) do
    Map.new(params, fn {k, v} -> {to_string(k), v} end)
  end

  defp parse_subscribe_input(input) do
    with {:ok, channel} <- parse_channel(input["channel"]),
         {:ok, clean_dest} <-
           PushSubscription.normalize_and_validate(channel, input["destination"] || "") do
      {:ok,
       %{
         channel: channel,
         destination: clean_dest,
         cadence: parse_cadence(input["cadence"]),
         topics: PushSubscription.normalize_topics(input["topics"]),
         secret: non_blank(input["signing_secret"])
       }}
    end
  end

  defp build_subscribe_result(sub, dispatch) do
    preview? = dispatch.status == :preview

    %{
      subscription: sub,
      dispatch: dispatch,
      preview_mode?: preview?,
      verify_code_preview: if(preview? and sub.status == :pending, do: sub.verify_code)
    }
  end

  @doc """
  Confirms a pending SMS or Telegram subscription using its 6-digit verification code.
  Each subscription has the `:push_verify` allowance of tries, so the code cannot be guessed.
  """
  @spec verify(Ecto.UUID.t(), String.t()) :: {:ok, PushSubscription.t()} | {:error, atom()}
  def verify(subscription_id, code) when is_binary(subscription_id) and is_binary(code) do
    case Limits.spend(:push_verify, subscription_id) do
      :ok -> check_code(subscription_id, String.trim(code))
      :limited -> {:error, :rate_limited}
    end
  end

  def verify(_, _), do: {:error, :invalid_code}

  defp check_code(subscription_id, clean_code) do
    case Research.get_push_subscription(subscription_id, actor: @system) do
      {:ok, %PushSubscription{status: :active} = sub} ->
        {:ok, sub}

      {:ok, %PushSubscription{verify_code: expected} = sub}
      when is_binary(expected) and byte_size(expected) == byte_size(clean_code) ->
        if Plug.Crypto.secure_compare(expected, clean_code) do
          Research.verify_push_subscription(sub, actor: @system)
        else
          {:error, :invalid_code}
        end

      {:ok, %PushSubscription{}} ->
        {:error, :invalid_code}

      _ ->
        {:error, :not_found}
    end
  end

  @doc "Marks a subscription `:unsubscribed` via its unique one-click opt-out token."
  @spec unsubscribe_by_token(String.t()) :: {:ok, PushSubscription.t()} | {:error, :not_found}
  def unsubscribe_by_token(token) when is_binary(token) and byte_size(token) >= 16 do
    case Research.get_push_subscription_by_token(token, actor: @system) do
      {:ok, %PushSubscription{} = sub} ->
        Research.set_push_subscription_status(sub, %{status: :unsubscribed}, actor: @system)

      _ ->
        {:error, :not_found}
    end
  end

  def unsubscribe_by_token(_), do: {:error, :not_found}

  @doc "Sends an immediate live-signal test push to an existing subscription."
  @spec send_test(PushSubscription.t()) :: {:ok, struct()} | {:error, term()}
  def send_test(%PushSubscription{} = sub) do
    {headline, body, payload} = compose_live_message(sub, "push.test", nil)
    record_dispatch(sub, "push.test", headline, body, payload)
  end

  @doc """
  Broadcasts a real-time SSE sweep event to connected agents and fans out breaking
  signal pushes to active `:breaking` subscriptions whose cooldown has elapsed.
  """
  @spec fanout_sweep(struct(), DateTime.t()) :: {:ok, non_neg_integer()}
  def fanout_sweep(sweep, now \\ DateTime.utc_now()) do
    broadcast_signal_sweep(sweep, now)
    top_events = sweep_breaking_events(now)

    if top_events == [] do
      {:ok, 0}
    else
      subs = active_subscriptions_for(:breaking, now)
      sent = Enum.count(subs, &dispatch_first_match(&1, top_events))
      {:ok, sent}
    end
  end

  defp sweep_breaking_events(now) do
    DailyBrief.list(limit: 12, now: now).events
    |> Enum.filter(&breaking_event?/1)
  end

  defp dispatch_first_match(sub, top_events) do
    case top_events |> filter_events_for_topics(sub.topics) |> List.first() do
      nil ->
        false

      ev ->
        {headline, body, payload} = compose_event_push(sub, ev, "push.breaking")
        match?({:ok, _}, record_dispatch(sub, "push.breaking", headline, body, payload))
    end
  end

  @doc "Fans out scheduled `:every_2h` and `:daily` digests to due active subscriptions."
  @spec fanout_scheduled_digests(DateTime.t()) :: {:ok, non_neg_integer()}
  def fanout_scheduled_digests(now \\ DateTime.utc_now()) do
    due =
      active_subscriptions_for(:every_2h, now) ++ active_subscriptions_for(:daily, now)

    sent =
      Enum.count(due, fn sub ->
        {headline, body, payload} = compose_live_message(sub, "push.digest", nil)
        match?({:ok, _}, record_dispatch(sub, "push.digest", headline, body, payload))
      end)

    {:ok, sent}
  end

  @doc """
  Broadcasts an owner-scoped SSE alert frame and forwards triggered threshold alerts
  to the owner's active SMS/Telegram/Webhook push subscriptions.
  """
  @spec fanout_alert(struct(), map(), DateTime.t()) :: {:ok, non_neg_integer()}
  def fanout_alert(rule, details, now \\ DateTime.utc_now()) do
    broadcast_owner_alert(rule, details, now)

    case Research.list_active_push_subscriptions(actor: @system) do
      {:ok, subs} ->
        owner_subs = Enum.filter(subs, &(&1.owner_id == rule.owner_id))

        sent =
          Enum.count(owner_subs, fn sub ->
            headline = String.slice(details.headline || rule.name, 0, 220)
            link = Chainagent.SiteUrl.base() <> (details.path || "/feed")
            body = format_sms_body("Chainagent alert: #{headline}", link, sub.channel)

            payload = %{
              rule_id: rule.id,
              rule_name: rule.name,
              event_type: details.event_type,
              url: link
            }

            match?({:ok, _}, record_dispatch(sub, "push.alert", headline, body, payload))
          end)

        {:ok, sent}

      _ ->
        {:ok, 0}
    end
  end

  @doc "Returns a live sample SMS message body using current Hyperliquid, Polymarket, and Daily Signals."
  @spec live_sample_message([String.t()]) :: String.t()
  def live_sample_message(topics \\ []) do
    pulse = LiveQuotes.pulse(topics)
    brief = DailyBrief.list(limit: 4)
    lead = build_pulse_line(pulse)
    event_line = build_event_line(brief.events, topics)
    base = Chainagent.SiteUrl.base()

    [
      "Chainagent signal:",
      event_line,
      lead,
      "Open: #{base}/feed",
      "Reply STOP to opt out."
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" ")
    |> String.slice(0, 440)
  end

  @doc "Returns true when outbound SMS or Telegram provider credentials are configured."
  @spec provider_configured?(:sms | :telegram | :webhook) :: boolean()
  def provider_configured?(:webhook), do: true

  def provider_configured?(:sms) do
    cfg = Application.get_env(:chainagent, :twilio, [])

    is_binary(cfg[:account_sid]) and cfg[:account_sid] != "" and
      is_binary(cfg[:auth_token]) and cfg[:auth_token] != "" and
      is_binary(cfg[:from_number]) and cfg[:from_number] != ""
  end

  def provider_configured?(:telegram) do
    cfg = Application.get_env(:chainagent, :telegram, [])
    is_binary(cfg[:bot_token]) and cfg[:bot_token] != ""
  end

  defp upsert_subscription(owner_id, %{
         channel: channel,
         destination: clean_dest,
         cadence: cadence,
         topics: topics,
         secret: secret
       }) do
    hash = PushSubscription.hash_destination(channel, clean_dest)

    case Research.get_push_subscription_by_hash(hash, actor: @system) do
      {:ok, %PushSubscription{} = existing}
      when is_nil(existing.owner_id) or existing.owner_id == owner_id ->
        next_status =
          cond do
            channel == :webhook -> :active
            existing.status == :active -> :active
            true -> :pending
          end

        attrs =
          %{
            owner_id: owner_id || existing.owner_id,
            cadence: cadence,
            topics: topics,
            status: next_status
          }
          |> maybe_put_secret(secret)

        Research.reactivate_push_subscription(existing, attrs, actor: @system)

      {:ok, %PushSubscription{}} ->
        {:error, :already_claimed}

      _ ->
        Research.create_push_subscription(
          %{
            owner_id: owner_id,
            channel: channel,
            destination: clean_dest,
            signing_secret: secret,
            cadence: cadence,
            topics: topics
          },
          actor: @system
        )
    end
  end

  defp dispatch_welcome(%PushSubscription{} = sub) do
    {headline, body, payload} = compose_live_message(sub, "push.welcome", sub.verify_code)
    record_dispatch(sub, "push.welcome", headline, body, payload)
  end

  defp record_dispatch(sub, event_type, headline, body, payload) do
    live_delivery? = provider_configured?(sub.channel)
    status = if live_delivery?, do: :queued, else: :preview

    with {:ok, dispatch} <-
           Research.record_push_dispatch(
             %{
               subscription_id: sub.id,
               owner_id: sub.owner_id,
               channel: sub.channel,
               event_type: event_type,
               headline: String.slice(headline, 0, 235),
               message_body: String.slice(body, 0, 475),
               payload: payload,
               status: status
             },
             actor: @system
           ) do
      if status == :preview do
        _ = Research.record_push_sent(sub, %{last_sent_at: DateTime.utc_now()}, actor: @system)
      end

      {:ok, dispatch}
    end
  end

  defp compose_live_message(sub, event_type, verify_code) do
    pulse_line = sub.topics |> LiveQuotes.pulse() |> build_pulse_line()

    lead_event =
      DailyBrief.list(limit: 6).events |> filter_events_for_topics(sub.topics) |> List.first()

    base = Chainagent.SiteUrl.base()
    unsub_url = "#{base}/push/unsubscribe/#{sub.unsubscribe_token}"
    headline = live_headline(event_type, lead_event, pulse_line)
    body = live_body(sub.channel, verify_code, lead_event, pulse_line, base, unsub_url)

    payload = %{
      topics: sub.topics,
      cadence: Atom.to_string(sub.cadence),
      pulse: pulse_line,
      top_event: lead_event && lead_event.source.title,
      feed_url: "#{base}/feed",
      unsubscribe_url: unsub_url
    }

    {headline, body, payload}
  end

  defp live_headline("push.welcome", %{source: %{title: title}}, _pulse_line),
    do: "Subscribed to Chainagent pushes. Live now: #{String.slice(title, 0, 120)}"

  defp live_headline("push.welcome", _lead, _pulse_line),
    do: "Subscribed to Chainagent signal pushes"

  defp live_headline(_type, %{source: %{title: title}}, _pulse_line),
    do: String.slice(title, 0, 180)

  defp live_headline(_type, _lead, pulse_line),
    do: "Chainagent market pulse (#{pulse_line || "live"})"

  defp live_body(channel, verify_code, lead_event, pulse_line, base, unsub_url) do
    code_line =
      if is_binary(verify_code) and verify_code != "", do: "Confirm code: #{verify_code}."

    event_snippet =
      if lead_event,
        do: String.slice(lead_event.source.title || "", 0, 110),
        else: "Live Hyperliquid & Polymarket causal signals active."

    opt_out =
      if channel == :sms, do: "Reply STOP to opt out.", else: "Opt out: #{unsub_url}"

    ["Chainagent:", code_line, event_snippet, pulse_line, "Feed: #{base}/feed", opt_out]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" ")
    |> String.slice(0, 460)
  end

  defp compose_event_push(sub, ev, _event_type) do
    base = Chainagent.SiteUrl.base()
    source_url = "#{base}/sources/#{ev.source.id}"
    marker_text = format_markers_inline(ev.price_markers)
    title = String.slice(ev.source.title || "New signal", 0, 140)
    headline = title

    body =
      [
        "Chainagent signal:",
        title,
        marker_text,
        source_url,
        if(sub.channel == :sms, do: "Reply STOP to opt out.")
      ]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.join(" ")
      |> String.slice(0, 460)

    payload = %{
      source_id: ev.source.id,
      title: ev.source.title,
      publisher: ev.source.publisher,
      tickers: ev.tickers,
      rank_score: ev.rank_score,
      url: source_url
    }

    {headline, body, payload}
  end

  defp build_pulse_line(%{hyperliquid: hl, polymarket: pm}) do
    hl_part =
      hl
      |> Enum.take(3)
      |> Enum.map_join(" · ", fn m ->
        "#{m.label} #{m.price_text} (#{m.delta_text || "0%"})"
      end)

    pm_part =
      case List.first(pm) do
        nil -> nil
        m -> "PM: #{String.slice(m.label, 0, 34)} #{m.price_text}"
      end

    [hl_part, pm_part]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" | ")
    |> non_blank()
  end

  defp build_event_line(events, topics) do
    case events |> filter_events_for_topics(topics) |> List.first() do
      %{source: %{title: title}} -> String.slice(title, 0, 110)
      _ -> nil
    end
  end

  defp format_markers_inline([]), do: nil

  defp format_markers_inline(markers) do
    markers
    |> Enum.take(2)
    |> Enum.map_join(" · ", fn m -> "#{m.label} #{m.price_text} #{m.delta_text || ""}" end)
    |> String.trim()
  end

  defp format_sms_body(lead, link, :sms) do
    "#{String.slice(lead, 0, 260)} #{link} Reply STOP to opt out."
  end

  defp format_sms_body(lead, link, _channel) do
    "#{String.slice(lead, 0, 300)} #{link}"
  end

  defp breaking_event?(ev) do
    ev.market_mover? or
      (ev.source.label == :signal and not ev.source.suspect_combo and
         (ev.source.signal_score || 67) >= 65)
  end

  defp filter_events_for_topics(events, []), do: events

  defp filter_events_for_topics(events, topics) do
    topic_set = MapSet.new(topics, &String.upcase/1)

    Enum.filter(events, fn ev ->
      tickers = Enum.map(ev.tickers || [], &String.upcase/1)
      pub = String.upcase(ev.source.publisher || "")
      text = String.upcase("#{ev.source.title} #{ev.source.summary}")

      Enum.any?(tickers, &MapSet.member?(topic_set, &1)) or
        MapSet.member?(topic_set, pub) or
        Enum.any?(topic_set, &String.contains?(text, &1))
    end)
  end

  defp active_subscriptions_for(cadence, now) do
    cooldown = cooldown_for(cadence)

    case Research.list_active_push_subscriptions(actor: @system) do
      {:ok, subs} ->
        Enum.filter(subs, fn sub ->
          sub.cadence == cadence and cooldown_elapsed?(sub.last_sent_at, cooldown, now)
        end)

      _ ->
        []
    end
  end

  defp cooldown_for(:breaking), do: @breaking_cooldown_sec
  defp cooldown_for(:every_2h), do: @two_hour_cooldown_sec
  defp cooldown_for(:daily), do: @daily_cooldown_sec

  defp cooldown_elapsed?(nil, _cooldown, _now), do: true

  defp cooldown_elapsed?(last_sent_at, cooldown, now) do
    DateTime.diff(now, last_sent_at, :second) >= cooldown
  end

  defp broadcast_signal_sweep(sweep, now) do
    Phoenix.PubSub.broadcast(
      Chainagent.PubSub,
      @signals_topic,
      %{
        topic: @signals_topic,
        event: "sweep_complete",
        payload: %{
          id: sweep.id,
          items_gathered: sweep.items_gathered || 0,
          hyperliquid_movers: sweep.hyperliquid_movers || 0,
          polymarket_movers: sweep.polymarket_movers || 0,
          at: now
        }
      }
    )
  end

  defp broadcast_owner_alert(rule, details, now) do
    topic = alerts_topic(rule.owner_id)

    Phoenix.PubSub.broadcast(
      Chainagent.PubSub,
      topic,
      %{
        topic: topic,
        event: "alert_triggered",
        payload: %{
          id: "#{rule.id}:#{DateTime.to_unix(now, :microsecond)}",
          rule_id: rule.id,
          event_type: details.event_type,
          at: now
        }
      }
    )
  end

  defp check_rate_limit(_key, true), do: :ok

  defp check_rate_limit(key, _skip) do
    case Limits.spend(:push_subscribe, key) do
      :ok -> :ok
      :limited -> {:error, :rate_limited}
    end
  end

  defp rate_key_for(%{human_account_id: id}) when is_integer(id), do: "human:#{id}"
  defp rate_key_for(%{agent_id: id}) when is_binary(id), do: "agent:#{id}"
  defp rate_key_for(_), do: "public"

  defp owner_id_for(%{human_account_id: id}) when is_integer(id), do: id
  defp owner_id_for(_), do: nil

  defp parse_channel(ch) when ch in [:sms, "sms"], do: {:ok, :sms}
  defp parse_channel(ch) when ch in [:telegram, "telegram"], do: {:ok, :telegram}
  defp parse_channel(ch) when ch in [:webhook, "webhook"], do: {:ok, :webhook}
  defp parse_channel(nil), do: {:ok, :sms}
  defp parse_channel(_), do: {:error, :invalid_channel}

  defp parse_cadence(c) when c in [:breaking, "breaking"], do: :breaking
  defp parse_cadence(c) when c in [:every_2h, "every_2h"], do: :every_2h
  defp parse_cadence(c) when c in [:daily, "daily"], do: :daily
  defp parse_cadence(_), do: :breaking

  defp maybe_put_secret(attrs, nil), do: attrs
  defp maybe_put_secret(attrs, secret), do: Map.put(attrs, :signing_secret, secret)

  defp non_blank(val) when is_binary(val) do
    case String.trim(val) do
      "" -> nil
      clean -> clean
    end
  end

  defp non_blank(_), do: nil
end
