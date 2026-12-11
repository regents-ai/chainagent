defmodule ChainagentWeb.WatchlistAlertsLive do
  @moduledoc """
  Reusable LiveComponent for managing an owner's private **Wallet Watchlist**
  (with keyless Hyperliquid + Polymarket wallet sync) and **Threshold Alerts &
  HTTPS Webhooks** (`price_above`, `price_below`, `chain_disputed`, `watchlist_signal`).

  Renders in two modes:
  - `mode: :full` on `/account/wallets` (complete watchlist + alerts + deliveries)
  - `mode: :chain` on `/chains/:id` (compact collapsible disclosure pre-filled for the chain)
  """

  use ChainagentWeb, :live_component

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.{AlertEvaluator, LiveQuotes, MarketPrice, PushDispatcher, WalletSync}
  alias ChainagentWeb.Format
  alias ChainagentWeb.Live.Session
  alias Regent.{Icons, Primitives}

  @quick_tickers ~w(BTC ETH SOL HYPE LINK AAVE NVDA PLTR)
  @rule_kinds %{
    "price_below" => {:price_below, :hyperliquid},
    "price_above" => {:price_above, :hyperliquid},
    "pm_above" => {:price_above, :polymarket},
    "pm_below" => {:price_below, :polymarket},
    "chain_disputed" => {:chain_disputed, :chain},
    "watchlist_signal" => {:watchlist_signal, :lake}
  }

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(
       account: nil,
       actor: nil,
       mode: :full,
       chain: nil,
       live_markers: [],
       watchlist: [],
       my_chains: [],
       rules: [],
       deliveries: [],
       push_subs: [],
       push_dispatches: [],
       push_channel: "sms",
       push_cadence: "breaking",
       push_destination: "",
       push_topics: "",
       push_secret: "",
       push_preview_codes: %{},
       symbol_input: "",
       kind_input: "token",
       rule_kind: "price_below",
       rule_name: "",
       rule_symbol: "ETH",
       rule_chain_id: nil,
       rule_threshold: "",
       rule_webhook: "",
       rule_secret: "",
       notice: nil,
       error: nil,
       loaded_actor_id: nil,
       watchlist_limit: 25,
       rules_limit: 25,
       deliveries_limit: 8,
       push_subs_limit: 20,
       push_dispatches_limit: 6
     )}
  end

  @impl true
  def update(%{refresh: true}, socket) do
    {:ok, load_owner_data(socket)}
  end

  def update(assigns, socket) do
    account = assigns[:account]
    actor = account && Human.for_account(account)

    socket =
      socket
      |> assign(
        id: assigns.id,
        lease: assigns[:lease],
        account: account,
        actor: actor,
        mode: assigns[:mode] || :full,
        chain: assigns[:chain],
        live_markers: assigns[:live_markers] || []
      )
      |> maybe_apply_chain_defaults()
      |> maybe_load_actor(actor)

    {:ok, socket}
  end

  defp maybe_apply_chain_defaults(%{assigns: %{mode: :chain, chain: %{id: id} = chain}} = socket)
       when socket.assigns.rule_chain_id != id do
    default_sym =
      case Enum.find(socket.assigns.live_markers, &(&1.venue == :hyperliquid)) do
        %{label: sym} -> sym
        _ -> "ETH"
      end

    assign(socket,
      rule_kind: "chain_disputed",
      rule_chain_id: id,
      rule_symbol: default_sym,
      rule_threshold: "2",
      rule_name: "#{String.slice(chain.title || "Thesis", 0, 50)} disputed"
    )
  end

  defp maybe_apply_chain_defaults(socket), do: socket

  defp maybe_load_actor(socket, %{human_account_id: actor_id})
       when actor_id != socket.assigns.loaded_actor_id do
    socket |> assign(:loaded_actor_id, actor_id) |> load_owner_data()
  end

  defp maybe_load_actor(socket, _actor), do: socket

  defp take_account(socket, account),
    do: assign(socket, account: account, actor: Human.for_account(account))

  @impl true
  def handle_event("quick_watch", %{"symbol" => symbol}, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    case Research.add_watchlist_item(%{symbol: symbol, kind: :token, source: :manual},
           actor: actor
         ) do
      {:ok, item} ->
        {:noreply,
         socket
         |> assign(notice: "Watching #{item.symbol}.", error: nil)
         |> load_owner_data()}

      {:error, err} ->
        {:noreply, assign(socket, error: format_error(err), notice: nil)}
    end
  end

  def handle_event(
        "add_watch",
        %{"symbol" => symbol, "kind" => kind},
        %{assigns: %{actor: actor}} = socket
      )
      when not is_nil(actor) do
    kind_atom = parse_watch_kind(kind)

    case Research.add_watchlist_item(
           %{symbol: symbol, kind: kind_atom, source: :manual},
           actor: actor
         ) do
      {:ok, item} ->
        {:noreply,
         socket
         |> assign(
           symbol_input: "",
           notice: "Added #{item.symbol} to your watchlist.",
           error: nil
         )
         |> load_owner_data()}

      {:error, err} ->
        {:noreply, assign(socket, error: format_error(err), notice: nil)}
    end
  end

  def handle_event("remove_watch", %{"id" => id}, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    with {:ok, item} when not is_nil(item) <- Research.get_watchlist_item(id, actor: actor),
         :ok <- Research.remove_watchlist_item(item, actor: actor) do
      {:noreply,
       socket
       |> assign(notice: "Removed #{item.symbol} from your watchlist.", error: nil)
       |> load_owner_data()}
    else
      _ -> {:noreply, assign(socket, error: "Could not remove that watchlist item.", notice: nil)}
    end
  end

  def handle_event("sync_wallets", _params, %{assigns: %{account: account}} = socket)
      when not is_nil(account) do
    {:ok, summary} = WalletSync.sync_account(account)

    msg =
      cond do
        summary.wallets_checked == 0 ->
          "No verified 0x wallet linked yet. Add symbols manually below."

        summary.synced_count == 0 ->
          "Checked #{Format.count(summary.wallets_checked, "wallet", "wallets")} on Hyperliquid & Polymarket; no open positions found."

        true ->
          "Synced #{Format.count(summary.synced_count, "position", "positions")} from your wallet: #{Enum.join(summary.symbols, ", ")}."
      end

    {:noreply, socket |> assign(notice: msg, error: nil) |> load_owner_data()}
  end

  def handle_event("change_rule_form", params, socket) do
    {:noreply,
     assign(socket,
       rule_kind: params["rule_kind"] || socket.assigns.rule_kind,
       rule_name: params["name"] || socket.assigns.rule_name,
       rule_symbol: params["symbol"] || socket.assigns.rule_symbol,
       rule_chain_id: params["chain_id"] || socket.assigns.rule_chain_id,
       rule_threshold: params["threshold"] || socket.assigns.rule_threshold,
       rule_webhook: params["webhook_url"] || socket.assigns.rule_webhook,
       rule_secret: params["signing_secret"] || socket.assigns.rule_secret
     )}
  end

  def handle_event("create_alert", params, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    with {:ok, attrs} <- build_alert_attrs(params, socket),
         {:ok, rule} <- Research.create_alert_rule(attrs, actor: actor) do
      {:noreply,
       socket
       |> assign(
         rule_name: "",
         rule_threshold: "",
         rule_webhook: "",
         rule_secret: "",
         notice: "Alert \"#{rule.name}\" saved.",
         error: nil
       )
       |> load_owner_data()}
    else
      {:error, :invalid_threshold} ->
        {:noreply,
         assign(socket, error: "Enter a numeric threshold (for example 1350 or 65).", notice: nil)}

      {:error, err} ->
        {:noreply, assign(socket, error: format_error(err), notice: nil)}
    end
  end

  def handle_event("toggle_alert", %{"id" => id}, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    with {:ok, rule} when not is_nil(rule) <- Research.get_alert_rule(id, actor: actor),
         {:ok, updated} <-
           Research.toggle_alert_rule(rule, %{enabled: not rule.enabled}, actor: actor) do
      state_word = if updated.enabled, do: "resumed", else: "paused"

      {:noreply,
       socket
       |> assign(notice: "Alert \"#{updated.name}\" #{state_word}.", error: nil)
       |> load_owner_data()}
    else
      _ -> {:noreply, assign(socket, error: "Could not update that alert.", notice: nil)}
    end
  end

  def handle_event("test_alert", %{"id" => id}, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    with {:ok, rule} when not is_nil(rule) <- Research.get_alert_rule(id, actor: actor),
         {:ok, delivery} <- AlertEvaluator.test_rule(rule) do
      msg =
        if delivery.delivery_status == :pending,
          do: "Queued test webhook and in-app notification for \"#{rule.name}\".",
          else: "Sent test in-app notification for \"#{rule.name}\"."

      {:noreply, socket |> assign(notice: msg, error: nil) |> load_owner_data()}
    else
      _ -> {:noreply, assign(socket, error: "Could not send a test alert.", notice: nil)}
    end
  end

  def handle_event("remove_alert", %{"id" => id}, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    with {:ok, rule} when not is_nil(rule) <- Research.get_alert_rule(id, actor: actor),
         :ok <- Research.remove_alert_rule(rule, actor: actor) do
      {:noreply,
       socket
       |> assign(notice: "Deleted alert \"#{rule.name}\".", error: nil)
       |> load_owner_data()}
    else
      _ -> {:noreply, assign(socket, error: "Could not delete that alert.", notice: nil)}
    end
  end

  def handle_event("change_push_form", params, socket) do
    {:noreply,
     assign(socket,
       push_channel: params["channel"] || socket.assigns.push_channel,
       push_cadence: params["cadence"] || socket.assigns.push_cadence,
       push_destination: params["destination"] || socket.assigns.push_destination,
       push_topics: params["topics"] || socket.assigns.push_topics,
       push_secret: params["signing_secret"] || socket.assigns.push_secret
     )}
  end

  def handle_event("create_push", params, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    case PushDispatcher.subscribe(params, actor) do
      {:ok, %{subscription: sub, verify_code_preview: preview_code}} ->
        codes =
          if preview_code,
            do: Map.put(socket.assigns.push_preview_codes, sub.id, preview_code),
            else: socket.assigns.push_preview_codes

        msg =
          if sub.status == :active,
            do: "Push channel #{sub.destination_masked} saved and active.",
            else:
              "Push channel #{sub.destination_masked} saved. Enter the 6-digit confirmation code below."

        {:noreply,
         socket
         |> assign(
           push_destination: "",
           push_topics: "",
           push_secret: "",
           push_preview_codes: codes,
           notice: msg,
           error: nil
         )
         |> load_owner_data()}

      {:error, :rate_limited} ->
        {:noreply,
         assign(socket, error: "Too many push signup attempts. Try again shortly.", notice: nil)}

      {:error, msg} when is_binary(msg) ->
        {:noreply, assign(socket, error: msg, notice: nil)}

      {:error, _err} ->
        {:noreply,
         assign(socket,
           error: "Could not save that push channel. Check the destination format.",
           notice: nil
         )}
    end
  end

  def handle_event(
        "verify_push",
        %{"subscription_id" => id, "code" => code},
        %{assigns: %{actor: actor}} = socket
      )
      when not is_nil(actor) do
    with {:ok, sub} when not is_nil(sub) <- Research.get_push_subscription(id, actor: actor),
         {:ok, verified} <- PushDispatcher.verify(sub.id, code) do
      {:noreply,
       socket
       |> assign(
         push_preview_codes: Map.delete(socket.assigns.push_preview_codes, sub.id),
         notice: "Confirmed #{verified.destination_masked}. Push alerts are now active.",
         error: nil
       )
       |> load_owner_data()}
    else
      {:error, :rate_limited} ->
        {:noreply, assign(socket, error: "Too many tries. Try again in an hour.", notice: nil)}

      _ ->
        {:noreply, assign(socket, error: "Invalid confirmation code.", notice: nil)}
    end
  end

  def handle_event("test_push", %{"id" => id}, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    with {:ok, sub} when not is_nil(sub) <- Research.get_push_subscription(id, actor: actor),
         {:ok, _dispatch} <- PushDispatcher.send_test(sub) do
      {:noreply,
       socket
       |> assign(
         notice: "Dispatched live test push to #{sub.destination_masked}.",
         error: nil
       )
       |> load_owner_data()}
    else
      _ -> {:noreply, assign(socket, error: "Could not send a test push.", notice: nil)}
    end
  end

  def handle_event("toggle_push", %{"id" => id}, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    with {:ok, sub} when not is_nil(sub) <- Research.get_push_subscription(id, actor: actor),
         next_status <- if(sub.status == :active, do: :paused, else: :active),
         {:ok, updated} <-
           Research.set_push_subscription_status(sub, %{status: next_status}, actor: actor) do
      {:noreply,
       socket
       |> assign(
         notice: "#{updated.destination_masked} is now #{updated.status}.",
         error: nil
       )
       |> load_owner_data()}
    else
      _ -> {:noreply, assign(socket, error: "Could not update that push channel.", notice: nil)}
    end
  end

  def handle_event("remove_push", %{"id" => id}, %{assigns: %{actor: actor}} = socket)
      when not is_nil(actor) do
    with {:ok, sub} when not is_nil(sub) <- Research.get_push_subscription(id, actor: actor),
         :ok <- Research.remove_push_subscription(sub, actor: actor) do
      {:noreply,
       socket
       |> assign(notice: "Removed push channel #{sub.destination_masked}.", error: nil)
       |> load_owner_data()}
    else
      _ -> {:noreply, assign(socket, error: "Could not remove that push channel.", notice: nil)}
    end
  end

  def handle_event("show_more_section", %{"section" => section}, socket) do
    case section do
      "watchlist" -> {:noreply, update(socket, :watchlist_limit, &(&1 + 25))}
      "rules" -> {:noreply, update(socket, :rules_limit, &(&1 + 25))}
      "deliveries" -> {:noreply, update(socket, :deliveries_limit, &(&1 + 12))}
      "push_subs" -> {:noreply, update(socket, :push_subs_limit, &(&1 + 20))}
      "push_dispatches" -> {:noreply, update(socket, :push_dispatches_limit, &(&1 + 12))}
      _other -> {:noreply, socket}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp build_alert_attrs(params, socket) do
    {kind, venue} = resolve_rule_kind(params["rule_kind"] || socket.assigns.rule_kind)
    raw_threshold = String.trim(params["threshold"] || "")
    symbol = blank_to_nil(params["symbol"])
    chain_id = blank_to_nil(params["chain_id"]) || current_chain_id(socket)
    name = resolve_rule_name(params["name"], kind, venue, symbol, raw_threshold)

    with {:ok, threshold} <- parse_decimal(raw_threshold) do
      {:ok,
       %{
         name: name,
         kind: kind,
         venue: venue,
         symbol: if(kind == :chain_disputed, do: nil, else: symbol),
         chain_id: if(kind == :chain_disputed, do: chain_id, else: nil),
         threshold: threshold,
         webhook_url: blank_to_nil(params["webhook_url"]),
         signing_secret: blank_to_nil(params["signing_secret"])
       }}
    end
  end

  defp resolve_rule_kind(key), do: Map.get(@rule_kinds, key, {:price_below, :hyperliquid})
  defp current_chain_id(%{assigns: %{chain: %{id: id}}}), do: id
  defp current_chain_id(_socket), do: nil

  defp resolve_rule_name(raw, kind, venue, symbol, threshold) do
    case String.trim(raw || "") do
      "" -> default_rule_name(kind, venue, symbol, threshold)
      custom -> custom
    end
  end

  @impl true
  def render(%{mode: :chain} = assigns) do
    chain_rules =
      Enum.filter(assigns.rules, fn r ->
        (assigns.chain && r.chain_id == assigns.chain.id) or
          r.kind in [:price_above, :price_below]
      end)

    assigns = assign(assigns, :chain_rules, Enum.take(chain_rules, 6))

    ~H"""
    <div id={@id} class="chain-alerts-wrap">
      <details
        :if={@actor}
        id={"#{@id}-disclosure"}
        class="chain-alerts-disclosure"
        phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["open"])}
      >
        <summary class="chain-alerts-disclosure__summary">
          <Icons.icon name="bell" />
          <span>Alerts &amp; Webhooks</span>
          <span :if={@chain_rules != []} class="chain-alerts-disclosure__count">
            {Format.int(length(@chain_rules))}
          </span>
        </summary>

        <div class="chain-alerts-disclosure__body">
          <p :if={@notice} id={"#{@id}-notice"} class="signal-notice" role="status">{@notice}</p>
          <p :if={@error} id={"#{@id}-error"} class="signal-notice signal-notice--error" role="alert">
            {@error}
          </p>

          <.alert_form
            id={"#{@id}-form"}
            rule_kind={@rule_kind}
            rule_name={@rule_name}
            rule_symbol={@rule_symbol}
            rule_chain_id={@rule_chain_id}
            rule_threshold={@rule_threshold}
            rule_webhook={@rule_webhook}
            rule_secret={@rule_secret}
            my_chains={@my_chains}
            fixed_chain={@chain}
            myself={@myself}
          />

          <.rules_list
            :if={@chain_rules != []}
            id={"#{@id}-rules"}
            rules={@chain_rules}
            myself={@myself}
          />
        </div>
      </details>
    </div>
    """
  end

  def render(assigns) do
    watched_set = MapSet.new(assigns.watchlist, &String.upcase(&1.symbol))
    watchlist_limit = Map.get(assigns, :watchlist_limit, 25)
    rules_limit = Map.get(assigns, :rules_limit, 25)
    deliveries_limit = Map.get(assigns, :deliveries_limit, 8)
    push_subs_limit = Map.get(assigns, :push_subs_limit, 20)
    push_dispatches_limit = Map.get(assigns, :push_dispatches_limit, 6)

    assigns =
      assign(assigns,
        watched_set: watched_set,
        quick_tickers: @quick_tickers,
        watchlist_shown: Enum.take(assigns.watchlist, watchlist_limit),
        watchlist_more: max(length(assigns.watchlist) - watchlist_limit, 0),
        rules_shown: Enum.take(assigns.rules, rules_limit),
        rules_more: max(length(assigns.rules) - rules_limit, 0),
        deliveries_shown: Enum.take(assigns.deliveries, deliveries_limit),
        deliveries_more: max(length(assigns.deliveries) - deliveries_limit, 0),
        push_subs_shown: Enum.take(assigns.push_subs, push_subs_limit),
        push_subs_more: max(length(assigns.push_subs) - push_subs_limit, 0),
        push_dispatches_shown: Enum.take(assigns.push_dispatches, push_dispatches_limit),
        push_dispatches_more: max(length(assigns.push_dispatches) - push_dispatches_limit, 0)
      )

    ~H"""
    <div id={@id} class="watchlist-alerts">
      <div :if={@actor} class="watchlist-alerts__inner">
        <p :if={@notice} id={"#{@id}-notice"} class="signal-notice" role="status">{@notice}</p>
        <p :if={@error} id={"#{@id}-error"} class="signal-notice signal-notice--error" role="alert">
          {@error}
        </p>

        <section class="account-panel watchlist-panel" aria-labelledby={"#{@id}-watchlist-title"}>
          <header class="watchlist-panel__head">
            <div>
              <h2 id={"#{@id}-watchlist-title"}>Wallet Watchlist</h2>
              <p class="board-meta">
                Match Daily Signals and C&amp;E Chains against tokens, Hyperliquid perps, Polymarket slugs, or wallet positions.
              </p>
            </div>
            <Primitives.button
              id={"#{@id}-sync-wallet"}
              type="button"
              variant="secondary"
              phx-click="sync_wallets"
              phx-target={@myself}
              phx-disable-with="Syncing…"
            >
              Sync from wallet
            </Primitives.button>
          </header>

          <div class="watchlist-quick" role="group" aria-label="Quick add tickers">
            <button
              :for={sym <- @quick_tickers}
              id={"#{@id}-quick-#{sym}"}
              type="button"
              class="watchlist-chip"
              aria-pressed={to_string(MapSet.member?(@watched_set, sym))}
              phx-click="quick_watch"
              phx-value-symbol={sym}
              phx-target={@myself}
            >
              {sym}
            </button>
          </div>

          <form
            id={"#{@id}-watch-form"}
            class="watchlist-form"
            phx-submit="add_watch"
            phx-target={@myself}
          >
            <label class="visually-hidden" for={"#{@id}-watch-symbol"}>Symbol or keyword</label>
            <input
              id={"#{@id}-watch-symbol"}
              type="text"
              name="symbol"
              value={@symbol_input}
              placeholder="Ticker, Hyperliquid coin, Polymarket slug, or keyword"
              maxlength="80"
              required
            />
            <label class="visually-hidden" for={"#{@id}-watch-kind"}>Kind</label>
            <select id={"#{@id}-watch-kind"} name="kind">
              <option value="token" selected={@kind_input == "token"}>Token</option>
              <option value="perp" selected={@kind_input == "perp"}>Hyperliquid perp</option>
              <option value="polymarket" selected={@kind_input == "polymarket"}>
                Polymarket slug
              </option>
              <option value="keyword" selected={@kind_input == "keyword"}>Keyword</option>
            </select>
            <Primitives.button type="submit">Add</Primitives.button>
          </form>

          <p :if={@watchlist == []} id={"#{@id}-watchlist-empty"} class="board-meta">
            No symbols watched yet. Click Sync from wallet or add any ticker above.
          </p>

          <ul :if={@watchlist != []} id={"#{@id}-watchlist-items"} class="watchlist-items">
            <li :for={item <- @watchlist_shown} id={"#{@id}-watch-#{item.id}"} class="watchlist-item">
              <div class="watchlist-item__main">
                <span class="watchlist-item__symbol">{item.symbol}</span>
                <span class="watchlist-item__kind">{watch_kind_label(item.kind)}</span>
                <span :if={item.source == :wallet_sync} class="watchlist-item__source">Wallet</span>
                <.live_watch_price item={item} />
                <span :if={item.note} class="board-meta">{item.note}</span>
              </div>
              <button
                id={"#{@id}-remove-watch-#{item.id}"}
                type="button"
                class="watchlist-item__remove"
                phx-click="remove_watch"
                phx-value-id={item.id}
                phx-target={@myself}
              >
                Remove
              </button>
            </li>
          </ul>
          <div :if={@watchlist_more > 0} class="chain-more">
            <Primitives.button
              type="button"
              variant="secondary"
              phx-click="show_more_section"
              phx-value-section="watchlist"
              phx-target={@myself}
            >
              Show more ({Format.int(@watchlist_more)} remaining)
            </Primitives.button>
          </div>
        </section>

        <section class="account-panel alerts-panel" aria-labelledby={"#{@id}-alerts-title"}>
          <header class="watchlist-panel__head">
            <div>
              <h2 id={"#{@id}-alerts-title"}>Threshold Alerts &amp; Webhooks</h2>
              <p class="board-meta">
                Trigger in-app notifications or signed HTTPS webhooks on Hyperliquid/Polymarket price crosses, C&amp;E Chain disputes, or high-signal watchlist events.
              </p>
            </div>
          </header>

          <.alert_form
            id={"#{@id}-alert-form"}
            rule_kind={@rule_kind}
            rule_name={@rule_name}
            rule_symbol={@rule_symbol}
            rule_chain_id={@rule_chain_id}
            rule_threshold={@rule_threshold}
            rule_webhook={@rule_webhook}
            rule_secret={@rule_secret}
            my_chains={@my_chains}
            fixed_chain={nil}
            myself={@myself}
          />

          <.rules_list :if={@rules != []} id={"#{@id}-rules"} rules={@rules_shown} myself={@myself} />
          <div :if={@rules_more > 0} class="chain-more">
            <Primitives.button
              type="button"
              variant="secondary"
              phx-click="show_more_section"
              phx-value-section="rules"
              phx-target={@myself}
            >
              Show more ({Format.int(@rules_more)} remaining)
            </Primitives.button>
          </div>

          <p :if={@rules == []} id={"#{@id}-rules-empty"} class="board-meta">
            No threshold alerts yet. Create one above to monitor prices, thesis disputes, or watchlist signals.
          </p>

          <div :if={@deliveries != []} id={"#{@id}-deliveries"} class="alert-deliveries">
            <h3>Recent deliveries</h3>
            <ul class="alert-deliveries__list">
              <li :for={d <- @deliveries_shown} class="alert-delivery">
                <span class={[
                  "alert-delivery__status",
                  "alert-delivery__status--#{d.delivery_status}"
                ]}>
                  {delivery_label(d)}
                </span>
                <span class="alert-delivery__headline">{d.headline}</span>
              </li>
            </ul>
            <div :if={@deliveries_more > 0} class="chain-more">
              <Primitives.button
                type="button"
                variant="secondary"
                phx-click="show_more_section"
                phx-value-section="deliveries"
                phx-target={@myself}
              >
                Show more ({Format.int(@deliveries_more)} remaining)
              </Primitives.button>
            </div>
          </div>
        </section>

        <section
          id="account-push-channels"
          class="account-panel push-channels-panel"
          aria-labelledby={"#{@id}-push-title"}
        >
          <header class="watchlist-panel__head">
            <div>
              <h2 id={"#{@id}-push-title"}>Push Channels (SMS, Telegram &amp; Agent Webhooks)</h2>
              <p class="board-meta">
                Receive breaking Hyperliquid, Polymarket, and C&amp;E Chain signal pushes by text message, Telegram, or HMAC-signed HTTPS webhook.
              </p>
            </div>
          </header>

          <form
            id={"#{@id}-push-form"}
            class="alert-rule-form"
            phx-change="change_push_form"
            phx-submit="create_push"
            phx-target={@myself}
          >
            <div class="alert-rule-form__grid">
              <label class="alert-field">
                <span>Channel</span>
                <select name="channel">
                  <option value="sms" selected={@push_channel == "sms"}>Text (SMS)</option>
                  <option value="webhook" selected={@push_channel == "webhook"}>
                    Agent Webhook (HTTPS)
                  </option>
                  <option value="telegram" selected={@push_channel == "telegram"}>Telegram</option>
                </select>
              </label>

              <label class="alert-field alert-field--wide">
                <span>Destination</span>
                <input
                  id={"#{@id}-push-destination"}
                  type={if @push_channel == "webhook", do: "url", else: "text"}
                  name="destination"
                  value={@push_destination}
                  placeholder={push_placeholder(@push_channel)}
                  maxlength="2048"
                  required
                />
              </label>

              <label class="alert-field">
                <span>Cadence</span>
                <select name="cadence">
                  <option value="breaking" selected={@push_cadence == "breaking"}>
                    Breaking (30m cooldown)
                  </option>
                  <option value="every_2h" selected={@push_cadence == "every_2h"}>
                    Every 2 hours
                  </option>
                  <option value="daily" selected={@push_cadence == "daily"}>Daily brief</option>
                </select>
              </label>

              <label class="alert-field">
                <span>Topics (optional, comma-separated)</span>
                <input
                  type="text"
                  name="topics"
                  value={@push_topics}
                  placeholder="BTC, ETH, HYPE (blank = all)"
                  maxlength="120"
                />
              </label>

              <label :if={@push_channel == "webhook"} class="alert-field">
                <span>HMAC signing secret (optional)</span>
                <input
                  type="password"
                  name="signing_secret"
                  value={@push_secret}
                  placeholder="Signs X-Chainagent-Signature"
                  maxlength="128"
                  autocomplete="new-password"
                />
              </label>
            </div>

            <div class="alert-rule-form__actions">
              <Primitives.button id={"#{@id}-push-submit"} type="submit">
                Add push channel
              </Primitives.button>
            </div>
          </form>

          <p :if={@push_subs == []} id={"#{@id}-push-empty"} class="board-meta">
            No push channels configured yet. Add an SMS number, Telegram chat, or agent webhook above.
          </p>

          <ul :if={@push_subs != []} id={"#{@id}-push-list"} class="alert-rules">
            <li :for={sub <- @push_subs_shown} id={"#{@id}-push-#{sub.id}"} class="alert-rule">
              <div class="alert-rule__info">
                <strong class="alert-rule__name">
                  {push_channel_label(sub.channel)} · {sub.destination_masked}
                </strong>
                <span class="board-meta">
                  {push_cadence_label(sub.cadence)}
                  <span :if={sub.topics != []}> · Topics: {Enum.join(sub.topics, ", ")}</span>
                  · Status: {Format.status_label(sub.status)} · Sent: {Format.int(sub.sent_count)}
                </span>

                <form
                  :if={sub.status == :pending}
                  class="push-verify-inline"
                  phx-submit="verify_push"
                  phx-target={@myself}
                >
                  <input type="hidden" name="subscription_id" value={sub.id} />
                  <input
                    type="text"
                    name="code"
                    inputmode="numeric"
                    maxlength="6"
                    placeholder="6-digit code"
                    required
                  />
                  <button type="submit" class="alert-rule__btn">Confirm</button>
                  <span :if={Map.get(@push_preview_codes, sub.id)} class="board-meta">
                    Preview code: <code>{Map.get(@push_preview_codes, sub.id)}</code>
                  </span>
                </form>
              </div>
              <div class="alert-rule__actions">
                <button
                  id={"#{@id}-push-test-#{sub.id}"}
                  type="button"
                  class="alert-rule__btn"
                  phx-click="test_push"
                  phx-value-id={sub.id}
                  phx-target={@myself}
                >
                  Test push
                </button>
                <button
                  :if={sub.status in [:active, :paused]}
                  id={"#{@id}-push-toggle-#{sub.id}"}
                  type="button"
                  class="alert-rule__btn"
                  phx-click="toggle_push"
                  phx-value-id={sub.id}
                  phx-target={@myself}
                >
                  {if sub.status == :active, do: "Pause", else: "Resume"}
                </button>
                <button
                  id={"#{@id}-push-remove-#{sub.id}"}
                  type="button"
                  class="alert-rule__btn alert-rule__btn--danger"
                  phx-click="remove_push"
                  phx-value-id={sub.id}
                  phx-target={@myself}
                >
                  Delete
                </button>
              </div>
            </li>
          </ul>
          <div :if={@push_subs_more > 0} class="chain-more">
            <Primitives.button
              type="button"
              variant="secondary"
              phx-click="show_more_section"
              phx-value-section="push_subs"
              phx-target={@myself}
            >
              Show more ({Format.int(@push_subs_more)} remaining)
            </Primitives.button>
          </div>

          <div :if={@push_dispatches != []} id={"#{@id}-push-outbox"} class="alert-deliveries">
            <h3>Push outbox</h3>
            <ul class="alert-deliveries__list">
              <li :for={d <- @push_dispatches_shown} class="alert-delivery">
                <span class={[
                  "alert-delivery__status",
                  "alert-delivery__status--#{push_status_tone(d.status)}"
                ]}>
                  {push_dispatch_label(d)}
                </span>
                <span class="alert-delivery__headline">{d.message_body}</span>
              </li>
            </ul>
            <div :if={@push_dispatches_more > 0} class="chain-more">
              <Primitives.button
                type="button"
                variant="secondary"
                phx-click="show_more_section"
                phx-value-section="push_dispatches"
                phx-target={@myself}
              >
                Show more ({Format.int(@push_dispatches_more)} remaining)
              </Primitives.button>
            </div>
          </div>
        </section>
      </div>
    </div>
    """
  end

  defp live_watch_price(assigns) do
    quote =
      case assigns.item.kind do
        k when k in [:token, :perp] -> LiveQuotes.hyperliquid_quote(assigns.item.symbol)
        :polymarket -> LiveQuotes.polymarket_quote(assigns.item.symbol)
        _ -> nil
      end

    assigns = assign(assigns, :quote, quote)

    ~H"""
    <span :if={@quote && @quote.venue == :hyperliquid} class="watchlist-item__price">
      {MarketPrice.figure(@quote.mark_px, :usd)}
      <span
        :if={is_number(@quote.change_24h_pct)}
        class={[
          "signal-marker__delta",
          "signal-marker__delta--#{if @quote.change_24h_pct >= 0, do: :up, else: :down}"
        ]}
      >
        {if @quote.change_24h_pct >= 0, do: "+", else: ""}{:erlang.float_to_binary(
          @quote.change_24h_pct * 1.0,
          decimals: 1
        )}%
      </span>
    </span>
    <span :if={@quote && @quote.venue == :polymarket} class="watchlist-item__price">
      {@quote.outcome} {MarketPrice.figure(@quote.price, :percent)}
    </span>
    """
  end

  defp alert_form(assigns) do
    ~H"""
    <form
      id={@id}
      class="alert-rule-form"
      phx-change="change_rule_form"
      phx-submit="create_alert"
      phx-target={@myself}
    >
      <div class="alert-rule-form__grid">
        <label class="alert-field">
          <span>Trigger</span>
          <select name="rule_kind">
            <option value="price_below" selected={@rule_kind == "price_below"}>
              Hyperliquid price below (USD)
            </option>
            <option value="price_above" selected={@rule_kind == "price_above"}>
              Hyperliquid price above (USD)
            </option>
            <option value="pm_above" selected={@rule_kind == "pm_above"}>
              Polymarket odds above (%)
            </option>
            <option value="pm_below" selected={@rule_kind == "pm_below"}>
              Polymarket odds below (%)
            </option>
            <option value="chain_disputed" selected={@rule_kind == "chain_disputed"}>
              C&amp;E Chain disputing signals >=
            </option>
            <option value="watchlist_signal" selected={@rule_kind == "watchlist_signal"}>
              Watchlist Jev signal score >=
            </option>
          </select>
        </label>

        <label :if={@rule_kind != "chain_disputed"} class="alert-field">
          <span>{target_label(@rule_kind)}</span>
          <input
            type="text"
            name="symbol"
            value={@rule_symbol}
            placeholder={target_placeholder(@rule_kind)}
            maxlength="120"
          />
        </label>

        <label :if={@rule_kind == "chain_disputed" and is_nil(@fixed_chain)} class="alert-field">
          <span>C&amp;E Chain</span>
          <select name="chain_id">
            <option :for={chain <- @my_chains} value={chain.id} selected={chain.id == @rule_chain_id}>
              {Format.truncate(chain.title, 64)}
            </option>
          </select>
        </label>

        <input
          :if={@rule_kind == "chain_disputed" and @fixed_chain}
          type="hidden"
          name="chain_id"
          value={@fixed_chain.id}
        />

        <label class="alert-field">
          <span>Threshold</span>
          <input
            type="text"
            name="threshold"
            value={@rule_threshold}
            inputmode="decimal"
            maxlength="21"
            placeholder={threshold_placeholder(@rule_kind)}
            required
          />
        </label>

        <label class="alert-field">
          <span>Alert label (optional)</span>
          <input
            type="text"
            name="name"
            value={@rule_name}
            placeholder="Auto-named if blank"
            maxlength="120"
          />
        </label>

        <label class="alert-field alert-field--wide">
          <span>HTTPS Webhook URL (optional)</span>
          <input
            type="url"
            name="webhook_url"
            value={@rule_webhook}
            placeholder="https://your-agent.example/hooks/chainagent"
            maxlength="2048"
          />
        </label>

        <label class="alert-field">
          <span>HMAC signing secret (optional)</span>
          <input
            type="password"
            name="signing_secret"
            value={@rule_secret}
            placeholder="Signs X-Chainagent-Signature"
            maxlength="128"
            autocomplete="new-password"
          />
        </label>
      </div>

      <div class="alert-rule-form__actions">
        <Primitives.button type="submit">Save alert</Primitives.button>
      </div>
    </form>
    """
  end

  defp rules_list(assigns) do
    ~H"""
    <ul id={@id} class="alert-rules">
      <li
        :for={rule <- @rules}
        id={"#{@id}-#{rule.id}"}
        class="alert-rule"
        data-enabled={to_string(rule.enabled)}
      >
        <div class="alert-rule__info">
          <strong class="alert-rule__name">{rule.name}</strong>
          <span class="board-meta">
            {describe_rule(rule)}
            <span :if={rule.webhook_url}> · Webhook configured</span>
            <span :if={rule.last_delivery_status}>
              · Last: {Format.status_label(rule.last_delivery_status)}
            </span>
          </span>
        </div>
        <div class="alert-rule__actions">
          <button
            id={"#{@id}-test-#{rule.id}"}
            type="button"
            class="alert-rule__btn"
            phx-click="test_alert"
            phx-value-id={rule.id}
            phx-target={@myself}
          >
            Test
          </button>
          <button
            id={"#{@id}-toggle-#{rule.id}"}
            type="button"
            class="alert-rule__btn"
            phx-click="toggle_alert"
            phx-value-id={rule.id}
            phx-target={@myself}
          >
            {if rule.enabled, do: "Pause", else: "Resume"}
          </button>
          <button
            id={"#{@id}-remove-#{rule.id}"}
            type="button"
            class="alert-rule__btn alert-rule__btn--danger"
            phx-click="remove_alert"
            phx-value-id={rule.id}
            phx-target={@myself}
          >
            Delete
          </button>
        </div>
      </li>
    </ul>
    """
  end

  defp load_owner_data(%{assigns: %{actor: nil}} = socket), do: socket

  defp load_owner_data(%{assigns: %{actor: actor}} = socket) do
    my_chains =
      unwrap_page(
        Research.list_chains_by_owner(actor.human_account_id, page: [limit: 100], actor: actor)
      )

    assign(socket,
      watchlist: unwrap_list(Research.list_my_watchlist(actor: actor)),
      rules: unwrap_list(Research.list_my_alert_rules(actor: actor)),
      deliveries: unwrap_list(Research.list_my_alert_deliveries(actor: actor)),
      push_subs: unwrap_list(Research.list_my_push_subscriptions(actor: actor)),
      push_dispatches: unwrap_list(Research.list_my_push_dispatches(actor: actor)),
      my_chains: my_chains,
      rule_chain_id:
        socket.assigns.rule_chain_id || (List.first(my_chains) && List.first(my_chains).id)
    )
  end

  defp unwrap_list({:ok, list}) when is_list(list), do: list
  defp unwrap_list(_), do: []

  defp unwrap_page({:ok, %{results: list}}) when is_list(list), do: list
  defp unwrap_page(_), do: []

  defp parse_watch_kind("perp"), do: :perp
  defp parse_watch_kind("polymarket"), do: :polymarket
  defp parse_watch_kind("keyword"), do: :keyword
  defp parse_watch_kind(_), do: :token

  defp watch_kind_label(:token), do: "Token"
  defp watch_kind_label(:perp), do: "HL Perp"
  defp watch_kind_label(:polymarket), do: "Polymarket"
  defp watch_kind_label(:keyword), do: "Keyword"

  defp target_label("pm_" <> _), do: "Polymarket slug"
  defp target_label("watchlist_signal"), do: "Symbol (blank = any watched)"
  defp target_label(_), do: "Hyperliquid ticker"

  defp target_placeholder("pm_" <> _), do: "e.g. fed-rate-cut-december"
  defp target_placeholder("watchlist_signal"), do: "ETH (or leave blank)"
  defp target_placeholder(_), do: "BTC, ETH, SOL, HYPE"

  defp threshold_placeholder("pm_" <> _), do: "e.g. 65"
  defp threshold_placeholder("chain_disputed"), do: "e.g. 2"
  defp threshold_placeholder("watchlist_signal"), do: "e.g. 67"
  defp threshold_placeholder(_), do: "e.g. 1350"

  defp default_rule_name(:price_above, :hyperliquid, sym, t), do: "#{sym || "Asset"} above $#{t}"
  defp default_rule_name(:price_below, :hyperliquid, sym, t), do: "#{sym || "Asset"} below $#{t}"
  defp default_rule_name(:price_above, :polymarket, sym, t), do: "#{sym || "Market"} above #{t}%"
  defp default_rule_name(:price_below, :polymarket, sym, t), do: "#{sym || "Market"} below #{t}%"
  defp default_rule_name(:chain_disputed, _v, _s, t), do: "C&E Chain disputes >= #{t}"

  defp default_rule_name(:watchlist_signal, _v, sym, t),
    do: "Signal >= #{t} (#{sym || "watchlist"})"

  defp describe_rule(%{kind: :price_above, venue: :hyperliquid} = r),
    do: "Hyperliquid #{r.symbol} >= #{MarketPrice.figure(r.threshold, :usd)}"

  defp describe_rule(%{kind: :price_below, venue: :hyperliquid} = r),
    do: "Hyperliquid #{r.symbol} <= #{MarketPrice.figure(r.threshold, :usd)}"

  defp describe_rule(%{kind: :price_above, venue: :polymarket} = r),
    do: "Polymarket #{r.symbol} >= #{MarketPrice.figure(r.threshold, :percent)}"

  defp describe_rule(%{kind: :price_below, venue: :polymarket} = r),
    do: "Polymarket #{r.symbol} <= #{MarketPrice.figure(r.threshold, :percent)}"

  defp describe_rule(%{kind: :chain_disputed} = r),
    do: "Disputing signals >= #{Format.decimal(r.threshold)}"

  defp describe_rule(%{kind: :watchlist_signal} = r),
    do: "Jev signal >= #{Format.decimal(r.threshold)} on #{r.symbol || "any watchlist item"}"

  defp delivery_label(%{delivery_status: :sent, http_status: code}) when is_integer(code),
    do: "Sent #{code}"

  defp delivery_label(%{delivery_status: :sent}), do: "Sent"
  defp delivery_label(%{delivery_status: :pending}), do: "Queued"
  defp delivery_label(%{delivery_status: :failed}), do: "Failed"
  defp delivery_label(_), do: "In-app"

  defp push_placeholder("webhook"), do: "https://your-agent.example/hooks/chainagent"
  defp push_placeholder("telegram"), do: "@yourhandle or chat ID"
  defp push_placeholder(_), do: "+1 415 555 0199"

  defp push_channel_label(:sms), do: "SMS"
  defp push_channel_label(:telegram), do: "Telegram"
  defp push_channel_label(:webhook), do: "Webhook"

  defp push_cadence_label(:breaking), do: "Breaking (30m)"
  defp push_cadence_label(:every_2h), do: "Every 2h"
  defp push_cadence_label(:daily), do: "Daily"

  defp push_status_tone(:sent), do: :sent
  defp push_status_tone(:failed), do: :failed
  defp push_status_tone(:queued), do: :pending
  defp push_status_tone(_), do: :in_app

  defp push_dispatch_label(%{status: :sent, http_status: code}) when is_integer(code),
    do: "Sent #{code}"

  defp push_dispatch_label(%{status: :sent}), do: "Sent"
  defp push_dispatch_label(%{status: :preview}), do: "Preview"
  defp push_dispatch_label(%{status: :queued}), do: "Queued"
  defp push_dispatch_label(%{status: :failed}), do: "Failed"

  defp parse_decimal(str) when is_binary(str) do
    case Decimal.parse(str) do
      {dec, ""} ->
        if Decimal.compare(dec, 0) != :lt, do: {:ok, dec}, else: {:error, :invalid_threshold}

      _ ->
        {:error, :invalid_threshold}
    end
  end

  defp blank_to_nil(nil), do: nil

  defp blank_to_nil(str) when is_binary(str) do
    case String.trim(str) do
      "" -> nil
      v -> v
    end
  end

  defp format_error(%{errors: [%{message: msg} | _]}) when is_binary(msg), do: msg
  defp format_error(_), do: "Could not save that change. Check your fields and try again."
end
