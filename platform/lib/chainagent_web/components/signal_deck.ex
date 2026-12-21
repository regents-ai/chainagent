defmodule ChainagentWeb.Components.SignalDeck do
  @moduledoc """
  Restrained multi-column Signal Deck for scanning live streams side by side,
  shaping each lane with include, exclude, and highlight keywords, and routing
  evidence directly onto a Cause & Effect Chain as Agree or Disagree.
  """

  use Phoenix.Component
  use ChainagentWeb, :verified_routes

  alias ChainagentWeb.Components.{ChainParts, SignalParts}
  alias ChainagentWeb.Format
  alias Regent.{Icons, Primitives}

  attr :id, :string, required: true
  attr :actor, :map, default: nil
  attr :presets, :list, required: true
  attr :active_preset, :string, required: true
  attr :shared_deck_name, :string, default: nil
  attr :columns, :list, required: true
  attr :unsaved_count, :integer, default: 0
  attr :total_highlights, :integer, default: 0
  attr :my_chains, :list, default: []
  attr :call_chain_id, :string, default: nil
  attr :target_chain_query, :string, default: ""
  attr :routed_signals, :map, default: %{}
  attr :open_shaper_id, :string, default: nil
  attr :pulling_ids, :any, required: true
  attr :refreshing_all?, :boolean, default: false
  attr :share_url, :string, required: true
  attr :share_json, :string, required: true
  attr :import_draft, :string, default: ""
  attr :deck_notice, :string, default: nil
  attr :deck_error, :string, default: nil
  attr :myself, :any, required: true

  def deck(assigns) do
    ~H"""
    <section id={@id} class="signal-deck" aria-label="Signal Deck">
      <div class="signal-deck__bar">
        <div
          id={"#{@id}-presets"}
          class="board-pills signal-deck__presets"
          role="group"
          aria-label="Deck presets"
        >
          <button
            :for={preset <- @presets}
            id={"#{@id}-preset-#{preset.key}"}
            type="button"
            aria-pressed={to_string(@active_preset == preset.key)}
            phx-click="deck_preset"
            phx-value-preset={preset.key}
            phx-target={@myself}
          >
            {preset.label}
          </button>
          <button
            :if={@shared_deck_name}
            id={"#{@id}-preset-shared"}
            type="button"
            aria-pressed={to_string(@active_preset == "shared")}
            phx-click="deck_preset"
            phx-value-preset="shared"
            phx-target={@myself}
          >
            Shared: {Format.truncate(@shared_deck_name, 26)}
          </button>
        </div>

        <div class="signal-deck__actions">
          <label class="inventory-chip-btn" id={"#{@id}-compact"} phx-update="ignore">
            <input type="checkbox" class="deck-compact" /> Compact
          </label>

          <.link id={"#{@id}-open-desk"} patch={~p"/desk"} class="inventory-chip-btn">
            Strategy Desk
          </.link>

          <button
            :if={@actor && @unsaved_count > 0}
            id={"#{@id}-save-preset"}
            type="button"
            class="inventory-chip-btn signal-deck__save-btn"
            phx-click="deck_save_active"
            phx-target={@myself}
          >
            <Icons.icon name="plus" /> Save deck ({Format.count(@unsaved_count, "feed", "feeds")})
          </button>

          <button
            :if={@actor}
            id={"#{@id}-refresh-all"}
            type="button"
            class="inventory-chip-btn"
            phx-click="deck_refresh_all"
            phx-target={@myself}
            disabled={@refreshing_all?}
            aria-busy={to_string(@refreshing_all?)}
          >
            <Icons.icon name="rotate-ccw" />
            {if @refreshing_all?, do: "Refreshing…", else: "Refresh all"}
          </button>

          <details id={"#{@id}-share-drawer"} class="signal-deck__share">
            <summary class="inventory-chip-btn">Share / Import</summary>
            <div class="signal-deck__share-panel">
              <p class="board-meta">
                Shares public catalog feeds and keyword rules only. Private feeds are never included.
              </p>
              <div class="signal-deck__share-copy">
                <Primitives.copy_button
                  id={"#{@id}-copy-link"}
                  text={@share_url}
                  variant="quiet"
                  aria-label="Copy shareable deck link"
                >
                  Copy deck link
                </Primitives.copy_button>
                <Primitives.copy_button
                  id={"#{@id}-copy-json"}
                  text={@share_json}
                  variant="quiet"
                  aria-label="Copy deck JSON"
                >
                  Copy JSON
                </Primitives.copy_button>
              </div>
              <form
                id={"#{@id}-import-form"}
                class="signal-deck__import-form"
                phx-submit="deck_import"
                phx-target={@myself}
              >
                <label for={"#{@id}-import-input"} class="board-meta">
                  Import deck link or JSON
                </label>
                <textarea
                  id={"#{@id}-import-input"}
                  name="payload"
                  rows="2"
                  placeholder="Paste a shared /feed?tab=deck&deck=... link or deck JSON"
                >{@import_draft}</textarea>
                <div class="signal-deck__import-actions">
                  <button type="submit" class="inventory-chip-btn">Load deck</button>
                </div>
              </form>
            </div>
          </details>

          <.link navigate={~p"/inventory"} class="inventory-chip-btn inventory-chip-btn--quiet">
            Manage feeds →
          </.link>
        </div>
      </div>

      <div class="signal-deck__context">
        <%= cond do %>
          <% is_nil(@actor) -> %>
            <p class="signal-deck__hint">
              <button
                type="button"
                class="signal-router__signin"
                data-account-target="sign-in"
              >
                Sign in
              </button>
              to save feeds, keep per-lane keyword filters, and send Agree or Disagree to your C&amp;E Chains.
            </p>
          <% @my_chains == [] -> %>
            <p class="signal-deck__hint">
              <.link navigate={~p"/app/chains"}>Create a C&amp;E Chain</.link>
              to send any item below as Agree or Disagree.
            </p>
          <% length(@my_chains) <= 20 -> %>
            <form
              id={"#{@id}-target-chain-form"}
              class="signal-deck__target"
              phx-change="pick_default_signal_chain"
              phx-target={@myself}
            >
              <label for={"#{@id}-target-chain"} class="board-meta">
                Route to
              </label>
              <select
                id={"#{@id}-target-chain"}
                name="chain_id"
                class="signal-router__select"
              >
                <option
                  :for={chain <- @my_chains}
                  value={chain.id}
                  selected={chain.id == @call_chain_id}
                >
                  {Format.truncate(chain.title, 60)}
                </option>
              </select>
            </form>
          <% true -> %>
            <SignalParts.chain_target_bar
              id={"#{@id}-chain-bar"}
              my_chains={@my_chains}
              selected_chain_id={@call_chain_id}
              query={@target_chain_query}
              myself={@myself}
            />
        <% end %>

        <span :if={@total_highlights > 0} id={"#{@id}-highlight-total"} class="signal-deck__matches">
          {Format.count(@total_highlights, "highlighted match", "highlighted matches")}
        </span>
      </div>

      <p :if={@deck_notice} id={"#{@id}-notice"} class="signal-notice" role="status">
        {@deck_notice}
      </p>
      <p :if={@deck_error} id={"#{@id}-error"} class="signal-notice signal-notice--error" role="alert">
        {@deck_error}
      </p>

      <div id={"#{@id}-board"} class="signal-deck__board" role="region" aria-label="Deck columns">
        <.lane
          :for={column <- @columns}
          column={column}
          actor={@actor}
          can_route?={not is_nil(@actor) and @my_chains != []}
          call_chain_id={@call_chain_id}
          routed_signals={@routed_signals}
          shaper_open?={@open_shaper_id == column.id}
          pulling?={
            not is_nil(column.user_feed_id) and MapSet.member?(@pulling_ids, column.user_feed_id)
          }
          myself={@myself}
        />
      </div>
    </section>
    """
  end

  defp lane(%{column: %{collapsed?: true}} = assigns) do
    dom_key = lane_dom_key(assigns.column.id)
    assigns = assign(assigns, :dom_key, dom_key)

    ~H"""
    <section
      id={"deck-col-#{@dom_key}"}
      class={["deck-col deck-col--collapsed", @column.pinned? && "deck-col--pinned"]}
      data-lane-id={@column.id}
      data-catalog-key={@column.catalog_key}
      aria-label={@column.title}
    >
      <button
        id={"deck-expand-#{@dom_key}"}
        type="button"
        class="deck-col__strip"
        phx-click="deck_toggle_collapse"
        phx-value-lane={@column.id}
        phx-target={@myself}
        aria-expanded="false"
        title={"Expand #{@column.title}"}
      >
        <Icons.icon name="maximize-2" />
        <span class="deck-col__strip-title">{@column.title}</span>
        <span class="deck-col__count">{Format.int(@column.shown_count)}</span>
      </button>
    </section>
    """
  end

  defp lane(assigns) do
    dom_key = lane_dom_key(assigns.column.id)
    assigns = assign(assigns, :dom_key, dom_key)

    ~H"""
    <section
      id={"deck-col-#{@dom_key}"}
      class={["deck-col", @column.pinned? && "deck-col--pinned"]}
      data-lane-id={@column.id}
      data-catalog-key={@column.catalog_key}
      aria-labelledby={"deck-col-title-#{@dom_key}"}
    >
      <header class="deck-col__head">
        <div class="deck-col__titles">
          <div class="deck-col__title-row">
            <h3 id={"deck-col-title-#{@dom_key}"} class="deck-col__title" title={@column.title}>
              {@column.title}
            </h3>
            <span :if={@column.visibility == :private} class="deck-col__private">
              <Icons.icon name="lock" />Private
            </span>
          </div>
          <p class="deck-col__sub">
            <span>{@column.subtitle}</span>
            <span aria-hidden="true">·</span>
            <span class="deck-col__count" aria-label="Visible items">
              {count_label(@column.shown_count, @column.total_count)}
            </span>
            <span :if={@column.highlight_count > 0} class="deck-col__hits">
              · {Format.count(@column.highlight_count, "match", "matches")}
            </span>
          </p>
        </div>

        <div class="deck-col__tools">
          <button
            id={"deck-pin-#{@dom_key}"}
            type="button"
            class={["deck-col__tool", @column.pinned? && "deck-col__tool--active"]}
            aria-pressed={to_string(@column.pinned?)}
            phx-click="deck_toggle_pin"
            phx-value-lane={@column.id}
            phx-value-feed-id={@column.user_feed_id || ""}
            phx-target={@myself}
            title={if @column.pinned?, do: "Unpin column", else: "Pin column first"}
          >
            <Icons.icon name="arrow-up" />
            <span class="visually-hidden">
              {if @column.pinned?, do: "Unpin", else: "Pin"}
            </span>
          </button>

          <button
            id={"deck-shape-toggle-#{@dom_key}"}
            type="button"
            class={[
              "deck-col__tool",
              (@shaper_open? or @column.has_rules?) && "deck-col__tool--active"
            ]}
            aria-expanded={to_string(@shaper_open?)}
            aria-controls={"deck-shaper-#{@dom_key}"}
            phx-click="deck_toggle_shaper"
            phx-value-lane={@column.id}
            phx-target={@myself}
            title="Keyword rules (include, exclude, highlight)"
          >
            <Icons.icon name="layers" />
            <span class="visually-hidden">Keyword rules</span>
          </button>

          <button
            :if={@column.user_feed_id}
            id={"deck-pull-#{@dom_key}"}
            type="button"
            class="deck-col__tool"
            phx-click="deck_pull_feed"
            phx-value-feed-id={@column.user_feed_id}
            phx-target={@myself}
            disabled={@pulling?}
            aria-busy={to_string(@pulling?)}
            title="Pull latest entries"
          >
            <Icons.icon name="rotate-ccw" />
            <span class="visually-hidden">Pull latest entries</span>
          </button>

          <button
            id={"deck-collapse-#{@dom_key}"}
            type="button"
            class="deck-col__tool"
            phx-click="deck_toggle_collapse"
            phx-value-lane={@column.id}
            phx-target={@myself}
            aria-expanded="true"
            title={"Collapse #{@column.title}"}
          >
            <Icons.icon name="minimize-2" />
            <span class="visually-hidden">Collapse</span>
          </button>
        </div>
      </header>

      <form
        :if={@shaper_open?}
        id={"deck-shaper-#{@dom_key}"}
        class="deck-col__shaper"
        phx-submit="deck_save_shaper"
        phx-target={@myself}
      >
        <input type="hidden" name="lane" value={@column.id} />
        <input type="hidden" name="feed_id" value={@column.user_feed_id || ""} />
        <label>
          <span>Include (show only matching)</span>
          <input
            type="text"
            name="include_keywords"
            value={@column.include_keywords}
            maxlength="400"
            placeholder="etf, hbm4, rate cut"
            autocomplete="off"
          />
        </label>
        <label>
          <span>Exclude (hide matching)</span>
          <input
            type="text"
            name="exclude_keywords"
            value={@column.exclude_keywords}
            maxlength="400"
            placeholder="sponsored, podcast"
            autocomplete="off"
          />
        </label>
        <label>
          <span>Highlight (flag &amp; count)</span>
          <input
            type="text"
            name="highlight_keywords"
            value={@column.highlight_keywords}
            maxlength="400"
            placeholder="exploit, fomc, fusaka"
            autocomplete="off"
          />
        </label>
        <div class="deck-col__shaper-actions">
          <button type="submit" class="inventory-chip-btn">
            {if @column.user_feed_id && @actor, do: "Save rules", else: "Apply"}
          </button>
          <button
            type="button"
            class="inventory-chip-btn inventory-chip-btn--quiet"
            phx-click="deck_clear_shaper"
            phx-value-lane={@column.id}
            phx-value-feed-id={@column.user_feed_id || ""}
            phx-target={@myself}
          >
            Clear
          </button>
        </div>
      </form>

      <form
        id={"deck-filter-#{@dom_key}"}
        class="deck-col__filter"
        role="search"
        phx-change="deck_filter_lane"
        phx-submit="deck_filter_lane"
        phx-target={@myself}
      >
        <input type="hidden" name="lane" value={@column.id} />
        <label class="visually-hidden" for={"deck-filter-input-#{@dom_key}"}>
          Filter {@column.title}
        </label>
        <input
          id={"deck-filter-input-#{@dom_key}"}
          type="search"
          name="q"
          value={@column.query}
          maxlength="80"
          placeholder="Filter this lane…"
          autocomplete="off"
          phx-debounce="180"
        />
      </form>

      <p :if={@column.has_rules?} class="deck-col__rules-summary">
        <span :if={@column.include_keywords != ""}>Only: {@column.include_keywords}</span>
        <span :if={@column.exclude_keywords != ""}>Hide: {@column.exclude_keywords}</span>
        <span :if={@column.highlight_keywords != ""}>Flag: {@column.highlight_keywords}</span>
      </p>

      <div class="deck-col__body">
        <p :if={@column.items == []} class="deck-col__empty">
          {empty_column_copy(@column)}
        </p>

        <ol :if={@column.items != []} class="deck-col__list">
          <li
            :for={item <- @column.items}
            id={"deck-item-#{@dom_key}-#{lane_dom_key(item.id)}"}
            class={["deck-item", item.highlighted? && "deck-item--highlighted"]}
          >
            <div class="deck-item__meta">
              <span class="deck-item__pub">{item.publisher}</span>
              <time
                :if={item.published_at}
                datetime={DateTime.to_iso8601(item.published_at)}
              >
                {Calendar.strftime(item.published_at, "%d %b · %H:%M UTC")}
              </time>
            </div>

            <h4 class="deck-item__title">
              <.link :if={item.source_id} navigate={~p"/sources/#{item.source_id}"}>
                {item.title}
              </.link>
              <a
                :if={!item.source_id}
                href={item.url}
                target="_blank"
                rel="noopener noreferrer nofollow ugc"
              >
                {item.title}
              </a>
            </h4>

            <p :if={item.summary} class="deck-item__summary">
              {Format.truncate(item.summary, 180)}
            </p>

            <div :if={item.source} class="deck-item__review">
              <span :if={item.source.label}>
                Jev · {elem(ChainParts.label_mark(item.source.label), 0)} / {ChainParts.label_reason(
                  item.source.label_reason
                )}
              </span>
              <SignalParts.hfs_scores source={item.source} />
            </div>

            <p :if={item.highlighted?} class="deck-item__match">
              Matched: {Enum.join(Enum.uniq(item.watchlist_matches ++ item.matched_keywords), " · ")}
            </p>

            <ul
              :if={item.price_markers != []}
              class="signal-markers__list signal-markers__list--compact"
            >
              <li :for={marker <- item.price_markers} class="signal-marker" data-venue={marker.venue}>
                <a
                  href={marker.url}
                  target="_blank"
                  rel="noopener noreferrer"
                  class="signal-marker__link"
                >
                  <span class="signal-marker__label">{marker.label}</span>
                  <span class="signal-marker__price">{marker.price_text}</span>
                  <span
                    :if={marker.delta_text}
                    class={["signal-marker__delta", "signal-marker__delta--#{marker.delta_dir}"]}
                  >
                    {marker.delta_text}
                  </span>
                </a>
                <.link
                  :if={marker.venue == :hyperliquid && marker_symbol(marker)}
                  patch={~p"/desk?mode=data&asset=#{marker_symbol(marker)}"}
                  class="deck-item__chart-link"
                >
                  Chart
                </.link>
              </li>
            </ul>

            <.item_route_bar
              :if={@can_route?}
              item={item}
              chain_id={@call_chain_id || item.suggested_chain_id}
              routed={Map.get(@routed_signals, item.source_id || item.id)}
              myself={@myself}
            />
          </li>
        </ol>
      </div>
    </section>
    """
  end

  defp item_route_bar(assigns) do
    ~H"""
    <div class="deck-item__foot">
      <div :if={@routed} class="signal-router__done" role="status">
        <span class={["signal-router__stance", "signal-router__stance--#{@routed.bearing}"]}>
          {routed_label(@routed.bearing)}
        </span>
        <span :if={@routed.chain_title}>
          on
          <.link navigate={~p"/chains/#{@routed.chain_id}"}>{Format.truncate(@routed.chain_title, 34)}</.link>
        </span>
      </div>

      <div :if={!@routed} class="deck-item__actions" role="group" aria-label="Route signal">
        <button
          type="button"
          class="deck-item__btn deck-item__btn--agree"
          phx-click="deck_route_item"
          phx-value-kind={@item.route_kind}
          phx-value-item={@item.source_id || @item.feed_item_id}
          phx-value-key={@item.source_id || @item.id}
          phx-value-chain={@chain_id}
          phx-value-stance="agree"
          phx-target={@myself}
        >
          Agree
        </button>
        <button
          type="button"
          class="deck-item__btn deck-item__btn--disagree"
          phx-click="deck_route_item"
          phx-value-kind={@item.route_kind}
          phx-value-item={@item.source_id || @item.feed_item_id}
          phx-value-key={@item.source_id || @item.id}
          phx-value-chain={@chain_id}
          phx-value-stance="disagree"
          phx-target={@myself}
        >
          Disagree
        </button>
        <button
          type="button"
          class="deck-item__btn deck-item__btn--skip"
          phx-click="deck_route_item"
          phx-value-kind={@item.route_kind}
          phx-value-item={@item.source_id || @item.feed_item_id}
          phx-value-key={@item.source_id || @item.id}
          phx-value-chain={@chain_id}
          phx-value-stance="skip"
          phx-target={@myself}
        >
          Skip
        </button>
      </div>
    </div>
    """
  end

  defp count_label(shown, total) when shown == total, do: Format.int(shown)
  defp count_label(shown, total), do: "#{Format.int(shown)} / #{Format.int(total)}"

  defp empty_column_copy(%{total_count: total}) when total > 0,
    do: "All #{Format.int(total)} items are hidden by this lane's filter."

  defp empty_column_copy(%{user_feed_id: id}) when is_binary(id),
    do: "No entries pulled yet. Click refresh above or wait for the next 15-minute sweep."

  defp empty_column_copy(_column),
    do: "No recent items in this lane yet."

  defp lane_dom_key(id) when is_binary(id),
    do: String.replace(id, ~r/[^a-zA-Z0-9_-]/, "-")

  defp routed_label(:supports), do: "Agree"
  defp routed_label(:contradicts), do: "Disagree"
  defp routed_label(:skipped), do: "Skipped"
  defp routed_label(_), do: "Saved"

  defp marker_symbol(%{symbol: sym}) when is_binary(sym) and sym != "", do: sym

  defp marker_symbol(%{label: label}) when is_binary(label) do
    case String.split(String.trim(label), ~r/\s+/, parts: 2) do
      [sym | _] when byte_size(sym) in 2..10 -> String.upcase(sym)
      _ -> nil
    end
  end

  defp marker_symbol(_), do: nil
end
