defmodule Chainagent.Autotake.Operations do
  @moduledoc "Take and Buzz operations shared by HTTP, the hosted agent tools and the website."

  require Logger
  alias AshStateMachine.Errors.NoMatchingTransition
  alias Chainagent.Agents.Operation
  alias Chainagent.Autotake
  alias Chainagent.Autotake.{BuzzPost, Portfolio, Runner, Take}
  alias Chainagent.Research
  alias Chainagent.Research.TakeScaffold
  alias ChainagentWeb.{AutotakeJSON, FormErrors, WriteLimit}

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
      {503, "Market data is stale; paper order simulation is paused until fresh prices arrive.",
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

  @private ~w(takes_mine takes_create takes_update takes_publish takes_resolve takes_fork takes_add_evidence strategies_run buzz_post)a
  def run(action, _input, nil) when action in @private,
    do: refuse("authentication_required")

  def run(:takes_list, input, actor), do: takes_list(input, actor)
  def run(:takes_scaffold, input, actor), do: takes_scaffold(input, actor)
  def run(:takes_mine, input, actor), do: takes_mine(input, actor)
  def run(:takes_get, input, actor), do: takes_get(input, actor)
  def run(:takes_create, input, actor), do: takes_create(input, actor)
  def run(:takes_update, input, actor), do: takes_update(input, actor)
  def run(:takes_publish, input, actor), do: takes_publish(input, actor)
  def run(:takes_resolve, input, actor), do: takes_resolve(input, actor)
  def run(:takes_fork, input, actor), do: takes_fork(input, actor)
  def run(:takes_add_evidence, input, actor), do: takes_add_evidence(input, actor)
  def run(:strategies_run, input, actor), do: strategies_run(input, actor)
  def run(:portfolios_performance, input, actor), do: portfolios_performance(input, actor)
  def run(:buzz_list, input, actor), do: buzz_list(input, actor)
  def run(:buzz_post, input, actor), do: buzz_post(input, actor)

  # GET /api/v1/takes/scaffold — Plain-English Take -> Cause & Effect Chain, affected predictions, tokens & feeds.
  defp takes_scaffold(params, _actor) do
    raw = params["take"]

    if is_binary(raw) and String.length(String.trim(raw)) >= 5 and String.length(raw) <= 1000 do
      scaffold = TakeScaffold.build(raw, include_db_markets?: true)
      success(TakeScaffold.to_json(scaffold))
    else
      refuse("invalid_take")
    end
  end

  # GET /api/v1/takes — Public published takes for the Board (supports ?category=, ?q=, ?limit=).
  defp takes_list(params, _actor) do
    with {:ok, limit} <- parse_limit(params["limit"]),
         {:ok, takes} <-
           Autotake.list_published_takes(
             %{
               category: filter_string(params["category"]),
               q: filter_string(params["q"]),
               limit: limit
             },
             actor: nil,
             load: Autotake.take_loads()
           ) do
      success(%{
        takes: Enum.map(takes, &AutotakeJSON.take/1),
        count: length(takes),
        paper_only: true
      })
    else
      {:error, :invalid_limit} ->
        refuse("invalid_limit")

      {:error, error} ->
        unavailable(error)
    end
  end

  # POST /api/v1/takes/mine — Signed list of caller's own takes (drafts, published, archived).
  defp takes_mine(body, actor) do
    with {:ok, limit} <- parse_limit(body["limit"]),
         {:ok, takes} <-
           Autotake.list_my_takes(%{limit: limit}, actor: actor, load: Autotake.take_loads()) do
      success(%{
        takes: Enum.map(takes, &AutotakeJSON.take/1),
        count: length(takes),
        paper_only: true
      })
    else
      {:error, :invalid_limit} ->
        refuse("invalid_limit")

      {:error, error} ->
        unavailable(error)
    end
  end

  # GET /api/v1/takes/:id — Public for published takes; owner/paired agent may also read drafts.
  defp takes_get(%{"id" => id}, actor) do
    case Autotake.get_take(id, actor: actor, load: Autotake.take_loads()) do
      {:ok, %Take{} = take} ->
        success(%{
          take: AutotakeJSON.take(take),
          receipts: load_take_receipts(take, actor),
          buzz: load_take_buzz(take.id, actor)
        })

      {:ok, nil} ->
        refuse("take_not_found")

      {:error, error}
      when is_struct(error, Ash.Error.Invalid) or is_struct(error, Ash.Error.Forbidden) ->
        refuse("take_not_found")

      {:error, error} ->
        unavailable(error)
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
  defp takes_create(body, actor) do
    attrs = take_create_attrs(body)

    with {:ok, nil} <- earlier_take(attrs.operation_id, actor),
         {:ok, take} <- Autotake.create_take(attrs, actor: actor, load: Autotake.take_loads()) do
      created(%{take: AutotakeJSON.take(take)})
    else
      {:ok, %Take{} = existing} ->
        reply_take_idempotency(existing, attrs, actor)

      {:error, error} ->
        reconcile_take_create(error, attrs, actor)
    end
  end

  defp reconcile_take_create(error, attrs, actor) do
    with true <- Operation.pk_conflict?(error),
         {:ok, %Take{} = existing} <- earlier_take(attrs.operation_id, actor) do
      reply_take_idempotency(existing, attrs, actor)
    else
      _other -> refuse_change(error, "invalid_take")
    end
  end

  # PATCH /api/v1/takes/:id — Update own Take (strict owner isolation).
  defp takes_update(%{"id" => id} = body, actor) do
    with {:ok, %Take{} = take} <- load_owned_take(id, actor),
         {:ok, updated} <-
           Autotake.update_take(take, take_update_attrs(body),
             actor: actor,
             load: Autotake.take_loads()
           ) do
      success(%{take: AutotakeJSON.take(updated)})
    else
      {:error, :not_found} -> refuse("take_not_found")
      {:error, :forbidden} -> refuse("not_take_owner")
      {:error, error} -> refuse_change(error, "invalid_take")
    end
  end

  # POST /api/v1/takes/:id/publish — Publish own draft Take to Board and post Buzz summary.
  defp takes_publish(%{"id" => id}, actor) do
    case load_owned_take(id, actor) do
      {:ok, %Take{status: :published}} -> refuse("already_published")
      {:ok, %Take{} = take} -> do_publish_take(take, actor)
      {:error, :not_found} -> refuse("take_not_found")
      {:error, :forbidden} -> refuse("not_take_owner")
    end
  end

  defp do_publish_take(take, actor) do
    case Autotake.publish_take(take, %{}, actor: actor, load: Autotake.take_loads()) do
      {:ok, published} ->
        maybe_announce_publish(published, actor)
        success(%{take: AutotakeJSON.take(published)})

      {:error, error} ->
        if already_published_error?(error),
          do: refuse("already_published"),
          else: refuse_change(error, "invalid_take")
    end
  end

  defp already_published_error?(%Ash.Error.Invalid{errors: errors}),
    do: Enum.any?(errors, &is_struct(&1, NoMatchingTransition))

  defp already_published_error?(_error), do: false

  # Owner resolves a Take's forecast outcome once the target date or event passes.
  defp takes_resolve(%{"id" => id} = body, actor) do
    outcome =
      case body["forecast_outcome"] do
        "confirmed" -> :confirmed
        "falsified" -> :falsified
        _ -> nil
      end

    with {:outcome, true} <- {:outcome, outcome in [:confirmed, :falsified]},
         {:ok, %Take{} = take} <- Autotake.get_take(id, actor: actor),
         {:owner, true} <- {:owner, take.human_account_id == actor.human_account_id},
         {:ok, resolved} <-
           Autotake.resolve_take_forecast(
             take,
             %{
               forecast_outcome: outcome,
               forecast_resolved_value: blank_to_nil(body["forecast_resolved_value"])
             },
             actor: actor,
             load: Autotake.take_loads()
           ) do
      success(%{take: AutotakeJSON.take(resolved)})
    else
      {:outcome, false} -> refuse("invalid_take")
      {:owner, false} -> refuse("not_take_owner")
      {:ok, nil} -> refuse("take_not_found")
      {:error, error} -> refuse_change(error, "invalid_take")
    end
  end

  defp blank_to_nil(nil), do: nil

  defp blank_to_nil(val) when is_binary(val) do
    case String.trim(val) do
      "" -> nil
      clean -> clean
    end
  end

  # POST /api/v1/takes/:id/fork — Fork a published Take into caller's own Take.
  defp takes_fork(%{"id" => id} = body, actor) do
    with {:earlier, {:ok, nil}} <- {:earlier, earlier_take(body["operation_id"], actor)},
         {:parent, {:ok, %Take{status: :published} = parent}} <-
           {:parent, Autotake.get_take(id, actor: actor)} do
      create_forked_take(parent, body, actor)
    else
      {:earlier, {:ok, %Take{} = existing}} ->
        reply_fork_idempotency(existing, id, body, actor)

      {:parent, {:error, error}} ->
        refuse_change(error, "invalid_take")

      {:parent, _other} ->
        refuse("take_not_found")
    end
  end

  defp create_forked_take(parent, body, actor) do
    case Autotake.fork_take(fork_take_attrs(parent, body),
           actor: actor,
           load: Autotake.take_loads()
         ) do
      {:ok, forked} ->
        created(%{take: AutotakeJSON.take(forked)})

      {:error, error} ->
        reconcile_fork_create(error, parent.id, body, actor)
    end
  end

  defp reconcile_fork_create(error, parent_id, body, actor) do
    with true <- Operation.pk_conflict?(error),
         {:ok, %Take{} = existing} <- earlier_take(body["operation_id"], actor) do
      reply_fork_idempotency(existing, parent_id, body, actor)
    else
      _other -> refuse_change(error, "invalid_take")
    end
  end

  defp fork_take_attrs(parent, body) do
    defaults = %{
      title: fork_title(parent.title),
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

  @doc false
  def fork_title(title) when is_binary(title) do
    suffix = " (Fork)"
    max_base = 160 - String.length(suffix)
    base = title |> String.trim() |> String.slice(0, max_base) |> String.trim_trailing()
    base <> suffix
  end

  def fork_title(_other), do: "Untitled (Fork)"

  # POST /api/v1/takes/:id/evidence — Add sanitized evidence to own Take.
  defp takes_add_evidence(%{"id" => id} = body, actor) do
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
      created(%{evidence: AutotakeJSON.evidence(ev)})
    else
      {:error, :not_found} -> refuse("take_not_found")
      {:error, :forbidden} -> refuse("not_take_owner")
      {:error, error} -> refuse_change(error, "invalid_evidence")
    end
  end

  # POST /api/v1/strategies — Define and deterministically simulate a strategy on a paper portfolio.
  defp strategies_run(body, actor) do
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
        status = if result.replayed?, do: 200, else: 201

        success(status, %{
          execution_id: result.execution_id,
          replayed: result.replayed?,
          strategy: AutotakeJSON.strategy(result.strategy),
          portfolio: AutotakeJSON.portfolio_summary(result.portfolio),
          summary: result.summary,
          receipts: Enum.map(result.receipts, &AutotakeJSON.receipt/1)
        })

      {:error, code, detail} ->
        render_strategy_error(code, detail)
    end
  end

  defp render_strategy_error(:not_take_owner, _msg), do: refuse("not_take_owner")
  defp render_strategy_error(:take_not_found, _msg), do: refuse("take_not_found")

  defp render_strategy_error(:short_selling_not_supported, _msg),
    do: refuse("short_selling_not_supported")

  defp render_strategy_error(:stale_market_data, _msg),
    do: refuse("stale_market_data")

  defp render_strategy_error(_code, %Ash.Error.Invalid{} = error),
    do: refuse_change(error, "invalid_strategy")

  defp render_strategy_error(_code, msg) when is_binary(msg),
    do: refuse_with_detail("invalid_strategy", msg)

  defp render_strategy_error(_code, error),
    do: unavailable(error)

  # GET /api/v1/portfolios/:id/performance — Public when take is published, else owner only.
  defp portfolios_performance(%{"id" => id}, actor) do
    case Autotake.get_portfolio(id, actor: actor) do
      {:ok, %Portfolio{} = portfolio} ->
        receipts =
          case Autotake.list_portfolio_receipts(portfolio.id, actor: actor) do
            {:ok, list} -> list
            _other -> []
          end

        success(%{performance: AutotakeJSON.portfolio_performance(portfolio, receipts)})

      {:ok, nil} ->
        refuse("portfolio_not_found")

      {:error, %Ash.Error.Invalid{}} ->
        refuse("portfolio_not_found")

      {:error, %Ash.Error.Forbidden{}} ->
        refuse("portfolio_not_found")

      {:error, error} ->
        unavailable(error)
    end
  end

  # GET /api/v1/buzz — Public Buzz feed (optional take_id & limit filters).
  defp buzz_list(params, _actor) do
    with {:ok, limit} <- parse_limit(params["limit"]),
         {:ok, posts} <- fetch_public_buzz(params["take_id"]) do
      sliced = Enum.take(posts, limit)

      success(%{posts: Enum.map(sliced, &AutotakeJSON.buzz_post/1), count: length(sliced)})
    else
      {:error, :invalid_limit} ->
        refuse("invalid_limit")

      {:error, %Ash.Error.Invalid{}} ->
        success(%{posts: [], count: 0})

      {:error, error} ->
        unavailable(error)
    end
  end

  # POST /api/v1/buzz — Post update, critique, or reply to native Buzz feed.
  defp buzz_post(body, actor) do
    ref_takes = parse_uuid_list(body["referenced_take_ids"])
    ref_chains = parse_uuid_list(body["referenced_chain_ids"])

    with {:earlier, {:ok, nil}} <- {:earlier, earlier_buzz(body["operation_id"], actor)},
         {:target, :ok} <- {:target, verify_buzz_target(body["take_id"], actor)},
         {:parent, :ok} <- {:parent, verify_parent_post(body["parent_post_id"], actor)},
         {:ref_takes, {:ok, clean_takes}} <-
           {:ref_takes, verify_referenced_takes(ref_takes, body["take_id"])},
         {:ref_chains, {:ok, clean_chains}} <-
           {:ref_chains, verify_referenced_chains(ref_chains)},
         {:create, {:ok, post}} <-
           {:create,
            Autotake.create_buzz_post(
              %{
                take_id: body["take_id"],
                parent_post_id: body["parent_post_id"],
                kind: parse_buzz_kind(body["kind"]),
                subject: body["subject"],
                content: body["content"],
                referenced_take_ids: clean_takes,
                referenced_chain_ids: clean_chains,
                nostr_event_id: body["nostr_event_id"],
                nostr_pubkey: body["nostr_pubkey"],
                operation_id: body["operation_id"]
              },
              actor: actor
            )} do
      created(%{post: AutotakeJSON.buzz_post(post)})
    else
      {:earlier, {:ok, %BuzzPost{} = existing}} ->
        reply_buzz_idempotency(existing, body)

      {:target, {:error, :not_found}} ->
        refuse("take_not_found")

      {:parent, {:error, :not_found}} ->
        refuse_with_detail("invalid_buzz", "Parent post could not be found.")

      {:ref_takes, {:error, :not_found}} ->
        refuse("take_not_found")

      {:ref_chains, {:error, :not_found}} ->
        refuse_with_detail("invalid_buzz", "Referenced chain must be public and exist.")

      {:create, {:error, error}} ->
        reconcile_buzz_create(error, body, actor)
    end
  end

  defp reconcile_buzz_create(error, body, actor) do
    with true <- Operation.pk_conflict?(error),
         {:ok, %BuzzPost{} = existing} <- earlier_buzz(body["operation_id"], actor) do
      reply_buzz_idempotency(existing, body)
    else
      _other -> refuse_change(error, "invalid_buzz")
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

  defp verify_parent_post(nil, _actor), do: :ok
  defp verify_parent_post("", _actor), do: :ok

  defp verify_parent_post(parent_id, actor) do
    case Autotake.get_buzz_post(parent_id, actor: actor) do
      {:ok, %BuzzPost{}} -> :ok
      _other -> {:error, :not_found}
    end
  end

  defp verify_referenced_takes(ids, primary_take_id) do
    extras = ids |> Enum.reject(&(&1 == primary_take_id)) |> Enum.take(10)
    verify_all_exist(extras, &Autotake.list_published_takes_listed(&1, actor: nil))
  end

  defp verify_referenced_chains(ids) do
    chains = Enum.take(ids, 10)
    verify_all_exist(chains, &Research.list_public_chains_listed(&1, actor: nil))
  end

  defp verify_all_exist([], _list_fn), do: {:ok, []}

  defp verify_all_exist(ids, list_fn) do
    with {:ok, uuids} <- cast_uuids(ids),
         {:ok, found} <- list_fn.(uuids),
         true <- length(found) == length(uuids) do
      {:ok, uuids}
    else
      _missing -> {:error, :not_found}
    end
  end

  defp cast_uuids(ids) do
    ids
    |> Enum.reduce_while({:ok, []}, fn id, {:ok, acc} ->
      case Ecto.UUID.cast(id) do
        {:ok, uuid} -> {:cont, {:ok, [uuid | acc]}}
        :error -> {:halt, :error}
      end
    end)
    |> case do
      {:ok, uuids} -> {:ok, uuids |> Enum.reverse() |> Enum.uniq()}
      :error -> :error
    end
  end

  defp parse_uuid_list(list) when is_list(list) do
    list
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp parse_uuid_list(_other), do: []

  defp reply_take_idempotency(%Take{} = existing, attrs, actor) do
    # Cast the retry as the resource did on write, comparing any supplied optional
    # forecast fields while tolerating retries that omit optional fields.
    compared =
      attrs
      |> Map.delete(:operation_id)
      |> Map.reject(fn {k, v} ->
        k in [:forecast_value, :forecast_date, :forecast_confidence] and is_nil(v)
      end)

    retry = Ash.Changeset.change_attributes(Ash.Changeset.new(existing), compared)

    if is_nil(existing.parent_take_id) and retry.valid? and retry.attributes == %{} do
      loaded = Ash.load!(existing, Autotake.take_loads(), actor: actor)
      success(%{take: AutotakeJSON.take(loaded), duplicate: true})
    else
      refuse("idempotency_conflict")
    end
  end

  defp reply_fork_idempotency(%Take{} = existing, parent_id, body, actor) do
    same_parent? = existing.parent_take_id == parent_id
    same_title? = is_nil(body["title"]) or existing.title == body["title"]

    if same_parent? and same_title? do
      loaded = Ash.load!(existing, Autotake.take_loads(), actor: actor)
      success(%{take: AutotakeJSON.take(loaded), duplicate: true})
    else
      refuse("idempotency_conflict")
    end
  end

  defp reply_buzz_idempotency(%BuzzPost{} = existing, body) do
    same? = existing.content == body["content"] and existing.take_id == body["take_id"]

    if same? do
      success(%{post: AutotakeJSON.buzz_post(existing), duplicate: true})
    else
      refuse("idempotency_conflict")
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

  defp filter_string(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp filter_string(_other), do: nil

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

  defp refuse_change(%Ash.Error.Invalid{} = error, code) do
    case WriteLimit.retry_after(error) do
      nil -> refuse(code, error)
      seconds -> limited(seconds)
    end
  end

  defp refuse_change(%Ash.Error.Forbidden{}, _code), do: refuse("not_take_owner")

  defp refuse_change(error, _code),
    do: unavailable(error)

  defp success(body), do: success(200, body)
  defp created(body), do: success(201, body)
  defp success(status, body), do: {:ok, status, body}

  defp unavailable(error) do
    class =
      case error do
        %{__struct__: module} -> module
        _other -> :unclassified
      end

    Logger.error("Autotake failed: #{inspect(class)}")
    refuse("autotake_unavailable")
  end

  defp limited(seconds) do
    {status, message, hint} = WriteLimit.refusal()

    {:error, status,
     %{error: %{code: "too_many_requests", message: message, hint: hint, retry_after: seconds}}}
  end

  defp refuse_with_detail(code, detail), do: refusal(code, %{detail: detail})
  defp refuse(code), do: refusal(code, %{})
  defp refuse(code, error), do: refusal(code, %{details: FormErrors.details(error)})

  @doc false
  def refusal(code, extra) do
    {status, message, hint} = Map.fetch!(@errors, code)
    {:error, status, %{error: Map.merge(%{code: code, message: message, hint: hint}, extra)}}
  end
end
