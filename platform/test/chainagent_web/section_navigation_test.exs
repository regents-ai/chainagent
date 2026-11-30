defmodule ChainagentWeb.SectionNavigationTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest
  alias Chainagent.AccessContext
  alias ChainagentWeb.Components.Shell
  alias ChainagentWeb.RouteCatalog

  test "each section has its own navigation and each detail points back to its section" do
    for {routes, primary, tabs, links?} <- [
          {[:feed, :feed_yours, :lake], "/feed", ~w(/feed /yours /lake), false},
          {[:explore, :my_chains, :chain, :edit_chain, :source, :market, :market_day], "/explore",
           ~w(/explore /app/chains), false},
          {[:board, :take], "/board", [], false},
          {[:buzz], "/buzz", [], false},
          {[:app, :activity], nil, ~w(/app /app/activity), false},
          {[:account, :account_agents, :wallets, :connections, :points], nil,
           ~w(/account /account/agents /account/points /account/wallets /account/connections),
           false},
          {[:agents, :docs, :changelog, :about, :privacy, :terms, :design, :skills], :any, [],
           true}
        ],
        route <- routes do
      page = shell(route)
      assert paths(page, ".site-primary a") == ~w(/explore /feed /board /buzz /docs /agents)
      assert paths(page, "#shell-tabs a") == tabs, "Tabs on #{route}"
      assert present?(page, ".page-links") == links?, "Page links on #{route}"
      if tabs != [], do: assert(length(paths(page, "#shell-tabs a[aria-current]")) == 1)

      if primary != :any,
        do: assert(paths(page, ".site-primary [aria-current]") == List.wrap(primary))
    end
  end

  defp shell(route) do
    render_component(&Shell.shell/1,
      route_spec: RouteCatalog.fetch!(route),
      account_control: AccessContext.account_control(AccessContext.for_account(nil)),
      shell_instance: 1,
      unread: nil,
      healthy: true,
      search: %{query: "", results: []},
      content: [],
      agents: [],
      pairing_panel: []
    )
    |> LazyHTML.from_fragment()
  end

  defp paths(page, selector), do: page |> LazyHTML.query(selector) |> LazyHTML.attribute("href")
  defp present?(page, selector), do: Enum.any?(LazyHTML.query(page, selector))
end
