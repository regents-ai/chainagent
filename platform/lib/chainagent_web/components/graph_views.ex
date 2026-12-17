defmodule ChainagentWeb.Components.GraphViews do
  @moduledoc "One set of graph controls for a question, an open chain and the draft workspace."
  use Phoenix.Component
  alias Phoenix.LiveView.JS

  @views [
    {"circuit", "Circuit", "M2 5h6l6 10h8M2 15h6l6-10h8"},
    {"orbit", "Orbit", "M12 2a10 8 0 1 0 0.1 0M4 15 12 2l9 12Z"},
    {"terrain", "Terrain", "M2 7 12 2l10 5-10 5zM2 11l10 5 10-5M2 15l10 5 10-5"},
    {"spectrum", "Spectrum", "M3 8v5m4-9v13m5-16v18m5-14v10m4-8v6"}
  ]

  def controls(assigns) do
    assigns = assign(assigns, :views, @views)

    ~H"""
    <div class="graph-views" role="group" aria-label="Graph style">
      <button
        :for={{key, name, path} <- @views}
        type="button"
        data-view={key}
        title={name}
        aria-label={name}
        aria-pressed={to_string(key == "circuit")}
      >
        <svg viewBox="0 0 24 22" aria-hidden="true"><path d={path} /></svg>{name}
      </button>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :graph, :map, required: true
  attr :route, :string, default: nil
  attr :draft, :string, default: nil

  def preview(assigns) do
    ~H"""
    <section
      :if={@graph.points != []}
      id={@id}
      class="graph-preview"
      phx-hook="SemanticMap"
      phx-mounted={JS.ignore_attributes(["data-graph"])}
      data-map-data={Jason.encode!(@graph)}
      data-mini
      data-preview
      data-route={@route}
      data-draft={@draft}
      aria-label={if @draft, do: "Draft graph", else: "Featured graph"}
    >
      <div id={@id <> "-view"} phx-update="ignore">
        <.controls />
        <.stage id={@id} points={@graph.points} />
        <div class="graph-caption">
          <button type="button" data-move="-1" aria-label="Previous event">←</button>
          <button type="button" data-move="1" aria-label="Next event">→</button>
          <a :if={@route} data-selection href={@route}></a>
          <span :if={@draft} data-selection></span>
        </div>
      </div>
    </section>
    """
  end

  def stage(assigns) do
    points = Enum.take(assigns.points, 14)
    assigns = assign(assigns, :still, Enum.with_index(points))

    ~H"""
    <div
      class="graph-stage"
      id={@id <> "-plot"}
      phx-mounted={JS.ignore_attributes(["data-graph-ready"])}
    >
      <canvas data-graph-canvas aria-hidden="true"></canvas>
      <svg
        data-drawing
        role="img"
        tabindex="0"
        viewBox="0 0 600 300"
        aria-label="Chain graph. Use left and right to select events. Use plus or minus for detail on a full chain."
      >
        <g
          :for={{point, i} <- @still}
          transform={"translate(#{300 + (i - (length(@still) - 1) / 2) * 510 / max(1, length(@still) - 1)} 150)"}
        >
          <path d="M0 -50V50" stroke="currentColor" opacity=".2" />
          <rect x="-4" y="-4" width="8" height="8" fill="currentColor" />
          <title>{point.title}</title>
        </g>
      </svg>
      <small class="graph-legend" data-legend></small>
    </div>
    """
  end
end
