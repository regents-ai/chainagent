defmodule ChainagentWeb.Components.GraphViews do
  @moduledoc "One set of graph controls for a question, an open chain and the draft workspace."
  use Phoenix.Component
  alias Phoenix.LiveView.JS

  @views [
    {"branches", "Branches", "M2 12h20M7 12l4-4V5l2-2h9M12 12l3 3v3l2 2h5"},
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
        aria-pressed={to_string(key == "branches")}
      >
        <svg viewBox="0 0 24 22" aria-hidden="true"><path d={path} /></svg>{name}
      </button>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :draft, :boolean, default: false
  slot :inner_block

  def toolbar(assigns) do
    ~H"""
    <div class="sm-toolbar">
      <div class="sm-styles" id={@id <> "-styles"} phx-update="ignore"><.controls /></div>
      <div
        id={@id <> "-levels"}
        phx-update="ignore"
        class="sm-steps"
        role="group"
        aria-label="Map detail"
      >
        <button
          :for={
            {name, level} <-
              Enum.with_index(
                if(@draft, do: ~w(Overview Steps Details), else: ~w(Overview Events Evidence))
              )
          }
          type="button"
          data-level={level}
        >{name}</button>
      </div>
      {render_slot(@inner_block)}
      <div id={@id <> "-zoom"} phx-update="ignore" class="sm-zoom">
        <button type="button" data-scale="-1" aria-label="Zoom out">−</button>
        <button type="button" data-fit aria-label="Fit map">Fit</button>
        <button type="button" data-scale="1" aria-label="Zoom in">+</button>
        <button hidden type="button" data-expand aria-label="Full screen" title="Full screen">
          <svg width="15" height="15" viewBox="0 0 16 16" aria-hidden="true">
            <path
              d="M1 6V1H6M10 1H15V6M15 10V15H10M6 15H1V10"
              stroke="currentColor"
              stroke-width="1.5"
              fill="none"
            >
            </path>
          </svg>
        </button>
      </div>
    </div>
    """
  end

  def tree_tools(assigns) do
    ~H"""
    <div class="pt-tools" data-tree-tools hidden>
      <span class="pt-summary" data-tree-total aria-live="polite"></span>
      <div class="pt-bar">
        <div class="pt-agents" role="group" aria-label="Forecast agent">
          <button type="button" data-agent="direct">Direct</button>
          <button type="button" data-agent="context">Context</button>
        </div>
        <span class="pt-instructions">Drag to rotate · Drag nodes ↑↓ to adjust weight</span>
        <div class="pt-insert" role="group" aria-label="Add a personal node">
          <button type="button" data-sign="1" title="Drag onto a branch or click to support Yes">+ For</button>
          <button type="button" data-sign="-1" title="Drag onto a branch or click to challenge Yes">− Against</button>
        </div>
        <button type="button" data-home-tree title="Reset rotation">Recenter</button>
      </div>
      <div class="pt-adjust">
        <span data-weight-name></span>
        <label title="Personal weight scales the change in Yes from 0× to 2×">Weight
        <input type="range" data-weight min="0" max="2" step="0.1" value="1" /></label>
        <output data-weight-result></output>
        <button type="button" data-edit-note hidden>Edit node</button>
        <button type="button" data-reset-tree hidden>Reset scenario</button>
        <span class="pt-local" data-local>Personal edits stay in this tab</span>
      </div>
      <dialog class="graph-source pt-dialog" data-node-dialog aria-label="Personal node">
        <form>
          <header>
            <small data-node-heading></small>
            <button type="button" data-cancel-node aria-label="Cancel">×</button>
          </header>
          <label>Connect to<select name="parent" required></select></label>
          <label>
            What changes the outcome?
            <input type="text" name="label" required maxlength="120" autocomplete="off" />
          </label>
          <label>
            Impact on Yes in percentage points
            <input type="number" name="points" required min="0.1" max="100" step="0.1" />
          </label>
          <p>
            Only your scenario in this tab changes. The agent’s record stays public and unchanged.
          </p>
          <footer>
            <button type="button" data-remove-node>Remove node</button>
            <button type="submit" class="rd-action rd-main" data-save-node>Attach node</button>
          </footer>
        </form>
      </dialog>
    </div>
    """
  end

  attr :draft, :boolean, default: false

  def overview(assigns) do
    ~H"""
    <div class="sm-bottom">
      <span>Earlier</span>
      <small data-metric>{if @draft, do: "Suggestions by step", else: "Sources by event"}</small>
      <svg role="img" data-overview aria-label="Timeline overview"></svg>
      <span>Latest</span>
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

  attr :id, :string, required: true

  def source_dialog(assigns) do
    ~H"""
    <dialog id={@id} class="graph-source" data-source-dialog aria-labelledby={@id <> "-title"}>
      <section>
        <header>
          <small data-source-label></small>
          <button type="button" aria-label="Close sources" data-close-source>
            <Regent.Icons.icon name="x" />
          </button>
        </header>
        <div class="graph-body" data-source-body>
          <h2 id={@id <> "-title"} data-source-title></h2>
          <p data-source-detail></p>
          <div data-citations></div>
        </div>
        <footer>
          <a data-source-chain>View in chain →</a>
          <button type="button" data-close-source>Done</button>
        </footer>
      </section>
    </dialog>
    """
  end

  attr :id, :string, required: true
  attr :points, :list, required: true
  attr :inspectable, :boolean, default: false
  attr :canvas, :boolean, default: true

  def stage(assigns) do
    points = Enum.take(assigns.points, 14)
    assigns = assign(assigns, :still, Enum.with_index(points))

    ~H"""
    <div
      class="graph-stage"
      id={@id <> "-plot"}
      phx-mounted={JS.ignore_attributes(["data-graph-ready"])}
    >
      <canvas :if={@canvas} data-graph-canvas aria-hidden="true"></canvas>
      <svg
        data-drawing
        role="img"
        tabindex="0"
        viewBox="0 0 600 300"
        aria-label={
          if @inspectable,
            do: "Chain graph. Use left and right to select an entry, then Enter to inspect sources.",
            else: "Chain graph. Use left and right to select steps."
        }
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
      <div hidden class="branch-tip" data-tip></div>
      <small class="graph-legend" data-legend></small>
    </div>
    """
  end
end
