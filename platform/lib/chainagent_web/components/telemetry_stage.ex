defmodule ChainagentWeb.Components.TelemetryStage do
  @moduledoc """
  Dark-ground obsidian telemetry instrument stages rendered on the Feed
  (`pipeline_stage/1`), Chain (`chain_stage/1`), and Public Lake
  (`lake_stage/1`) pages.

  Each stage embeds a Canvas2D renderer driven by the `TelemetryStage` client
  controller, synchronized with accessible server-rendered side rails and
  compact HUD controls.
  """

  use Phoenix.Component

  attr :id, :string, required: true
  attr :payload, :map, required: true

  @doc "Five-stage `PACKET.FLOW // data.pipeline` stage with a synchronized Findings rail."
  def pipeline_stage(assigns) do
    ~H"""
    <section
      id={@id}
      class="tele-stage"
      data-kind="pipeline"
      data-rail="left"
      data-mode="bezier"
      data-paused="false"
      data-collapsed="false"
      data-telemetry={Jason.encode!(@payload)}
      phx-hook="TelemetryStage"
      aria-label="Live data pipeline telemetry"
    >
      <header class="tele-stage__bar">
        <div class="tele-stage__title-group">
          <span class="tele-stage__mark" aria-hidden="true"></span>
          <p class="tele-stage__name">{@payload.title}</p>
          <span class="tele-stage__sub">{@payload.slice}</span>
          <span :if={@payload.sample} class="tele-stage__sample">Sample</span>
        </div>

        <div class="tele-stage__controls">
          <div class="tele-stage__metrics" aria-label="Pipeline metrics">
            <span>nodes <strong>{pad3(@payload.summary.nodes)}</strong></span>
            <span>lanes <strong>{pad3(@payload.summary.lanes)}</strong></span>
            <span>flagged <strong>{pad3(@payload.summary.flagged)}</strong></span>
          </div>

          <div class="tele-stage__group" role="group" aria-label="Pipeline layout">
            <button
              type="button"
              class="tele-stage__btn"
              data-tele-action="mode"
              data-tele-value="bezier"
              aria-pressed="true"
            >
              L→R Bezier
            </button>
            <button
              type="button"
              class="tele-stage__btn"
              data-tele-action="mode"
              data-tele-value="radial"
              aria-pressed="false"
            >
              Radial
            </button>
          </div>

          <div class="tele-stage__group" role="group" aria-label="Stage controls">
            <button
              type="button"
              class="tele-stage__btn"
              data-tele-action="pause"
              aria-pressed="false"
            >
              Live
            </button>
            <button
              type="button"
              class="tele-stage__btn"
              data-tele-action="collapse"
              aria-pressed="false"
            >
              Hide
            </button>
          </div>
        </div>
      </header>

      <div class="tele-stage__workspace">
        <aside class="tele-stage__rail" aria-label="Pipeline findings">
          <div class="tele-stage__rail-head">
            <span>Findings</span>
            <span>n={pad4(length(@payload.findings))}</span>
          </div>
          <div class="tele-stage__rail-counts">
            <span>
              <span class="tele-stage__dot" data-tone="signal" aria-hidden="true"></span>
              SIG {pad2(@payload.summary.counts.signal)}
            </span>
            <span>
              <span class="tele-stage__dot" data-tone="fact" aria-hidden="true"></span>
              FACT {pad2(@payload.summary.counts.fact)}
            </span>
            <span>
              <span class="tele-stage__dot" data-tone="hype" aria-hidden="true"></span>
              HYPE {pad2(@payload.summary.counts.hype)}
            </span>
          </div>
          <ul class="tele-stage__rail-list" tabindex="0">
            <li :for={item <- @payload.findings} class="tele-stage__rail-item">
              <button
                type="button"
                class="tele-stage__rail-row"
                data-tele-finding={item.id}
                data-active="false"
              >
                <span class="tele-stage__dot" data-tone={item.tone} aria-hidden="true"></span>
                <span class="tele-stage__rail-main">
                  <span class="tele-stage__rail-title">{item.code} {item.title}</span>
                  <span class="tele-stage__rail-sub">{item.sub}</span>
                </span>
                <span class="tele-stage__badge" data-tone={item.tone}>{item.badge}</span>
              </button>
            </li>
          </ul>
        </aside>

        <div id={"#{@id}-viewport"} class="tele-stage__viewport" phx-update="ignore">
          <canvas
            id={"#{@id}-canvas"}
            class="tele-stage__canvas"
            role="img"
            aria-label="Animated five-stage data pipeline graph from Streams to C&E Chains and Takes"
          ></canvas>
          <div class="tele-stage__hud-readout" data-tele-readout></div>
        </div>
      </div>

      <footer class="tele-stage__foot">
        <span class="tele-stage__cmd"><strong>$</strong> {@payload.cmd}</span>
        <div class="tele-stage__legend" aria-label="Signal legend">
          <span class="tele-stage__legend-item">
            <span class="tele-stage__dot" data-tone="signal" aria-hidden="true"></span>Signal
          </span>
          <span class="tele-stage__legend-item">
            <span class="tele-stage__dot" data-tone="fact" aria-hidden="true"></span>Fact
          </span>
          <span class="tele-stage__legend-item">
            <span class="tele-stage__dot" data-tone="support" aria-hidden="true"></span>C&amp;E Chain
          </span>
          <span class="tele-stage__legend-item">
            <span class="tele-stage__dot" data-tone="hype" aria-hidden="true"></span>Hype
          </span>
        </div>
      </footer>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :payload, :map, required: true

  @doc "Layered `CHAIN.RECON // causal.layered` causal graph stage with a synchronized Discovered rail."
  def chain_stage(assigns) do
    ~H"""
    <section
      id={@id}
      class="tele-stage"
      data-kind="chain"
      data-rail="right"
      data-mode="layered"
      data-paused="false"
      data-collapsed="false"
      data-telemetry={Jason.encode!(@payload)}
      phx-hook="TelemetryStage"
      aria-label="Cause & Effect Chain telemetry graph"
    >
      <header class="tele-stage__bar">
        <div class="tele-stage__title-group">
          <span class="tele-stage__mark" aria-hidden="true"></span>
          <p class="tele-stage__name">{@payload.title}</p>
          <span class="tele-stage__sub">{@payload.root_label}</span>
          <span :if={@payload.sample} class="tele-stage__sample">Sample</span>
        </div>

        <div class="tele-stage__controls">
          <div class="tele-stage__metrics" aria-label="C&E Chain graph metrics">
            <span>nodes <strong>{pad3(@payload.summary.nodes)}</strong></span>
            <span>edges <strong>{pad3(@payload.summary.edges)}</strong></span>
            <span>hops <strong>{@payload.summary.hops}</strong></span>
          </div>

          <div class="tele-stage__group" role="group" aria-label="Graph navigation">
            <button type="button" class="tele-stage__btn" data-tele-action="fit">
              Fit
            </button>
            <button
              type="button"
              class="tele-stage__btn"
              data-tele-action="pause"
              aria-pressed="false"
            >
              Live
            </button>
            <button
              type="button"
              class="tele-stage__btn"
              data-tele-action="collapse"
              aria-pressed="false"
            >
              Hide
            </button>
          </div>
        </div>
      </header>

      <div class="tele-stage__workspace">
        <div id={"#{@id}-viewport"} class="tele-stage__viewport" phx-update="ignore">
          <canvas
            id={"#{@id}-canvas"}
            class="tele-stage__canvas"
            role="img"
            aria-label="Interactive left-to-right Cause & Effect Chain graph across hops and attached C&E Chains"
          ></canvas>
          <div class="tele-stage__hud-readout" data-tele-readout></div>
        </div>

        <aside class="tele-stage__rail" aria-label="Discovered C&E Chain nodes">
          <div class="tele-stage__rail-head">
            <span>Discovered</span>
            <span>{pad4(length(@payload.discovered))}</span>
          </div>
          <div class="tele-stage__rail-counts">
            <span>EVID {pad2(@payload.summary.evidence)}</span>
            <span>PT {pad2(@payload.summary.points)}</span>
            <span>SUP {pad2(@payload.summary.supporting)}</span>
            <span>DIS {pad2(@payload.summary.disputing)}</span>
          </div>
          <ul class="tele-stage__rail-list" tabindex="0">
            <li :for={item <- @payload.discovered} class="tele-stage__rail-item">
              <.link
                :if={item.href && item.patch}
                patch={item.href}
                class="tele-stage__rail-row"
                data-tele-node={item.id}
                data-active={to_string(item.raw_id != nil and item.raw_id == @payload.selected_id)}
              >
                <span class="tele-stage__dot" data-tone={item.tone} aria-hidden="true"></span>
                <span class="tele-stage__rail-main">
                  <span class="tele-stage__rail-title">{item.stamp} {item.code} {item.title}</span>
                  <span class="tele-stage__rail-sub">{item.meta}</span>
                </span>
                <span class="tele-stage__badge" data-tone={item.tone}>{item.badge}</span>
              </.link>
              <.link
                :if={item.href && !item.patch}
                navigate={item.href}
                class="tele-stage__rail-row"
                data-tele-node={item.id}
                data-active="false"
              >
                <span class="tele-stage__dot" data-tone={item.tone} aria-hidden="true"></span>
                <span class="tele-stage__rail-main">
                  <span class="tele-stage__rail-title">{item.stamp} {item.code} {item.title}</span>
                  <span class="tele-stage__rail-sub">{item.meta}</span>
                </span>
                <span class="tele-stage__badge" data-tone={item.tone}>{item.badge}</span>
              </.link>
              <button
                :if={!item.href}
                type="button"
                class="tele-stage__rail-row"
                data-tele-node={item.id}
                data-active="false"
              >
                <span class="tele-stage__dot" data-tone={item.tone} aria-hidden="true"></span>
                <span class="tele-stage__rail-main">
                  <span class="tele-stage__rail-title">{item.stamp} {item.code} {item.title}</span>
                  <span class="tele-stage__rail-sub">{item.meta}</span>
                </span>
                <span class="tele-stage__badge" data-tone={item.tone}>{item.badge}</span>
              </button>
            </li>
          </ul>
        </aside>
      </div>

      <footer class="tele-stage__foot">
        <span class="tele-stage__cmd"><strong>$</strong> {@payload.cmd}</span>
        <div class="tele-stage__legend" aria-label="Node legend">
          <span class="tele-stage__legend-item">
            <span class="tele-stage__dot" data-tone="fact" aria-hidden="true"></span>Evidence
          </span>
          <span class="tele-stage__legend-item">
            <span class="tele-stage__dot" data-tone="signal" aria-hidden="true"></span>Series
          </span>
          <span class="tele-stage__legend-item">
            <span class="tele-stage__dot" data-tone="support" aria-hidden="true"></span>Supports
          </span>
          <span class="tele-stage__legend-item">
            <span class="tele-stage__dot" data-tone="dispute" aria-hidden="true"></span>Disputes
          </span>
        </div>
      </footer>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :payload, :map, required: true

  @doc "3D isometric `LIDAR.SCAN // lake.terrain` scanner with instant `PACKET.FLOW` switching."
  def lake_stage(assigns) do
    ~H"""
    <section
      id={@id}
      class="tele-stage"
      data-kind="lake"
      data-rail="none"
      data-mode="lidar"
      data-paused="false"
      data-collapsed="false"
      data-telemetry={Jason.encode!(@payload)}
      phx-hook="TelemetryStage"
      aria-label="Input Lake spatial terrain scanner"
    >
      <header class="tele-stage__bar">
        <div class="tele-stage__title-group">
          <span class="tele-stage__mark" aria-hidden="true"></span>
          <p class="tele-stage__name" data-tele-heading>{@payload.title}</p>
          <span class="tele-stage__sub">{@payload.slice}</span>
          <span :if={@payload.sample} class="tele-stage__sample">Sample</span>
        </div>

        <div class="tele-stage__controls">
          <div class="tele-stage__metrics" aria-label="Lake scanner metrics">
            <span>clusters <strong>{pad2(@payload.summary.objects)}</strong></span>
            <span>arrived <strong>{pad3(@payload.summary.arrived)}</strong></span>
            <span>p95 <strong>+{pad3(@payload.summary.p95)}</strong></span>
          </div>

          <div class="tele-stage__group" role="group" aria-label="Lake telemetry view">
            <button
              type="button"
              class="tele-stage__btn"
              data-tele-action="mode"
              data-tele-value="lidar"
              aria-pressed="true"
            >
              Lidar Scan
            </button>
            <button
              type="button"
              class="tele-stage__btn"
              data-tele-action="mode"
              data-tele-value="bezier"
              aria-pressed="false"
            >
              Flow Bezier
            </button>
            <button
              type="button"
              class="tele-stage__btn"
              data-tele-action="mode"
              data-tele-value="radial"
              aria-pressed="false"
            >
              Radial
            </button>
          </div>

          <div class="tele-stage__group" role="group" aria-label="Scanner controls">
            <button type="button" class="tele-stage__btn" data-tele-action="fit">
              Reset
            </button>
            <button
              type="button"
              class="tele-stage__btn"
              data-tele-action="pause"
              aria-pressed="false"
            >
              Live
            </button>
            <button
              type="button"
              class="tele-stage__btn"
              data-tele-action="collapse"
              aria-pressed="false"
            >
              Hide
            </button>
          </div>
        </div>
      </header>

      <div class="tele-stage__workspace">
        <div id={"#{@id}-viewport"} class="tele-stage__viewport" phx-update="ignore">
          <canvas
            id={"#{@id}-canvas"}
            class="tele-stage__canvas"
            role="img"
            aria-label="Isometric 3D Input Lake point-cloud terrain with stream towers and sweeping signal plane"
          ></canvas>
          <div class="tele-stage__hud-readout" data-tele-readout></div>
        </div>
      </div>

      <footer class="tele-stage__foot">
        <span class="tele-stage__cmd"><strong>$</strong> {@payload.cmd}</span>
        <div class="tele-stage__legend" aria-label="Scanner legend">
          <span class="tele-stage__legend-item">
            <span class="tele-stage__dot" data-tone="signal" aria-hidden="true"></span>
            Signal {pad2(@payload.summary.signal)}
          </span>
          <span class="tele-stage__legend-item">
            <span class="tele-stage__dot" data-tone="fact" aria-hidden="true"></span>
            Fact {pad2(@payload.summary.fact)}
          </span>
          <span class="tele-stage__legend-item">
            <span class="tele-stage__dot" data-tone="hype" aria-hidden="true"></span>
            Hype {pad2(@payload.summary.hype)}
          </span>
        </div>
      </footer>
    </section>
    """
  end

  defp pad2(n), do: n |> to_int() |> Integer.to_string() |> String.pad_leading(2, "0")
  defp pad3(n), do: n |> to_int() |> Integer.to_string() |> String.pad_leading(3, "0")
  defp pad4(n), do: n |> to_int() |> Integer.to_string() |> String.pad_leading(4, "0")
  defp to_int(n) when is_integer(n) and n >= 0, do: n
  defp to_int(_other), do: 0
end
