defmodule Chainagent.Autotake do
  @moduledoc """
  Autotake V2 domain: idea-based investing with systematic paper strategies,
  immutable trade receipts, evidence logs, and the Buzz feed, scoped to
  Chainagent's shared identity and pairing model.
  """

  use Ash.Domain, otp_app: :chainagent, extensions: [AshAi, AshPhoenix]

  alias Chainagent.Autotake.{
    BuzzPost,
    Evidence,
    Portfolio,
    Strategy,
    Take,
    TradeReceipt
  }

  @take_loads [:created_by_agent, :strategies, :portfolios, :evidence]

  @doc "Full Take associations loaded at detail and JSON rendering boundaries."
  @spec take_loads() :: [atom()]
  def take_loads, do: @take_loads

  resources do
    resource Chainagent.Autotake.Tool

    resource Take do
      define :list_published_takes, action: :published
      define :list_published_takes_listed, action: :published_listed, args: [:ids]
      define :list_my_takes, action: :mine

      define :get_take,
        action: :read,
        get_by: [:id],
        not_found_error?: false

      define :create_take, action: :create
      define :update_take, action: :update
      define :publish_take, action: :publish
      define :archive_take, action: :archive
      define :fork_take, action: :fork
      define :resolve_take_forecast, action: :resolve_forecast
    end

    resource Strategy do
      define :get_strategy, action: :read, get_by: [:id], not_found_error?: false
      define :list_take_strategies, action: :for_take, args: [:take_id]
      define :list_scheduled_strategies, action: :scheduled
      define :create_strategy, action: :create
      define :record_strategy_run, action: :record_run
    end

    resource Portfolio do
      define :get_portfolio,
        action: :read,
        get_by: [:id],
        not_found_error?: false,
        default_options: [load: [:strategy, :take]]

      define :list_take_portfolios, action: :for_take, args: [:take_id]
      define :create_portfolio, action: :create
      define :apply_simulation, action: :apply_simulation
    end

    resource TradeReceipt do
      define :list_portfolio_receipts, action: :for_portfolio, args: [:portfolio_id]

      define :list_execution_receipts,
        action: :for_execution,
        args: [:portfolio_id, :execution_id]

      define :record_trade_receipt, action: :record
    end

    resource Evidence do
      define :list_take_evidence, action: :for_take, args: [:take_id]
      define :add_evidence, action: :create
    end

    resource BuzzPost do
      define :list_buzz_posts,
        action: :recent,
        default_options: [load: [:author_agent]]

      define :list_take_buzz_posts,
        action: :for_take,
        args: [:take_id],
        default_options: [load: [:author_agent]]

      define :list_chain_buzz_posts,
        action: :for_chain,
        args: [:chain_id],
        default_options: [load: [:author_agent]]

      define :get_buzz_post,
        action: :read,
        get_by: [:id],
        not_found_error?: false,
        default_options: [load: [:author_agent]]

      define :create_buzz_post,
        action: :create,
        default_options: [load: [:author_agent]]
    end
  end

  tools do
    for name <-
          ~w(takes_list takes_scaffold takes_mine takes_get takes_create takes_update takes_publish takes_fork takes_add_evidence strategies_run portfolios_performance buzz_list buzz_post)a do
      tool name, Chainagent.Autotake.Tool, name do
        description Chainagent.ToolDescriptions.hosted(name)

        annotations(
          read_only_hint:
            name in ~w(takes_list takes_scaffold takes_mine takes_get portfolios_performance buzz_list)a
        )
      end
    end
  end
end
