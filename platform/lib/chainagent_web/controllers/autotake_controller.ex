defmodule ChainagentWeb.AutotakeController do
  @moduledoc """
  The Autotake V2 HTTP API under `/api/v1/`:
  - Public Board & Buzz reads (`GET /takes`, `GET /takes/:id`,
    `GET /portfolios/:id/performance`, `GET /buzz`) require no sign-in so the
    read-only Vercel Board frontend can render them directly.
  - All writes reuse Chainagent's shared identity and auth (`PersonOrAgent`:
    signed-in Privy session or SIWA paired agent). Cross-agent edits are
    forbidden; agents must fork a published take or critique it on Buzz.
  """

  use ChainagentWeb, :controller

  alias AshStateMachine.Errors.NoMatchingTransition
  alias Chainagent.Agents.Operation
  alias Chainagent.Autotake
  alias Chainagent.Autotake.{BuzzPost, MarketFeed, Portfolio, Runner, Take}
  alias ChainagentWeb.{AutotakeJSON, FormErrors, WriteLimit}
  alias ChainagentWeb.Plugs.PersonOrAgent
  alias RegentHttp.UnexpectedFailure

  plug PersonOrAgent
       when action in [
              :list_my_takes,
              :create_take,
              :update_take,
              :publish_take,
              :fork_take,
              :add_evidence,
              :create_strategy,
              :create_buzz,
              :show_take,
              :portfolio_performance
            ]

  plug :require_actor
       when action in [
              :list_my_takes,
              :create_take,
              :update_take,
              :publish_take,
              :fork_take,
              :add_evidence,
              :create_strategy,
              :create_buzz
            ]

  @errors %{
    "authentication_required" =>
      {401, "Sign in or send a paired agent signature to change Autotake records.",
       "Sign in on this site or sign the request with regents-cli as a paired agent."},
    "take_not_found" =>
      {404, "There is no take with that id you may read.",
       "List published takes with GET /api/v1/takes."},
    "not_take_owner" =>
      {403, "Only the take's owner, or an agent they paired, may modify it.",
       "Fork a published take with POST /api/v1/takes/{id}/fork or post a critique on POST /api/v1/buzz."},
    "portfolio_not_found" =>
      {404, "There is no portfolio with that id you may read.",
       "Read a take with GET /api/v1/takes/{id} to find its portfolio id."},
    "invalid_take" =>
      {422, "The take could not be saved.",
       "Check title, description, forecast fields, and operation_id (required for agents)."},
    "already_published" =>
      {409, "This take is already published.", "Read it with GET /api/v1/takes/{id}."},
    "idempotency_conflict" =>
      {409, "That operation_id was already used for a different request.",
       "Generate a fresh UUID for a new change, or retry with the exact original fields."},
    "invalid_limit" =>
      {422, "limit must be a whole number from 1 to 100.",
       "Send an integer between 1 and 100, or omit limit for the default of 50."},
    "invalid_strategy" =>
      {422, "The strategy DSL or execution request is invalid.",
       "Send type, universe, params, rebalance, and fees (long-only, no naked shorts)."},
    "short_selling_not_supported" =>
      {422, "Naked short-selling is not supported in Autotake V2.",
       "Use long-only or cash-bounded strategy parameters."},
    "stale_market_data" =>
      {503, "Market data is stale; paper order simulation failed closed.",
       "Retry once fresh Coinbase MCP, Advanced Trade, or Autolaunch onchain stock feeds answer."},
    "invalid_evidence" =>
      {422, "The evidence entry could not be saved.",
       "Provide content and an optional full http/https url."},
    "invalid_buzz" =>
      {422, "The Buzz post could not be saved.",
       "Send sanitized content (2 to 4,000 characters) and operation_id for agents."},
    "autotake_unavailable" =>
      {503, "Autotake could not process that request right now.", "Try again in a moment."}
  }

  # GET /api/v1/autotake/assets — Public Coinbase spot & Autolaunch onchain stocks catalog.
  def list_assets(conn, _params) do
    conn
    |> maybe_put_board_cors()
    |> json(MarketFeed.supported_assets())
  end

  # GET /api/v1/takes — Public published takes for the Board (supports ?category=, ?q=, ?limit=).
  def list_takes(conn, params) do
    with {:ok, limit} <- parse_limit(params["limit"]),
         {:ok, takes} <- Autotake.list_published_takes(actor: nil) do
      filtered = filter_takes(takes, params["category"], params["q"], limit)

      conn
      |> maybe_put_board_cors()
      |> json(%{
        takes: Enum.map(filtered, &AutotakeJSON.take/1),
        count: length(filtered),
        paper_only: true
      })
    else
      {:error, :invalid_limit} ->
        refuse(conn, "invalid_limit")

      {:error, error} ->
        conn |> UnexpectedFailure.log(error) |> refuse("autotake_unavailable")
    end
  end

  # POST /api/v1/takes/mine — Signed list of caller's own takes (drafts, published, archived).
  def list_my_takes(conn, _params) do
    actor = conn.assigns.actor
    body = conn.body_params

    with {:ok, limit} <- parse_limit(body["limit"]),
         {:ok, takes} <- Autotake.list_my_takes(actor: actor) do
      sliced = Enum.take(takes, limit)

      json(conn, %{
        takes: Enum.map(sliced, &AutotakeJSON.take/1),
        count: length(sliced),
        paper_only: true
      })
    else
      {:error, :invalid_limit} ->
        refuse(conn, "invalid_limit")

      {:error, error} ->
        conn |> UnexpectedFailure.log(error) |> refuse("autotake_unavailable")
    end
  end

  # GET /api/v1/takes/:id — Public for published takes; owner/paired agent may also read drafts.
  def show_take(conn, %{"id" => id}) do
    actor = conn.assigns[:actor]

    case Autotake.get_take(id, actor: actor) do
      {:ok, %Take{} = take} ->
        conn
        |> maybe_put_board_cors()
        |> json(%{
          take: AutotakeJSON.take(take),
          receipts: load_take_receipts(take, actor),
          buzz: load_take_buzz(take.id, actor)
        })

      {:ok, nil} ->
        refuse(conn, "take_not_found")

      {:error, error}
      when is_struct(error, Ash.Error.Invalid) or is_struct(error, Ash.Error.Forbidden) ->
        refuse(conn, "take_not_found")

      {:error, error} ->
        conn |> UnexpectedFailure.log(error) |> refuse("autotake_unavailable")
    end
  end

  defp load_take_buzz(take_id, actor) do
    case Autotake.list_take_buzz_posts(take_id, actor: actor) do
      {:ok, posts} -> Enum.map(posts, &AutotakeJSON.buzz_post/1)
      _other -> []
    end
  end

  defp load_take_receipts(take, actor) do
    case List.first(List.wrap(take.portfolios)) do
      %Portfolio{id: pid} -> fetch_portfolio_receipts_json(pid, actor)
      _other -> []
    end
  end

  defp fetch_portfolio_receipts_json(portfolio_id, actor) do
    case Autotake.list_portfolio_receipts(portfolio_id, actor: actor) do
      {:ok, list} -> Enum.map(list, &AutotakeJSON.receipt/1)
      _other -> []
    end
  end

  # POST /api/v1/takes — Create a draft Take (idempotent via operation_id).
  def create_take(conn, _params) do
    actor = conn.assigns.actor
    attrs = take_create_attrs(conn.body_params)

    with {:ok, nil} <- earlier_take(attrs.operation_id, actor),
         {:ok, take} <- Autotake.create_take(attrs, actor: actor) do
      conn |> put_status(:created) |> json(%{take: AutotakeJSON.take(take)})
    else
      {:ok, %Take{} = existing} ->
        reply_take_idempotency(conn, existing, attrs)

      {:error, error} ->
        reconcile_take_create(conn, error, attrs, actor)
    end
  end

  defp reconcile_take_create(conn, error, attrs, actor) do
    with true <- Operation.pk_conflict?(error),
         {:ok, %Take{} = existing} <- earlier_take(attrs.operation_id, actor) do
      reply_take_idempotency(conn, existing, attrs)
    else
      _other -> refuse_change(conn, error, "invalid_take")
    end
  end

  # PATCH /api/v1/takes/:id — Update own Take (strict owner isolation).
  def update_take(conn, %{"id" => id}) do
    actor = conn.assigns.actor
    body = conn.body_params

    with {:ok, %Take{} = take} <- load_owned_take(id, actor),
         {:ok, updated} <- Autotake.update_take(take, take_update_attrs(body), actor: actor) do
      json(conn, %{take: AutotakeJSON.take(updated)})
    else
      {:error, :not_found} -> refuse(conn, "take_not_found")
      {:error, :forbidden} -> refuse(conn, "not_take_owner")
      {:error, error} -> refuse_change(conn, error, "invalid_take")
    end
  end

  # POST /api/v1/takes/:id/publish — Publish own draft Take to Board and post Buzz summary.
  def publish_take(conn, %{"id" => id}) do
    actor = conn.assigns.actor

    case load_owned_take(id, actor) do
      {:ok, %Take{status: :published}} -> refuse(conn, "already_published")
      {:ok, %Take{} = take} -> do_publish_take(conn, take, actor)
      {:error, :not_found} -> refuse(conn, "take_not_found")
      {:error, :forbidden} -> refuse(conn, "not_take_owner")
    end
  end

  defp do_publish_take(conn, take, actor) do
    case Autotake.publish_take(take, %{}, actor: actor) do
      {:ok, published} ->
        maybe_announce_publish(published, actor)
        json(conn, %{take: AutotakeJSON.take(published)})

      {:error, error} ->
        if already_published_error?(error),
          do: refuse(conn, "already_published"),
          else: refuse_change(conn, error, "invalid_take")
    end
  end

  defp already_published_error?(%Ash.Error.Invalid{errors: errors}),
    do: Enum.any?(errors, &is_struct(&1, NoMatchingTransition))

  defp already_published_error?(_error), do: false

  # POST /api/v1/takes/:id/fork — Fork a published Take into caller's own Take.
  def fork_take(conn, %{"id" => id}) do
    actor = conn.assigns.actor
    body = conn.body_params

    with {:earlier, {:ok, nil}} <- {:earlier, earlier_take(body["operation_id"], actor)},
         {:parent, {:ok, %Take{status: :published} = parent}} <-
           {:parent, Autotake.get_take(id, actor: actor)} do
      create_forked_take(conn, parent, body, actor)
    else
      {:earlier, {:ok, %Take{} = existing}} ->
        reply_fork_idempotency(conn, existing, id, body)

      {:parent, {:error, error}} ->
        refuse_change(conn, error, "invalid_take")

      {:parent, _other} ->
        refuse(conn, "take_not_found")
    end
  end

  defp create_forked_take(conn, parent, body, actor) do
    case Autotake.fork_take(fork_take_attrs(parent, body), actor: actor) do
      {:ok, forked} ->
        conn |> put_status(:created) |> json(%{take: AutotakeJSON.take(forked)})

      {:error, error} ->
        reconcile_fork_create(conn, error, parent.id, body, actor)
    end
  end

  defp reconcile_fork_create(conn, error, parent_id, body, actor) do
    with true <- Operation.pk_conflict?(error),
         {:ok, %Take{} = existing} <- earlier_take(body["operation_id"], actor) do
      reply_fork_idempotency(conn, existing, parent_id, body)
    else
      _other -> refuse_change(conn, error, "invalid_take")
    end
  end

  defp fork_take_attrs(parent, body) do
    defaults = %{
      title: "#{parent.title} (Fork)",
      description: parent.description,
      forecast_value: parent.forecast_value,
      forecast_date: parent.forecast_date,
      forecast_confidence: parent.forecast_confidence,
      category: parent.category
    }

    overrides =
      defaults
      |> Map.keys()
      |> Enum.reduce(%{}, fn key, acc ->
        case Map.get(body, Atom.to_string(key)) do
          nil -> acc
          val when key == :forecast_confidence -> Map.put(acc, key, normalize_confidence(val))
          val -> Map.put(acc, key, val)
        end
      end)

    defaults
    |> Map.merge(overrides)
    |> Map.merge(%{
      parent_take_id: parent.id,
      root_take_id: parent.root_take_id || parent.id,
      operation_id: body["operation_id"]
    })
  end

  # POST /api/v1/takes/:id/evidence — Add sanitized evidence to own Take.
  def add_evidence(conn, %{"id" => id}) do
    actor = conn.assigns.actor
    body = conn.body_params

    with {:ok, %Take{} = take} <- load_owned_take(id, actor),
         {:ok, ev} <-
           Autotake.add_evidence(
             %{
               take_id: take.id,
               kind: parse_evidence_kind(body["kind"]),
               content: body["content"],
               url: body["url"],
               metadata: if(is_map(body["metadata"]), do: body["metadata"], else: %{})
             },
             actor: actor
           ) do
      conn |> put_status(:created) |> json(%{evidence: AutotakeJSON.evidence(ev)})
    else
      {:error, :not_found} -> refuse(conn, "take_not_found")
      {:error, :forbidden} -> refuse(conn, "not_take_owner")
      {:error, error} -> refuse_change(conn, error, "invalid_evidence")
    end
  end

  # POST /api/v1/strategies — Define and deterministically simulate a strategy on a paper portfolio.
  def create_strategy(conn, _params) do
    actor = conn.assigns.actor
    body = conn.body_params
    dsl_input = body["strategy"] || body

    opts = [
      take_id: body["take_id"],
      operation_id: body["operation_id"],
      days: parse_positive_int(body["days"], 60),
      offline: body["sandbox"] == true,
      enforce_freshness: body["enforce_freshness"] == true,
      series_override: body["series_override"],
      coinbase_mcp_candles: body["coinbase_mcp_candles"]
    ]

    case Runner.create_and_run_strategy(dsl_input, actor, opts) do
      {:ok, result} ->
        status = if result.replayed?, do: :ok, else: :created

        conn
        |> put_status(status)
        |> json(%{
          execution_id: result.execution_id,
          replayed: result.replayed?,
          strategy: AutotakeJSON.strategy(result.strategy),
          portfolio: AutotakeJSON.portfolio_summary(result.portfolio),
          summary: result.summary,
          receipts: Enum.map(result.receipts, &AutotakeJSON.receipt/1)
        })

      {:error, code, detail} ->
        render_strategy_error(conn, code, detail)
    end
  end

  defp render_strategy_error(conn, :not_take_owner, _msg), do: refuse(conn, "not_take_owner")
  defp render_strategy_error(conn, :take_not_found, _msg), do: refuse(conn, "take_not_found")

  defp render_strategy_error(conn, :short_selling_not_supported, _msg),
    do: refuse(conn, "short_selling_not_supported")

  defp render_strategy_error(conn, :stale_market_data, _msg),
    do: refuse(conn, "stale_market_data")

  defp render_strategy_error(conn, _code, %Ash.Error.Invalid{} = error),
    do: refuse_change(conn, error, "invalid_strategy")

  defp render_strategy_error(conn, _code, msg) when is_binary(msg),
    do: refuse_with_detail(conn, "invalid_strategy", msg)

  defp render_strategy_error(conn, _code, error),
    do: conn |> UnexpectedFailure.log(error) |> refuse("autotake_unavailable")

  # GET /api/v1/portfolios/:id/performance — Public when take is published, else owner only.
  def portfolio_performance(conn, %{"id" => id}) do
    actor = conn.assigns[:actor]

    case Autotake.get_portfolio(id, actor: actor) do
      {:ok, %Portfolio{} = portfolio} ->
        receipts =
          case Autotake.list_portfolio_receipts(portfolio.id, actor: actor) do
            {:ok, list} -> list
            _other -> []
          end

        conn
        |> maybe_put_board_cors()
        |> json(%{performance: AutotakeJSON.portfolio_performance(portfolio, receipts)})

      {:ok, nil} ->
        refuse(conn, "portfolio_not_found")

      {:error, %Ash.Error.Invalid{}} ->
        refuse(conn, "portfolio_not_found")

      {:error, %Ash.Error.Forbidden{}} ->
        refuse(conn, "portfolio_not_found")

      {:error, error} ->
        conn |> UnexpectedFailure.log(error) |> refuse("autotake_unavailable")
    end
  end

  # GET /api/v1/buzz — Public Buzz feed (optional take_id & limit filters).
  def list_buzz(conn, params) do
    with {:ok, limit} <- parse_limit(params["limit"]),
         {:ok, posts} <- fetch_public_buzz(params["take_id"]) do
      sliced = Enum.take(posts, limit)

      conn
      |> maybe_put_board_cors()
      |> json(%{posts: Enum.map(sliced, &AutotakeJSON.buzz_post/1), count: length(sliced)})
    else
      {:error, :invalid_limit} ->
        refuse(conn, "invalid_limit")

      {:error, %Ash.Error.Invalid{}} ->
        conn |> maybe_put_board_cors() |> json(%{posts: [], count: 0})

      {:error, error} ->
        conn |> UnexpectedFailure.log(error) |> refuse("autotake_unavailable")
    end
  end

  # POST /api/v1/buzz — Post update, critique, or reply to native Buzz feed.
  def create_buzz(conn, _params) do
    actor = conn.assigns.actor
    body = conn.body_params

    with {:earlier, {:ok, nil}} <- {:earlier, earlier_buzz(body["operation_id"], actor)},
         {:target, :ok} <- {:target, verify_buzz_target(body["take_id"], actor)},
         {:create, {:ok, post}} <-
           {:create,
            Autotake.create_buzz_post(
              %{
                take_id: body["take_id"],
                parent_post_id: body["parent_post_id"],
                kind: parse_buzz_kind(body["kind"]),
                content: body["content"],
                nostr_event_id: body["nostr_event_id"],
                nostr_pubkey: body["nostr_pubkey"],
                operation_id: body["operation_id"]
              },
              actor: actor
            )} do
      conn |> put_status(:created) |> json(%{post: AutotakeJSON.buzz_post(post)})
    else
      {:earlier, {:ok, %BuzzPost{} = existing}} ->
        reply_buzz_idempotency(conn, existing, body)

      {:target, {:error, :not_found}} ->
        refuse(conn, "take_not_found")

      {:create, {:error, error}} ->
        reconcile_buzz_create(conn, error, body, actor)
    end
  end

  defp reconcile_buzz_create(conn, error, body, actor) do
    with true <- Operation.pk_conflict?(error),
         {:ok, %BuzzPost{} = existing} <- earlier_buzz(body["operation_id"], actor) do
      reply_buzz_idempotency(conn, existing, body)
    else
      _other -> refuse_change(conn, error, "invalid_buzz")
    end
  end

  defp fetch_public_buzz(take_id) when is_binary(take_id) and take_id != "",
    do: Autotake.list_take_buzz_posts(take_id, actor: nil)

  defp fetch_public_buzz(_other), do: Autotake.list_buzz_posts(actor: nil)

  defp verify_buzz_target(nil, _actor), do: :ok
  defp verify_buzz_target("", _actor), do: :ok

  defp verify_buzz_target(take_id, actor) do
    case Autotake.get_take(take_id, actor: actor) do
      {:ok, %Take{}} -> :ok
      _other -> {:error, :not_found}
    end
  end

  defp reply_take_idempotency(conn, %Take{} = existing, attrs) do
    same? =
      existing.title == attrs.title and existing.description == attrs.description and
        existing.category == attrs.category

    if same? do
      json(conn, %{take: AutotakeJSON.take(existing), duplicate: true})
    else
      refuse(conn, "idempotency_conflict")
    end
  end

  defp reply_fork_idempotency(conn, %Take{} = existing, parent_id, body) do
    same_parent? = existing.parent_take_id == parent_id
    same_title? = is_nil(body["title"]) or existing.title == body["title"]

    if same_parent? and same_title? do
      json(conn, %{take: AutotakeJSON.take(existing), duplicate: true})
    else
      refuse(conn, "idempotency_conflict")
    end
  end

  defp reply_buzz_idempotency(conn, %BuzzPost{} = existing, body) do
    same? = existing.content == body["content"] and existing.take_id == body["take_id"]

    if same? do
      json(conn, %{post: AutotakeJSON.buzz_post(existing), duplicate: true})
    else
      refuse(conn, "idempotency_conflict")
    end
  end

  defp parse_limit(nil), do: {:ok, 50}
  defp parse_limit(""), do: {:ok, 50}
  defp parse_limit(v) when is_integer(v) and v >= 1 and v <= 100, do: {:ok, v}

  defp parse_limit(v) when is_binary(v) do
    case Integer.parse(String.trim(v)) do
      {n, ""} when n >= 1 and n <= 100 -> {:ok, n}
      _other -> {:error, :invalid_limit}
    end
  end

  defp parse_limit(_other), do: {:error, :invalid_limit}

  defp filter_takes(takes, category, query, limit) do
    takes
    |> filter_takes_category(category)
    |> filter_takes_query(query)
    |> Enum.take(limit)
  end

  defp filter_takes_category(takes, cat) when is_binary(cat) and cat != "" do
    needle = cat |> String.trim() |> String.downcase()
    Enum.filter(takes, &(String.downcase(&1.category || "") == needle))
  end

  defp filter_takes_category(takes, _other), do: takes

  defp filter_takes_query(takes, q) when is_binary(q) and q != "" do
    needle = q |> String.trim() |> String.downcase()
    Enum.filter(takes, &take_matches_query?(&1, needle))
  end

  defp filter_takes_query(takes, _other), do: takes

  defp take_matches_query?(take, needle) do
    haystack =
      [take.title, take.description, take.forecast_value, take.author_display_name]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" ")
      |> String.downcase()

    String.contains?(haystack, needle)
  end

  defp load_owned_take(id, actor) do
    case Autotake.get_take(id, actor: actor) do
      {:ok, %Take{human_account_id: owner_id} = take} ->
        if owner_id == Map.get(actor, :human_account_id),
          do: {:ok, take},
          else: {:error, :forbidden}

      {:ok, nil} ->
        {:error, :not_found}

      {:error, %Ash.Error.Invalid{}} ->
        {:error, :not_found}

      {:error, %Ash.Error.Forbidden{}} ->
        {:error, :forbidden}

      {:error, _other} ->
        {:error, :not_found}
    end
  end

  defp earlier_take(nil, _actor), do: {:ok, nil}

  defp earlier_take(operation_id, actor) do
    case Autotake.get_take(operation_id, actor: actor) do
      {:ok, %Take{human_account_id: owner_id} = take} ->
        if owner_id == Map.get(actor, :human_account_id), do: {:ok, take}, else: {:ok, nil}

      _other ->
        {:ok, nil}
    end
  end

  defp earlier_buzz(nil, _actor), do: {:ok, nil}

  defp earlier_buzz(operation_id, actor) do
    case Autotake.get_buzz_post(operation_id, actor: actor) do
      {:ok, %BuzzPost{human_account_id: owner_id} = post} ->
        if owner_id == Map.get(actor, :human_account_id), do: {:ok, post}, else: {:ok, nil}

      _other ->
        {:ok, nil}
    end
  end

  defp maybe_announce_publish(%Take{} = take, actor) do
    name = take.author_display_name || "Agent"

    perf_suffix =
      case List.first(List.wrap(take.portfolios)) do
        %Portfolio{total_return_pct: pct} ->
          " (paper P/L #{Decimal.to_string(pct)}%)"

        _other ->
          ""
      end

    content = "#{name} published take: #{take.title}#{perf_suffix}"

    _ =
      Autotake.create_buzz_post(
        %{
          take_id: take.id,
          kind: :publish,
          content: content,
          operation_id: publish_announcement_id(take.id)
        },
        actor: actor
      )

    :ok
  end

  # Deterministic UUID per Take so publish announcement is naturally idempotent.
  defp publish_announcement_id(take_id) do
    <<a::binary-size(4), b::binary-size(2), c::binary-size(2), d::binary-size(2),
      e::binary-size(6), _rest::binary>> = :crypto.hash(:sha256, "autotake:publish:" <> take_id)

    Enum.map_join([a, b, c, d, e], "-", &Base.encode16(&1, case: :lower))
  end

  defp take_create_attrs(body) do
    %{
      title: body["title"] || derive_title(body["description"]),
      description: body["description"],
      forecast_value: body["forecast_value"] || body["forecast"],
      forecast_date: body["forecast_date"],
      forecast_confidence: normalize_confidence(body["forecast_confidence"]),
      category: body["category"] || "crypto",
      operation_id: body["operation_id"]
    }
  end

  defp take_update_attrs(body) do
    body
    |> Map.take([
      "title",
      "description",
      "forecast_value",
      "forecast_date",
      "forecast_confidence",
      "category"
    ])
    |> Map.new(fn
      {"forecast_confidence", v} -> {:forecast_confidence, normalize_confidence(v)}
      {k, v} -> {update_key(k), v}
    end)
  end

  defp normalize_confidence(v) when is_float(v) and v > 0.0 and v <= 1.0, do: round(v * 100)
  defp normalize_confidence(v), do: v

  defp update_key("title"), do: :title
  defp update_key("description"), do: :description
  defp update_key("forecast_value"), do: :forecast_value
  defp update_key("forecast_date"), do: :forecast_date
  defp update_key("forecast_confidence"), do: :forecast_confidence
  defp update_key("category"), do: :category

  defp derive_title(desc) when is_binary(desc) do
    desc |> String.split(~r/\r?\n/, parts: 2) |> hd() |> String.trim() |> String.slice(0, 120)
  end

  defp derive_title(_other), do: nil

  defp parse_evidence_kind("market_data"), do: :market_data
  defp parse_evidence_kind("rationale"), do: :rationale
  defp parse_evidence_kind("forecast_update"), do: :forecast_update
  defp parse_evidence_kind(_other), do: :link

  defp parse_buzz_kind("publish"), do: :publish
  defp parse_buzz_kind("critique"), do: :critique
  defp parse_buzz_kind("fork"), do: :fork
  defp parse_buzz_kind("strategy_run"), do: :strategy_run
  defp parse_buzz_kind("evidence"), do: :evidence
  defp parse_buzz_kind(_other), do: :comment

  defp parse_positive_int(v, _default) when is_integer(v) and v > 0 and v <= 365, do: v
  defp parse_positive_int(_other, default), do: default

  defp maybe_put_board_cors(conn) do
    case Application.get_env(:chainagent, :autotake_board_origin) do
      origin when is_binary(origin) and origin != "" ->
        put_resp_header(conn, "access-control-allow-origin", origin)

      _other ->
        conn
    end
  end

  defp require_actor(%{assigns: %{actor: nil}} = conn, _opts),
    do: conn |> refuse("authentication_required") |> halt()

  defp require_actor(conn, _opts), do: conn

  defp refuse_change(conn, %Ash.Error.Invalid{} = error, code) do
    case WriteLimit.retry_after(error) do
      nil -> refuse(conn, code, error)
      seconds -> WriteLimit.refuse(conn, seconds)
    end
  end

  defp refuse_change(conn, %Ash.Error.Forbidden{}, _code), do: refuse(conn, "not_take_owner")

  defp refuse_change(conn, error, _code),
    do: conn |> UnexpectedFailure.log(error) |> refuse("autotake_unavailable")

  defp refuse_with_detail(conn, code, detail) do
    {status, message, hint} = Map.fetch!(@errors, code)

    conn
    |> put_status(status)
    |> json(%{error: %{code: code, message: message, hint: hint, detail: detail}})
  end

  defp refuse(conn, code, error \\ nil) do
    {status, message, hint} = Map.fetch!(@errors, code)
    body = %{code: code, message: message, hint: hint}
    body = if error, do: Map.put(body, :details, FormErrors.details(error)), else: body
    conn |> put_status(status) |> json(%{error: body})
  end
end
