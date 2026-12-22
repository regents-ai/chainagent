defmodule ChainagentWeb.Components.SiteChrome do
  @moduledoc "Shared navigation and footer for Chainagent's HTML pages."
  use Phoenix.Component

  @primary [
    {"Pulse", "/"},
    {"Chain", "/chains/featured"},
    {"Watching", "/watching"},
    {"Signal Deck", "/feed?tab=deck"},
    {"Desk", "/desk"},
    {"Inputs", "/inventory"}
  ]

  attr :active, :string, default: nil
  attr :patch, :boolean, default: false
  attr :brand_id, :string, default: "shell-brand"
  slot :inner_block

  def top_bar(assigns) do
    ~H"""
    <header id="shell-header" class="site-top-bar">
      <a id={@brand_id} class="shell-brand" href="/" aria-label="Chainagent home">
        <span class="shell-brand__mark" aria-hidden="true">
          <img
            class="shell-brand__mark-light"
            src={ChainagentWeb.Endpoint.static_path("/images/brand/mark-flat-light.svg")}
            alt=""
          />
          <img
            class="shell-brand__mark-dark"
            src={ChainagentWeb.Endpoint.static_path("/images/brand/mark-flat-dark.svg")}
            alt=""
          />
        </span>
        <span class="shell-brand__name">Chainagent</span>
      </a>
      <button
        id="mobile-menu-button"
        type="button"
        class="site-menu-button"
        aria-haspopup="dialog"
        aria-controls="shell-nav-menu"
        commandfor="shell-nav-menu"
        command="show-modal"
      >
        <Regent.Icons.icon name="menu" /><span class="visually-hidden">Menu</span>
      </button>
      <nav class="site-primary" aria-label="Primary"><.links active={@active} patch={@patch} /></nav>
      <dialog
        id="shell-nav-menu"
        class="site-nav-sheet"
        aria-label="Site menu"
        closedby="any"
        phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["open"])}
      >
        <form method="dialog">
          <button autofocus type="submit" data-shell-menu-close>Close menu</button>
        </form>
        <nav aria-label="Primary"><.links active={@active} patch={@patch} /></nav>
      </dialog>
      <div class="site-toolbar">{render_slot(@inner_block)}</div>
    </header>
    """
  end

  defp links(assigns) do
    assigns = assign(assigns, :links, @primary)

    ~H"""
    <.link
      :for={{label, href} <- @links}
      href={(!@patch || href == "/") && href}
      patch={@patch && href != "/" && href}
      aria-current={@active == label && "page"}
    >{label}</.link>
    """
  end

  def repository_url, do: "https://github.com/regents-ai/chainagent"

  def site_footer_credit, do: "© 2026 Regents Labs"

  slot :theme

  def footer(assigns) do
    ~H"""
    <footer class="site-footer">
      <div class="site-footer__brand"><a href="/">Chainagent</a>{render_slot(@theme)}</div>
      <div class="site-footer__details">
        <nav aria-label="Site links">
          <a href="/feed">Feed</a>
          <a href="/desk">Strategy Desk</a>
          <a href="/app/chains">My chains</a>
          <a href="/board">Board</a>
          <a href="/agents">Agents</a>
          <a href="/app">Workspace</a>
          <a href="/about">About</a>
          <a href="/docs">Docs</a>
          <a href={repository_url()} target="_blank" rel="noopener noreferrer">GitHub</a>
          <a href="/changelog">Changelog</a>
          <a href="/privacy">Privacy</a><a href="/terms">Terms</a>
        </nav>
        <small>{site_footer_credit()}</small>
      </div>
    </footer>
    """
  end
end
