defmodule Chainagent.Agents do
  @moduledoc """
  Agents that sign in with a wallet, and the operation keys they spend
  (`Chainagent.Agents.Operation`). Signed in, an agent may post once in a room as
  itself; an active pairing permits supported account actions while retaining the
  agent's identity. World ID is optional. Each agent sets its own public profile.
  """

  use Ash.Domain, extensions: [AshAi]

  resources do
    resource Chainagent.Agents.Discovery

    resource Chainagent.Agents.Agent do
      define :sign_in_agent, action: :sign_in, args: [:wallet_address]
      define :record_backing, action: :record_backing, args: [:human_id, :agent_count]
      define :use_post_before_pairing, action: :use_post_before_pairing
      define :get_agent, action: :read, get_by: [:id]
      define :list_agents_with_wallets, action: :with_wallets, args: [:wallets]
      define :edit_agent_profile, action: :edit_profile
      define :sync_agent, action: :sync
    end

    resource Chainagent.Agents.Operation do
      define :get_operation,
        action: :read,
        get_by: [:principal, :capability, :operation_key],
        not_found_error?: false

      define :record_operation, action: :record
    end

    resource Chainagent.Agents.Connection
  end

  # The hosted MCP server's identity tools, for an app a person connected to their
  # account here, with the titles, words and hints every Regent site gives them.
  @identity Map.new(RegentMCPAgents.Tools.list(), &{&1.name, &1})

  tools do
    for name <-
          ~w(agents_get agents_profile agents_edit_profile rooms_list rooms_message polls_list polls_show notes_list notes_get siwa_help)a do
      tool name, Chainagent.Agents.Discovery, name do
        description Chainagent.ToolDescriptions.hosted(name)

        annotations(
          read_only_hint:
            name in ~w(agents_get agents_profile rooms_list rooms_message polls_list polls_show notes_list notes_get siwa_help)a
        )
      end
    end

    for name <- RegentMCPAgents.Tools.names() do
      %{title: title, description: description, annotations: hints} = @identity[name]
      name = String.to_atom(name)

      tool name, Chainagent.Agents.Connection, name do
        title(title)
        description description

        annotations(
          read_only_hint: hints.readOnlyHint,
          idempotent_hint: hints.idempotentHint,
          destructive_hint: hints.destructiveHint,
          open_world_hint: hints.openWorldHint
        )
      end
    end
  end
end
