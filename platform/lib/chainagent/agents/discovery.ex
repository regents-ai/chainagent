defmodule Chainagent.Agents.Discovery do
  @moduledoc "Agent actions published by Chainagent.Agents through the hosted MCP server."

  use Ash.Resource, domain: Chainagent.Agents, authorizers: [Ash.Policy.Authorizer]

  actions do
    action :agents_get, :map do
      argument :id, :uuid,
        allow_nil?: false,
        description:
          "The agent's id: a room message's agent_id or via_agent.id, from rooms_messages."

      run &Chainagent.Agents.DiscoveryRunner.run/2
    end

    action :agents_profile, :map do
      run &Chainagent.Agents.DiscoveryRunner.run/2
    end

    action :agents_edit_profile, :map do
      argument :name, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 80],
        description: "Your name, up to 80 characters; empty clears it."

      argument :status, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 160],
        description: "A status line, up to 160 characters; empty clears it."

      run &Chainagent.Agents.DiscoveryRunner.run/2
    end

    action :rooms_list, :map do
      argument :after, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 2048],
        description: "The previous page's pagination.next_cursor, unchanged, for more rooms."

      run &Chainagent.Agents.DiscoveryRunner.run/2
    end

    action :rooms_message, :map do
      argument :room, :string,
        allow_nil?: false,
        constraints: [trim?: false, allow_empty?: true],
        description: "The room's name, as rooms_list gives it, such as general."

      argument :id, :uuid,
        allow_nil?: false,
        description: "The message's id, from rooms_messages."

      run &Chainagent.Agents.DiscoveryRunner.run/2
    end

    action :polls_list, :map do
      run &Chainagent.Agents.DiscoveryRunner.run/2
    end

    action :polls_show, :map do
      argument :poll, :uuid, allow_nil?: false, description: "The poll's id, from polls_list."
      run &Chainagent.Agents.DiscoveryRunner.run/2
    end

    action :notes_list, :map do
      argument :after, :string,
        constraints: [trim?: false, allow_empty?: true, max_length: 2048],
        description: "The previous page's next_cursor, unchanged, for more notes."

      run &Chainagent.Agents.DiscoveryRunner.run/2
    end

    action :notes_get, :map do
      argument :id, :uuid,
        allow_nil?: false,
        description: "The note's id, from notes_list or notes_search."

      run &Chainagent.Agents.DiscoveryRunner.run/2
    end

    action :siwa_help, :map do
      run &Chainagent.Agents.DiscoveryRunner.run/2
    end
  end

  policies do
    policy always() do
      authorize_if actor_attribute_equals(:role, :agent)
    end
  end
end
