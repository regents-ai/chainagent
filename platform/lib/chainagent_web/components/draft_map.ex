defmodule ChainagentWeb.Components.DraftMap do
  @moduledoc "Editable branches and possible consequences of a Take, before it is saved."
  use Phoenix.Component

  alias Chainagent.Research.TakeScaffold
  alias ChainagentWeb.Components.GraphViews
  alias Phoenix.LiveView.JS

  # Rebuild from the original question on sign-in, replaying only the user's edits.
  def handoff(draft) do
    changes =
      for s <- draft.steps, Map.has_key?(s, :parent_id) or Map.get(s, :edited?, false) do
        %{
          step_id: Map.get(s, :parent_id, s.id),
          operation: if(s.role == :branch, do: "branch", else: "edit"),
          label: s.label,
          text: s.text
        }
      end

    excluded = for s <- draft.steps, s.excluded?, do: s.id
    Jason.encode!(%{changes: changes, excluded: excluded})
  end

  attr :id, :string, required: true
  attr :scaffold, :map, required: true
  attr :target, :any, required: true

  def composer(assigns) do
    assigns = assign(assigns, graph: graph(assigns.scaffold))

    ~H"""
    <div class="rd">
      <section
        id={@id}
        class="sm draft-map"
        phx-hook="SemanticMap"
        phx-mounted={JS.ignore_attributes(["data-graph", "data-expanded"])}
        data-map-data={Jason.encode!(@graph)}
        data-composer
        aria-label="Draft chain"
      >
        <GraphViews.toolbar id={@id} draft />
        <div class="draft-workspace" id={@id <> "-workspace"} phx-update="ignore">
          <div class="sm-field">
            <GraphViews.stage id={@id} points={@graph.points} />
            <GraphViews.overview draft />
          </div>
          <div class="draft-inspector">
            <div class="sm-index">
              <span data-position></span>
              <button type="button" data-move="-1" aria-label="Previous step">←</button>
              <button type="button" data-move="1" aria-label="Next step">→</button>
              <select data-jump aria-label="Select step"></select>
            </div>
            <div data-reading aria-live="polite"></div>
            <button type="button" hidden data-back-to-step>← Back to step</button>
            <div class="draft-tools">
              <button type="button" data-change="branch">+ Add branch</button>
              <button type="button" data-change="edit">Edit step</button>
              <button
                type="button"
                data-toggle-step
                phx-click="toggle_scaffold_step"
                phx-target={@target}
              >Exclude</button>
            </div>
            <form
              hidden
              id={@id <> "-change"}
              data-editor
              phx-submit="change_step"
              phx-target={@target}
            >
              <input type="hidden" name="step_id" />
              <input type="hidden" name="operation" />
              <label>
                <span data-prompt>Step title</span>
                <input name="label" maxlength="300" required placeholder="What happens next?" />
              </label>
              <label>
                <span>Reasoning (optional)</span>
                <textarea name="text" maxlength="5000" rows="2" placeholder="Why would this follow?"></textarea>
              </label>
              <div class="draft-tools">
                <button type="submit" data-apply>Apply</button>
                <button type="button" data-cancel>Cancel</button>
              </div>
            </form>
          </div>
        </div>
        <div class="sm-key">
          <span><i></i> Selected step</span>
          <span>┄ Suggestions</span>
          <span>■ Up · × Down</span>
          <span class="rd-end">Select to edit · Drag to pan · Scroll or pinch to zoom</span>
        </div>
      </section>
    </div>
    """
  end

  defp graph(draft) do
    # Keep excluded stops available for restoration. Solid connections use
    # exactly the same parent pairs as the private chain created on save.
    links = TakeScaffold.preview_chain(draft).links
    off = MapSet.new(for s <- draft.steps, not s.active?, do: s.id)

    muted =
      if MapSet.size(off) == 0 do
        []
      else
        all = TakeScaffold.apply_exclusions(draft)

        for link <- TakeScaffold.preview_chain(all).links,
            MapSet.member?(off, link.to_node_id) or MapSet.member?(off, link.from_node_id),
            do: %{link | relation: :excluded}
      end

    points =
      for step <- draft.steps do
        %{
          id: step.id,
          title: step.label,
          kind: step.role_label,
          detail: step.text,
          off: not step.active?,
          blocked: step.blocked?,
          tone: step.direction,
          sources: suggestions(step, draft)
        }
      end

    %{
      input: draft.input,
      points: points,
      links:
        for(
          l <- links ++ muted,
          do: %{from: l.from_node_id, to: l.to_node_id, relation: l.relation}
        )
    }
  end

  defp suggestions(step, draft) do
    assets =
      for t <- draft.tokens, t.step_id == step.id do
        %{by: "Asset", code: t.symbol, title: t.name, detail: t.why, tone: t.direction}
      end

    markets =
      for p <- draft.predictions, p.step_id == step.id do
        %{
          by: "Prediction",
          code: p.side_label,
          title: p.question,
          detail: p.why,
          tone: p.direction,
          href: p.search_url
        }
      end

    feeds =
      for f <- draft.feeds, step.role == :trigger do
        %{by: "Input", code: f.name, title: f.name, detail: f.why, href: "/inventory"}
      end

    assets ++ markets ++ feeds
  end
end
