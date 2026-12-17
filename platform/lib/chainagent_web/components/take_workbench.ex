defmodule ChainagentWeb.Components.TakeWorkbench do
  @moduledoc """
  Apple-minimal plain-English Take -> Cause & Effect Chain composer and live impact
  preview shared across the home page, C&E Chain Studio, and C&E Chain detail pages.
  """

  use Phoenix.Component
  use ChainagentWeb, :verified_routes

  alias Chainagent.Research.{LiveQuotes, MarketPrice, TakeScaffold}
  alias ChainagentWeb.Components.{DraftMap, GraphViews, ResearchDesk}
  alias ChainagentWeb.{Format, PublicDocuments}
  alias Regent.{Icons, Primitives}

  attr :id, :string, default: "take-workbench"
  attr :take_text, :string, required: true
  attr :scaffold, :map, required: true
  attr :signed_in?, :boolean, default: false
  attr :target, :any, default: nil
  attr :studio?, :boolean, default: false
  attr :save_event, :string, default: "save_scaffold_chain"
  attr :show_agent_disclosure?, :boolean, default: true
  attr :notice, :string, default: nil

  def workbench(assigns) do
    scaffold = assigns.scaffold
    starters = TakeScaffold.starters()
    has_chain? = not is_nil(scaffold) and scaffold.active_steps > 0 and scaffold.input != ""
    dirty? = not TakeScaffold.same_input?(assigns.take_text, scaffold)
    can_create? = dirty? and TakeScaffold.normalized_length(assigns.take_text) >= 5
    can_save? = has_chain? and not dirty?
    scaffold_input = if(scaffold, do: scaffold.input, else: "")

    encoded = URI.encode_www_form(scaffold_input)
    api_url = PublicDocuments.url("/api/v1/takes/scaffold?take=#{encoded}")
    curl_cmd = "curl -fsS '#{api_url}'"

    mcp_call =
      Jason.encode!(%{
        jsonrpc: "2.0",
        id: 1,
        method: "tools/call",
        params: %{name: "takes_scaffold", arguments: %{input: %{take: scaffold_input}}}
      })

    tokens_down = LiveQuotes.enrich_tokens(if(scaffold, do: scaffold.tokens_down, else: []))
    tokens_up = LiveQuotes.enrich_tokens(if(scaffold, do: scaffold.tokens_up, else: []))

    assigns =
      assign(assigns,
        starters: starters,
        dirty?: dirty?,
        can_create?: can_create?,
        can_save?: can_save?,
        preview: preview(scaffold, has_chain?, assigns.studio?),
        tokens_down: tokens_down,
        tokens_up: tokens_up,
        curl_cmd: curl_cmd,
        mcp_call: mcp_call
      )

    ~H"""
    <div id={@id} class="take-workbench">
      <form
        id={"#{@id}-form"}
        class="take-prompt"
        phx-submit="scaffold_take"
        phx-change="type_take"
        phx-target={@target}
        phx-hook=".TakePromptKeys"
      >
        <label class="visually-hidden" for={"#{@id}-input"}>
          Write a Take in plain English
        </label>
        <textarea
          id={"#{@id}-input"}
          name="take"
          rows="3"
          maxlength="1000"
          class="take-prompt__input"
          placeholder="What might happen, and why?"
          phx-debounce="50"
        >{@take_text}</textarea>

        <div class="take-prompt__bar">
          <div class="take-prompt__starters" role="group" aria-label="Example Takes">
            <button
              :for={starter <- @starters}
              id={"#{@id}-starter-#{starter.id}"}
              type="button"
              class="take-starter"
              aria-pressed={to_string(String.trim(@take_text) == starter.take)}
              phx-click="pick_starter"
              phx-value-id={starter.id}
              phx-target={@target}
            >
              {starter.label}
            </button>
          </div>

          <button
            :if={@dirty?}
            id={"#{@id}-submit"}
            type="submit"
            class="take-submit"
            disabled={not @can_create?}
          >
            <span>Create and view</span>
            <Icons.icon name="arrow-right" class="take-submit__icon" />
          </button>
        </div>
      </form>

      <section
        :if={@scaffold}
        id={"#{@id}-result"}
        class={["take-result", @dirty? && "take-result--stale"]}
        aria-labelledby={"#{@id}-result-title"}
        aria-live="polite"
      >
        <header class="take-result__head">
          <div class="take-result__heading">
            <h2 id={"#{@id}-result-title"} class="take-result__title">{@scaffold.title}</h2>
            <p
              :if={@studio? || @scaffold.active_steps < @scaffold.total_steps}
              class="take-result__meta"
            >
              <span>
                {Format.int(@scaffold.active_steps)} of {Format.count(
                  @scaffold.total_steps,
                  "step",
                  "steps"
                )} active
              </span>
              <button
                :if={@scaffold.active_steps < @scaffold.total_steps}
                id={"#{@id}-reset-steps"}
                type="button"
                class="take-reset"
                phx-click="reset_scaffold_steps"
                phx-target={@target}
              >
                Reset
              </button>
            </p>
          </div>

          <div class="take-result__actions">
            <%= if @signed_in? do %>
              <button
                id={"#{@id}-save-chain"}
                type="button"
                class="take-action take-action--primary"
                disabled={not @can_save?}
                phx-click={@save_event}
                phx-target={@target}
                phx-disable-with="Saving…"
              >
                Save C&amp;E Chain
              </button>
            <% else %>
              <button
                id={"#{@id}-sign-in"}
                type="button"
                class="take-action take-action--primary"
                disabled={not @can_save?}
                data-account-target="sign-in"
                data-pending-take={@scaffold.input}
                data-pending-draft={if @studio?, do: DraftMap.handoff(@scaffold)}
                phx-hook=".TakeHandoff"
              >
                Sign in to save
              </button>
            <% end %>
          </div>
        </header>

        <p :if={@notice} class="take-result__notice" role="status">{@notice}</p>

        <p :if={@studio? && @dirty?} class="draft-pending" role="status">
          Showing the previous draft. Creating a new map replaces its steps and branches.
        </p>
        <DraftMap.composer :if={@studio?} scaffold={@scaffold} target={@target} id={@id <> "-canvas"} />

        <div :if={!@studio?} class="take-visual">
          <ol id={"#{@id}-steps"} class="take-chain" aria-label="Scaffolded Cause & Effect Chain">
            <li :for={step <- @scaffold.steps} class="take-chain__item">
              <button
                id={"#{@id}-step-#{step.id}"}
                type="button"
                class={["take-step", !step.active? && "take-step--muted"]}
                data-direction={step.direction}
                aria-pressed={to_string(step.active?)}
                phx-click="toggle_scaffold_step"
                phx-value-id={step.id}
                phx-target={@target}
              >
                <span class="take-step__top">
                  <span class="take-step__role">{step.role_label}</span>
                  <span :if={step.direction != :neutral} class="take-step__dir" aria-hidden="true">
                    {if step.direction == :up, do: "↑", else: "↓"}
                  </span>
                </span>
                <span class="take-step__label">{step.label}</span>
                <span :if={distinct_detail?(step.label, step.text)} class="take-step__detail">
                  {step.text}
                </span>
              </button>
            </li>
          </ol>

          <GraphViews.preview :if={@preview} id={@id <> "-canvas"} graph={@preview} draft={@id} />
        </div>

        <div id={"#{@id}-impact"} class="take-impact">
          <p
            :if={@scaffold.active_steps == 0}
            id={"#{@id}-muted-empty"}
            class="take-muted-empty"
          >
            All steps are turned off. Restore a step above or
            <button
              type="button"
              class="take-reset"
              phx-click="reset_scaffold_steps"
              phx-target={@target}
            >
              reset
            </button>
            to bring the steps back.
          </p>

          <section
            :if={@scaffold.active_steps > 0 && @scaffold.tokens != []}
            class="take-panel"
            aria-labelledby={"#{@id}-tokens-title"}
          >
            <h3 id={"#{@id}-tokens-title"} class="take-panel__title">Affected onchain tokens</h3>

            <div :if={@tokens_down != []} id={"#{@id}-tokens-down"} class="take-token-group">
              <p class="take-token-group__label take-token-group__label--down">Down ↓</p>
              <ul class="take-tokens">
                <li
                  :for={token <- @tokens_down}
                  class={["take-token", !token.active? && "take-token--muted"]}
                >
                  <div class="take-token__head">
                    <span class="take-token__symbol">{token.symbol}</span>
                    <span class="take-token__name">{token.name}</span>
                    <span :if={Map.get(token, :live_price)} class="take-token__live">
                      {token.live_price}
                      <span class={[
                        "signal-marker__delta",
                        "signal-marker__delta--#{token.live_delta_dir}"
                      ]}>
                        {token.live_delta}
                      </span>
                    </span>
                    <span class="take-token__venue">{Map.get(token, :live_venue, token.venue)}</span>
                  </div>
                  <p class="take-token__why">{token.why}</p>
                </li>
              </ul>
            </div>

            <div :if={@tokens_up != []} id={"#{@id}-tokens-up"} class="take-token-group">
              <p class="take-token-group__label take-token-group__label--up">Up ↑</p>
              <ul class="take-tokens">
                <li
                  :for={token <- @tokens_up}
                  class={["take-token", !token.active? && "take-token--muted"]}
                >
                  <div class="take-token__head">
                    <span class="take-token__symbol">{token.symbol}</span>
                    <span class="take-token__name">{token.name}</span>
                    <span :if={Map.get(token, :live_price)} class="take-token__live">
                      {token.live_price}
                      <span class={[
                        "signal-marker__delta",
                        "signal-marker__delta--#{token.live_delta_dir}"
                      ]}>
                        {token.live_delta}
                      </span>
                    </span>
                    <span class="take-token__venue">{Map.get(token, :live_venue, token.venue)}</span>
                  </div>
                  <p class="take-token__why">{token.why}</p>
                </li>
              </ul>
            </div>

            <p :if={@scaffold.sector_note} class="take-panel__note">{@scaffold.sector_note}</p>
          </section>

          <section
            :if={@scaffold.active_steps > 0 && @scaffold.predictions != []}
            class="take-panel"
            aria-labelledby={"#{@id}-predictions-title"}
          >
            <h3 id={"#{@id}-predictions-title"} class="take-panel__title">Affected predictions</h3>
            <ul id={"#{@id}-predictions"} class="take-predictions">
              <li
                :for={pred <- @scaffold.predictions}
                class={["take-prediction", !pred.active? && "take-prediction--muted"]}
              >
                <div class="take-prediction__head">
                  <span class={["take-prediction__side", "take-prediction__side--#{pred.direction}"]}>
                    {if pred.latest_price,
                      do: MarketPrice.figure(pred.latest_price, Map.get(pred, :unit) || :percent),
                      else: pred.side_label}
                  </span>
                  <%= if pred.market_id do %>
                    <.link navigate={pred.search_url} class="take-prediction__link">
                      {pred.question}
                    </.link>
                  <% else %>
                    <a
                      href={pred.search_url}
                      target="_blank"
                      rel="noopener noreferrer"
                      class="take-prediction__link"
                    >
                      {pred.question}
                      <Icons.icon name="arrow-up-right" class="take-prediction__ext" />
                    </a>
                  <% end %>
                </div>
                <p class="take-prediction__why">{pred.why}</p>
              </li>
            </ul>
          </section>
        </div>

        <footer class="take-feeds">
          <div :if={@scaffold.feeds != []} class="take-feeds__list">
            <span class="take-feeds__label">Feeds</span>
            <ul id={"#{@id}-feeds"} class="take-feeds__items">
              <li :for={feed <- @scaffold.feeds}>
                <.link navigate={~p"/inventory"} title={feed.why}>{feed.name}</.link>
              </li>
            </ul>
          </div>

          <details
            :if={@show_agent_disclosure?}
            id={"#{@id}-agent-jit"}
            class="take-jit"
            phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["open"])}
          >
            <summary>Use with your agent</summary>
            <div class="take-jit__body">
              <p :if={@studio?}>
                These commands use your starting question. Edits and new branches stay in your draft.
              </p>
              <p>
                Agents can scaffold any plain-English Take over HTTP, CLI, MCP, or WebMCP using <code>takes_scaffold</code>.
              </p>
              <div class="take-jit__commands">
                <Primitives.copy_button
                  id={"#{@id}-copy-http"}
                  text={@curl_cmd}
                  variant="quiet"
                >
                  Copy HTTP
                </Primitives.copy_button>
                <Primitives.copy_button
                  id={"#{@id}-copy-mcp"}
                  text={@mcp_call}
                  variant="quiet"
                >
                  Copy MCP
                </Primitives.copy_button>
              </div>
            </div>
          </details>
        </footer>
      </section>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".TakePromptKeys">
        export default {
          mounted() {
            const area = this.el.querySelector("textarea")
            if (area) {
              area.addEventListener("keydown", (event) => {
                if ((event.metaKey || event.ctrlKey) && event.key === "Enter") {
                  const submit = this.el.querySelector("button[type='submit']")
                  if (submit && !submit.disabled) {
                    event.preventDefault()
                    this.el.requestSubmit()
                  }
                }
              })
            }

            this.handleEvent("workbench-created", ({id}) => {
              if (this.el.id !== `${id}-form`) return
              const result = document.getElementById(`${id}-result`)
              if (!result) return
              const rect = result.getBoundingClientRect()
              if (rect.top < 0 || rect.top > window.innerHeight * 0.62) {
                const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches
                result.scrollIntoView({behavior: reduce ? "auto" : "smooth", block: "nearest"})
              }
            })
          }
        }
      </script>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".TakeHandoff">
        export default {
          mounted() {
            const key = "chainagent:pending-take"
            if (this.el.dataset.pendingTake !== undefined) {
              this.el.addEventListener("click", () => {
                const text = this.el.dataset.pendingTake || ""
                try {
                  const draft = JSON.parse(this.el.dataset.pendingDraft || "{}")
                  sessionStorage.setItem(key, JSON.stringify({take: text, at: Date.now(), ...draft}))
                } catch {}
              })
            }
          }
        }
      </script>
    </div>
    """
  end

  attr :id, :string, default: "chain-impact"
  attr :impact, :map, required: true

  @doc "Compact affected predictions, onchain tokens, and watching feeds panel for `/chains/:id`."
  def chain_impact(assigns) do
    tokens_down = LiveQuotes.enrich_tokens(Enum.take(assigns.impact.tokens_down, 4))
    tokens_up = LiveQuotes.enrich_tokens(Enum.take(assigns.impact.tokens_up, 4))
    assigns = assign(assigns, tokens_down: tokens_down, tokens_up: tokens_up)

    ~H"""
    <section id={@id} class="chain-impact" aria-labelledby={"#{@id}-title"}>
      <header class="chain-impact__head">
        <h2 id={"#{@id}-title"}>Affected predictions &amp; onchain tokens</h2>
        <.link navigate={~p"/inventory"} class="chain-impact__feeds-link">
          Data feeds →
        </.link>
      </header>
      <div class="take-impact">
        <div class="take-panel">
          <h3 class="take-panel__title">Onchain tokens</h3>
          <div :if={@tokens_down != []} class="take-token-group">
            <p class="take-token-group__label take-token-group__label--down">Down ↓</p>
            <ul class="take-tokens">
              <li :for={token <- @tokens_down} class="take-token">
                <div class="take-token__head">
                  <span class="take-token__symbol">{token.symbol}</span>
                  <span class="take-token__name">{token.name}</span>
                  <span :if={Map.get(token, :live_price)} class="take-token__live">
                    {token.live_price}
                    <span class={[
                      "signal-marker__delta",
                      "signal-marker__delta--#{token.live_delta_dir}"
                    ]}>
                      {token.live_delta}
                    </span>
                  </span>
                  <span class="take-token__venue">{Map.get(token, :live_venue, token.venue)}</span>
                </div>
                <p class="take-token__why">{token.why}</p>
              </li>
            </ul>
          </div>
          <div :if={@tokens_up != []} class="take-token-group">
            <p class="take-token-group__label take-token-group__label--up">Up ↑</p>
            <ul class="take-tokens">
              <li :for={token <- @tokens_up} class="take-token">
                <div class="take-token__head">
                  <span class="take-token__symbol">{token.symbol}</span>
                  <span class="take-token__name">{token.name}</span>
                  <span :if={Map.get(token, :live_price)} class="take-token__live">
                    {token.live_price}
                    <span class={[
                      "signal-marker__delta",
                      "signal-marker__delta--#{token.live_delta_dir}"
                    ]}>
                      {token.live_delta}
                    </span>
                  </span>
                  <span class="take-token__venue">{Map.get(token, :live_venue, token.venue)}</span>
                </div>
                <p class="take-token__why">{token.why}</p>
              </li>
            </ul>
          </div>
        </div>

        <div class="take-panel">
          <h3 class="take-panel__title">Predictions &amp; feeds</h3>
          <ul class="take-predictions">
            <li :for={pred <- Enum.take(@impact.predictions, 3)} class="take-prediction">
              <div class="take-prediction__head">
                <span class={["take-prediction__side", "take-prediction__side--#{pred.direction}"]}>
                  {pred.side_label}
                </span>
                <a
                  href={pred.search_url}
                  target="_blank"
                  rel="noopener noreferrer"
                  class="take-prediction__link"
                >
                  {pred.question}
                </a>
              </div>
              <p class="take-prediction__why">{pred.why}</p>
            </li>
          </ul>
          <p :if={@impact.feeds != []} class="take-panel__note">
            Feeds: {Enum.map_join(@impact.feeds, " · ", & &1.name)}
          </p>
        </div>
      </div>
    </section>
    """
  end

  defp preview(scaffold, true, false),
    do: scaffold |> TakeScaffold.preview_chain() |> ResearchDesk.preview()

  defp preview(_scaffold, _has_chain?, _studio?), do: nil

  defp distinct_detail?(label, text) do
    normalize = fn s ->
      s |> to_string() |> String.trim() |> String.trim_trailing(".") |> String.downcase()
    end

    clean_text = normalize.(text)
    clean_text != "" and clean_text != normalize.(label)
  end
end
