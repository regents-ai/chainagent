defmodule Chainagent.Research.SignalTool do
  @moduledoc """
  Generic agent actions for Daily Signals, live Hyperliquid/Polymarket price
  markers, signal-to-thesis routing, wallet watchlists, and threshold alerts/webhooks.
  """

  use Ash.Resource, domain: Chainagent.Research, authorizers: [Ash.Policy.Authorizer]

  @public_actions [:stream_daily_signals, :markets_live, :stream_heartbeat]
  @paired_actions [
    :chains_route_signal,
    :lake_watchlist_mine,
    :lake_watchlist_add,
    :markets_alerts_mine,
    :markets_alerts_create,
    :stream_heartbeat_checkin,
    :markets_push_subscribe,
    :markets_push_mine
  ]

  actions do
    action :stream_daily_signals, :map do
      allow_nil? false

      argument :filter, :atom,
        constraints: [one_of: [:all, :signal, :fact, :movers]],
        description: "Optional filter: all, signal, fact, or movers."

      argument :q, :string,
        constraints: [max_length: 100],
        description:
          "Optional search words across title, summary, publisher, and matched tickers."

      argument :limit, :integer,
        constraints: [min: 1, max: 50],
        description: "Events to return, 1 to 50; 24 when left out."

      run &Chainagent.Research.SignalsAgent.run_tool/2
    end

    action :markets_live, :map do
      allow_nil? false

      argument :symbols, :string,
        constraints: [max_length: 120],
        description:
          "Optional comma-separated Hyperliquid symbols to prioritize, e.g. BTC,ETH,HYPE."

      run &Chainagent.Research.SignalsAgent.run_tool/2
    end

    action :chains_route_signal, :map do
      argument :chain, :uuid,
        allow_nil?: false,
        description: "Your person's target C&E Chain UUID."

      argument :source_id, :uuid,
        allow_nil?: false,
        description: "The Daily Signal or Lake source UUID to send onto the C&E Chain."

      argument :stance, :atom,
        allow_nil?: false,
        constraints: [one_of: [:agree, :disagree]],
        description: "agree (supports) or disagree (contradicts)."

      argument :reason, :string,
        constraints: [max_length: 280],
        description: "Optional private one-line reason kept on your person's Keep."

      argument :operation_id, :uuid,
        allow_nil?: false,
        description: "Stable UUID for idempotent retry."

      run &Chainagent.Research.SignalsAgent.run_tool/2
    end

    action :lake_watchlist_mine, :map do
      argument :sync_wallet, :boolean,
        description:
          "When true, syncs your person's verified wallet Hyperliquid & Polymarket positions before listing."

      run &Chainagent.Research.SignalsAgent.run_tool/2
    end

    action :lake_watchlist_add, :map do
      argument :symbol, :string,
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 80],
        description: "Token ticker (ETH), Hyperliquid coin (HYPE), Polymarket slug, or keyword."

      argument :kind, :atom,
        constraints: [one_of: [:token, :perp, :polymarket, :keyword]],
        description: "token, perp, polymarket, or keyword; token when left out."

      argument :note, :string,
        constraints: [max_length: 140],
        description: "Optional private note."

      argument :operation_id, :uuid,
        allow_nil?: false,
        description: "Stable UUID for idempotent retry."

      run &Chainagent.Research.SignalsAgent.run_tool/2
    end

    action :markets_alerts_mine, :map do
      run &Chainagent.Research.SignalsAgent.run_tool/2
    end

    action :markets_alerts_create, :map do
      argument :name, :string,
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 120],
        description: "Short label for this alert rule."

      argument :kind, :atom,
        allow_nil?: false,
        constraints: [one_of: [:price_above, :price_below, :chain_disputed, :watchlist_signal]],
        description: "price_above, price_below, chain_disputed, or watchlist_signal."

      argument :venue, :atom,
        constraints: [one_of: [:hyperliquid, :polymarket, :chain, :lake]],
        description: "hyperliquid, polymarket, chain, or lake."

      argument :symbol, :string,
        constraints: [max_length: 120],
        description: "Hyperliquid ticker, Polymarket slug, or watchlist symbol."

      argument :chain_id, :uuid, description: "Target C&E Chain UUID when kind is chain_disputed."

      argument :threshold, :string,
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 32],
        description:
          "Decimal threshold value (e.g. 1350 for USD, 65 for %, 2 for disputes, 67 for Jev signal)."

      argument :webhook_url, :string,
        constraints: [max_length: 2048],
        description: "Optional public https:// webhook endpoint for signed JSON alert deliveries."

      argument :signing_secret, :string,
        constraints: [max_length: 128],
        description: "Optional HMAC-SHA256 secret sent as X-Chainagent-Signature."

      argument :operation_id, :uuid,
        allow_nil?: false,
        description: "Stable UUID for idempotent retry."

      run &Chainagent.Research.SignalsAgent.run_tool/2
    end

    action :stream_heartbeat, :map do
      allow_nil? false

      argument :since, :string,
        constraints: [max_length: 48],
        description: "Optional ISO-8601 cursor timestamp from your previous heartbeat."

      argument :symbols, :string,
        constraints: [max_length: 120],
        description:
          "Optional comma-separated Hyperliquid symbols to prioritize, e.g. BTC,ETH,HYPE."

      argument :limit, :integer,
        constraints: [min: 1, max: 20],
        description: "Maximum new signals to return, 1 to 20; 8 when left out."

      run &Chainagent.Research.SignalsAgent.run_tool/2
    end

    action :stream_heartbeat_checkin, :map do
      argument :since, :string,
        constraints: [max_length: 48],
        description: "Optional ISO-8601 cursor timestamp; defaults to this agent's saved cursor."

      argument :cadence_minutes, :integer,
        constraints: [min: 30, max: 120],
        description: "Preferred polling interval in minutes (30 to 120)."

      argument :client_name, :string,
        constraints: [max_length: 80],
        description: "Optional agent harness name (e.g. claude-code, codex, openclaw, cron)."

      argument :signals_routed, :integer,
        constraints: [min: 0, max: 500],
        description: "Optional count of signals this agent routed since the previous check-in."

      argument :limit, :integer,
        constraints: [min: 1, max: 20],
        description: "Maximum new signals to include, 1 to 20; 10 when left out."

      run &Chainagent.Research.SignalsAgent.run_tool/2
    end

    action :markets_push_subscribe, :map do
      argument :channel, :atom,
        allow_nil?: false,
        constraints: [one_of: [:sms, :telegram, :webhook]],
        description: "Push channel: sms, telegram, or webhook."

      argument :destination, :string,
        allow_nil?: false,
        constraints: [min_length: 3, max_length: 2048],
        description:
          "E.164 mobile number (+14155550199), Telegram chat ID/@handle, or public https:// webhook URL."

      argument :cadence, :atom,
        constraints: [one_of: [:breaking, :every_2h, :daily]],
        description: "breaking (30m cooldown), every_2h, or daily; breaking when left out."

      argument :topics, :string,
        constraints: [max_length: 120],
        description: "Optional comma-separated tickers or topics (e.g. BTC,ETH,HYPE,POLYMARKET)."

      argument :signing_secret, :string,
        constraints: [max_length: 128],
        description: "Optional HMAC-SHA256 secret sent as X-Chainagent-Signature for webhooks."

      argument :operation_id, :uuid,
        allow_nil?: false,
        description: "Stable UUID for idempotent retry."

      run &Chainagent.Research.SignalsAgent.run_tool/2
    end

    action :markets_push_mine, :map do
      run &Chainagent.Research.SignalsAgent.run_tool/2
    end
  end

  policies do
    policy action(@public_actions) do
      forbid_if actor_attribute_equals(:role, :connected_app)
      authorize_if always()
    end

    policy action(@paired_actions) do
      authorize_if actor_attribute_equals(:role, :agent)
    end
  end
end
