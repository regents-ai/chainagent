defmodule ChainagentWeb.WorldCubeLive do
  @moduledoc """
  The world cube, shown by itself: the example a site copies when it wants the
  cube on a page of its own, with the six worlds of `ChainagentWeb.Worlds`.
  Nothing here reads or changes anything outside the page.
  """

  use ChainagentWeb, :live_view

  alias ChainagentWeb.Components.WorldCube

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(ChainagentWeb.PublicDocuments.page("/animations/cube"))
     |> assign(worlds: ChainagentWeb.Worlds.all())}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <main id="world-cube-lab" class="motion-lab motion-lab--cube">
      <header class="motion-lab__head">
        <p class="motion-lab__kicker">
          <a href={~p"/"}>Chainagent</a> / <a href={~p"/animations"}>Motion lab</a> / World cube
        </p>
        <h1>World cube</h1>
        <p class="motion-lab__lede">
          Six rooms in one cube. Turn it, rest on a side to bring it closer, click to step in.
          Inside, look left, up or right: a pane of glass shows each way.
        </p>
      </header>
      <WorldCube.cube id="world-cube" label="The six worlds" worlds={@worlds} />
    </main>
    """
  end
end
