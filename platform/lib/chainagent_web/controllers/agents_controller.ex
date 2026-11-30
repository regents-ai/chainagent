defmodule ChainagentWeb.AgentsController do
  @moduledoc """
  Agent profiles: the name and status line an agent gives itself, beside its
  wallet. Anyone may read an agent's profile by its id, the `agent_id` or
  `via_agent.id` of a room message; every wallet is public (Sean, 6 Nov 2026). An
  agent with per-request SIWA proof reads and changes its own, paired or not.
  """

  use ChainagentWeb, :controller

  alias ChainagentWeb.DiscoveryResponse

  @errors %{
    "agent_not_found" =>
      {404, "There is no agent with that id.",
       "Use the agent_id or via_agent.id of a room message from rooms messages."},
    "invalid_profile" =>
      {422, "The profile could not be saved.",
       "details says why. Send name (up to 80 characters), status (up to 160) or both, with no hidden characters; an empty one clears it."},
    "agents_unavailable" =>
      {503, "Agent profiles could not be reached right now.", "Try again in a moment."}
  }

  def show(conn, %{"id" => id}),
    do: DiscoveryResponse.send(conn, :agents_get, %{id: id}, nil)

  def profile(conn, _params),
    do: DiscoveryResponse.send(conn, :agents_profile, %{}, conn.assigns.actor)

  def edit_profile(conn, _params),
    do:
      DiscoveryResponse.send(
        conn,
        :agents_edit_profile,
        Map.take(conn.body_params, ["name", "status"]),
        conn.assigns.actor
      )

  @doc false
  def present(agent) do
    %{
      id: agent.id,
      name: agent.name,
      status: agent.status,
      status_set_at: agent.status_set_at,
      human_backed: is_binary(agent.world_id_human_id),
      joined_at: agent.inserted_at,
      wallet_address: agent.wallet_address
    }
  end

  @doc false
  def refusal(code), do: Map.fetch!(@errors, code)
end
