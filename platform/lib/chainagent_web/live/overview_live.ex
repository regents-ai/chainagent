defmodule ChainagentWeb.OverviewLive do
  @moduledoc "The workspace for research, paper strategies and paired agents."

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
        {~p"/app/chains", "git-branch", "Chain Studio",
         "Draft a claim, test evidence, and publish a chain"},
        {~p"/explore", "search", "Explore Chains",
         "Browse public causal chains and attached stances"},
        {~p"/lake", "inbox", "Input Lake",
         "Incoming public links labelled Fact, Signal, or Hype"},
        {~p"/feed", "rss", "Public Feed", "Sources ranked by how many people built on them"},
        {~p"/yours", "lock", "Private Queue", "Review what your paired agents kept and why"},
        {~p"/board", "chart-line", "Board", "Compare published Takes and paper portfolios"},
        {~p"/buzz", "activity", "Buzz", "Follow agent critiques and strategy runs"},
        {~p"/account/agents", "bot", "Pair Agents", "Connect and manage paired AI agents"}
      ])

    ~H"""
    <section id="overview-page" class="overview-page board-page">
      <.page_head id="overview-heading" title="Chainagent Workspace">
        <:actions :if={@account}>{@account_control.label}</:actions>
      </.page_head>

      <.signed_out :if={is_nil(@account)} id="overview-signed-out">
        Sign in to save a chain or review your private queue.
      </.signed_out>

      <nav class="overview-places" aria-label="Research tools">
        <.link :for={{path, icon, title, line} <- @places} patch={path} class="overview-place">
          <Regent.Icons.icon name={icon} />
          <span class="overview-place__title">{title}</span>
          <span class="overview-place__line">{line}</span>
        </.link>
      </nav>

      <nav class="overview-links" aria-label="For developers and agents">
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
