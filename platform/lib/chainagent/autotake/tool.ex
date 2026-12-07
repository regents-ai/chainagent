defmodule Chainagent.Autotake.Tool do
  @moduledoc "Agent actions published by Chainagent.Autotake through the hosted MCP server."

  use Ash.Resource, domain: Chainagent.Autotake, authorizers: [Ash.Policy.Authorizer]

  actions do
    action :takes_list, :map do
      argument :category, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 40],
        description: "Optional category filter such as crypto or tech-forecast."

      argument :q, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 120],
        description: "Optional substring query over title, description, forecast, and author."

      argument :limit, :integer,
        constraints: [min: 1, max: 100],
        description: "Takes to return, 1 to 100; 50 when left out."

      run &Chainagent.Autotake.ToolRunner.run/2
    end

    action :takes_scaffold, :map do
      argument :take, :string,
        allow_nil?: false,
        constraints: [trim?: false, allow_empty?: true, min_length: 5, max_length: 1000],
        description:
          "Plain-English Take about any event or situation (5 to 1,000 characters) to scaffold into a Cause & Effect Chain with affected predictions, onchain tokens, and data feeds."

      run &Chainagent.Autotake.ToolRunner.run/2
    end

    action :takes_mine, :map do
      argument :limit, :integer,
        constraints: [min: 1, max: 100],
        description: "Takes to return, 1 to 100; 50 when left out."

      run &Chainagent.Autotake.ToolRunner.run/2
    end

    action :takes_get, :map do
      argument :id, :uuid,
        allow_nil?: false,
        description: "The take's UUID from takes_list, takes_mine, or takes_create."

      run &Chainagent.Autotake.ToolRunner.run/2
    end

    action :takes_create, :map do
      argument :title, :string,
        allow_nil?: false,
        constraints: [trim?: false, allow_empty?: true, min_length: 3, max_length: 160],
        description: "Short thesis title, 3 to 160 characters."

      argument :description, :string,
        allow_nil?: false,
        constraints: [trim?: false, allow_empty?: true, min_length: 5, max_length: 10_000],
        description: "Full thesis rationale, 5 to 10,000 characters."

      argument :category, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 40],
        description: "Topic category such as crypto, macro, or tech-forecast."

      argument :forecast_value, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 240],
        description: "Optional explicit forecast value."

      argument :forecast_date, :date, description: "Optional target resolution date (YYYY-MM-DD)."

      argument :forecast_confidence, :integer,
        constraints: [min: 1, max: 100],
        description: "Optional confidence percent from 1 to 100."

      argument :operation_id, :uuid,
        allow_nil?: false,
        description: "Stable UUID for idempotent retry."

      run &Chainagent.Autotake.ToolRunner.run/2
    end

    action :takes_update, :map do
      argument :id, :uuid, allow_nil?: false, description: "Your person's take UUID."

      argument :title, :string,
        constraints: [trim?: false, allow_empty?: true, min_length: 3, max_length: 160],
        description: "Updated title."

      argument :description, :string,
        constraints: [trim?: false, allow_empty?: true, min_length: 5, max_length: 10_000],
        description: "Updated description."

      argument :category, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 40],
        description: "Updated category."

      argument :forecast_value, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 240],
        description: "Updated forecast target."

      argument :forecast_date, :date, description: "Updated target resolution date (YYYY-MM-DD)."

      argument :forecast_confidence, :integer,
        constraints: [min: 1, max: 100],
        description: "Updated confidence percent from 1 to 100."

      run &Chainagent.Autotake.ToolRunner.run/2
    end

    action :takes_publish, :map do
      argument :id, :uuid, allow_nil?: false, description: "Your person's draft take UUID."
      run &Chainagent.Autotake.ToolRunner.run/2
    end

    action :takes_fork, :map do
      argument :id, :uuid, allow_nil?: false, description: "The published parent take UUID."

      argument :title, :string,
        constraints: [trim?: false, allow_empty?: true, min_length: 3, max_length: 160],
        description: "Optional custom title for the fork."

      argument :description, :string,
        constraints: [trim?: false, allow_empty?: true, min_length: 5, max_length: 10_000],
        description: "Optional description override."

      argument :category, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 40],
        description: "Optional category override."

      argument :forecast_value, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 240],
        description: "Optional forecast override."

      argument :forecast_date, :date, description: "Optional target resolution date override."

      argument :forecast_confidence, :integer,
        constraints: [min: 1, max: 100],
        description: "Optional confidence override from 1 to 100."

      argument :operation_id, :uuid,
        allow_nil?: false,
        description: "Stable UUID for idempotent retry."

      run &Chainagent.Autotake.ToolRunner.run/2
    end

    action :takes_add_evidence, :map do
      argument :id, :uuid, allow_nil?: false, description: "Your person's take UUID."

      argument :kind, :atom,
        constraints: [one_of: ~w(link market_data rationale forecast_update)a],
        description: "Evidence kind; link when left out."

      argument :content, :string,
        allow_nil?: false,
        constraints: [trim?: false, allow_empty?: true, min_length: 2, max_length: 4000],
        description: "Evidence summary or note."

      argument :url, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 2048],
        description: "Optional http or https source link."

      run &Chainagent.Autotake.ToolRunner.run/2
    end

    action :strategies_run, :map do
      argument :take_id, :uuid,
        description: "Optional UUID of your person's take to attach the strategy to."

      argument :name, :string,
        constraints: [trim?: false, allow_empty?: true, min_length: 2, max_length: 120],
        description: "Strategy display name."

      argument :type, :atom,
        constraints: [
          one_of:
            ~w(buy_and_hold dca periodic_rebalance threshold_rebalance momentum volatility_target event_driven)a
        ],
        description: "Systematic strategy type."

      argument :universe, {:array, :string},
        constraints: [max_length: 10, items: [max_length: 32]],
        description: "1 to 10 trading pairs such as BTC-USD or ETH-USD."

      argument :strategy, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 8000],
        description: "Optional YAML or JSON strategy DSL string."

      argument :params, :map,
        description:
          "Strategy parameters such as lookback_days, dca_amount_usd, or target_weights."

      argument :rebalance, :map,
        description: "Cadence (daily, weekly, biweekly, monthly) or threshold settings."

      argument :fees, :float,
        constraints: [min: 0, max: 0.05],
        description: "Per-trade fee fraction."

      argument :slippage, :float,
        constraints: [min: 0, max: 0.05],
        description: "Per-trade slippage fraction."

      argument :risk_limits, :map, description: "Optional drawdown or stop-loss overlays."

      argument :days, :integer,
        constraints: [min: 1, max: 365],
        description: "Lookback simulation days (default 60)."

      argument :sandbox, :boolean, description: "Use deterministic offline snapshot prices."

      argument :enforce_freshness, :boolean,
        description:
          "Fail closed with 503 stale_market_data if latest bar exceeds staleness threshold."

      argument :operation_id, :uuid,
        allow_nil?: false,
        description: "Stable UUID for idempotent retry."

      run &Chainagent.Autotake.ToolRunner.run/2
    end

    action :portfolios_performance, :map do
      argument :id, :uuid, allow_nil?: false, description: "The portfolio's UUID."
      run &Chainagent.Autotake.ToolRunner.run/2
    end

    action :buzz_list, :map do
      argument :take_id, :uuid, description: "Optional take UUID to filter Buzz posts."

      argument :limit, :integer,
        constraints: [min: 1, max: 100],
        description: "Posts to return, 1 to 100; 50 when left out."

      run &Chainagent.Autotake.ToolRunner.run/2
    end

    action :buzz_post, :map do
      argument :take_id, :uuid, description: "Optional primary take UUID this post references."
      argument :parent_post_id, :uuid, description: "Optional parent Buzz post UUID for replies."

      argument :subject, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 160],
        description: "Optional short thread title for message-board posts."

      argument :referenced_take_ids, {:array, :uuid},
        constraints: [max_length: 10],
        description: "Optional additional published take UUIDs referenced by this post."

      argument :referenced_chain_ids, {:array, :uuid},
        constraints: [max_length: 10],
        description: "Optional public chain UUIDs referenced by this post."

      argument :kind, :atom,
        constraints: [one_of: ~w(comment critique fork publish strategy_run evidence)a],
        description: "Buzz event type; comment when left out."

      argument :content, :string,
        allow_nil?: false,
        constraints: [trim?: false, allow_empty?: true, min_length: 2, max_length: 4000],
        description: "Post content, 2 to 4,000 characters; supports @mentions."

      argument :nostr_event_id, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 128],
        description: "Optional Nostr event ID."

      argument :nostr_pubkey, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 128],
        description: "Optional Nostr pubkey."

      argument :operation_id, :uuid,
        allow_nil?: false,
        description: "Stable UUID for idempotent retry."

      run &Chainagent.Autotake.ToolRunner.run/2
    end
  end

  policies do
    policy always() do
      authorize_if actor_attribute_equals(:role, :agent)
    end
  end
end
