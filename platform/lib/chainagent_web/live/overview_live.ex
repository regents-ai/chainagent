defmodule ChainagentWeb.OverviewLive do
  @moduledoc "Focused workspace overview with four clear research entry points."

  use Phoenix.Component
  use ChainagentWeb, :verified_routes

  import ChainagentWeb.Components.PageHead

  alias ChainagentWeb.Components.AgentMessage

  attr :account_control, Chainagent.AccessContext.AccountControl, required: true
  attr :account, :map, default: nil
  attr :lease, :map, default: nil, doc: "The page's `session_lease`, for the Agent Message form."
  attr :client_key, :string, required: true

  def page(assigns) do
    assigns =
      assign(assigns, :places, [
        {~p"/app/chains", "plus", "New C&E Chain",
         "Write a Take in plain English and map its predictions, tokens, and data feeds."},
        {~p"/explore", "waypoints", "Explore C&E Chains",
         "Read public Cause & Effect Chains and trace every claim to dated sources."},
        {~p"/feed", "rss", "Feed & Data",
         "Follow live Takes, new C&E Chains, the Input Lake, and your Data Inventory."},
        {~p"/board", "chart-line", "Board",
         "Compare published Takes by 60-day paper performance and discussion."}
      ])

    ~H"""
    <section id="overview-page" class="overview-page board-page">
      <.page_head id="overview-heading" title="Workspace">
        <:subtitle>Pick where you want to start.</:subtitle>
        <:actions :if={@account}>{@account_control.label}</:actions>
      </.page_head>

      <.signed_out :if={is_nil(@account)} id="overview-signed-out">
        Sign in to save a Cause &amp; Effect Chain or review your private queue.
      </.signed_out>

      <nav class="overview-places" aria-label="Research tools">
        <.link :for={{path, icon, title, line} <- @places} patch={path} class="overview-place">
          <Regent.Icons.icon name={icon} />
          <span class="overview-place__title">{title}</span>
          <span class="overview-place__line">{line}</span>
        </.link>
      </nav>

      <nav class="overview-links" aria-label="More destinations">
        <.link patch={~p"/account/agents"}>Paired Agents</.link>
        <.link patch={~p"/inventory"}>Data Inventory</.link>
        <a href="/docs">Docs</a>
        <a href="/agents.md">Agent guide</a>
        <a href="/openapi.json">API</a>
      </nav>

      <AgentMessage.button id="app-message-button" dialog="app-message" />
      <AgentMessage.dialog
        id="app-message"
        topic="app"
        account={@account}
        lease={@lease}
        client_key={@client_key}
      />
    </section>
    """
  end
end
