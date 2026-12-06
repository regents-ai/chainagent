defmodule Chainagent.Research.ActivityAgent do
  @moduledoc """
  Agent-surface operations for the chronological Feed (`activity_list`,
  `activity_following`) and Follows (`follows_mine`, `follows_add`,
  `follows_remove`), answering the same JSON across HTTP, WebMCP, MCP and CLI.
  """

  use Ash.Resource.Actions.Implementation

  alias Chainagent.Actors.{Agent, System}
  alias Chainagent.{Agents, Research}
  alias Chainagent.Agents.Operation
  alias Chainagent.Research.{AgentRead, AgentRefused, Follow}

  @entry_loads [
    :actor_person,
    :source,
    :stream,
    :user_feed,
    :take,
    chain: [:owner_person, :supporting_count, :disputing_count, :source_count]
  ]

  @impl true
  def run(input, opts, context), do: op(Keyword.fetch!(opts, :op), input.arguments, context)

  defp op(:activity, args, _context) do
    with {:ok, page} <-
           page(
             args,
             &Research.list_feed_stream(%{scope: :everyone, kind: args[:kind]},
               page: &1,
               load: @entry_loads
             )
           ) do
      {:ok, %{entries: Enum.map(page.results, &entry/1), pagination: pagination(page)}}
    end
  end

  defp op(:following, args, %{actor: %Agent{pairing: :active} = actor}) do
    with {:ok, page} <-
           page(
             args,
             &Research.list_feed_stream(%{scope: :following, kind: args[:kind]},
               page: &1,
               load: @entry_loads,
               actor: actor
             )
           ) do
      {:ok, %{entries: Enum.map(page.results, &entry/1), pagination: pagination(page)}}
    end
  end

  defp op(:my_follows, args, %{actor: %Agent{pairing: :active} = actor}) do
    with {:ok, page} <-
           page(
             args,
             &Research.list_my_follows(page: &1, load: [:subject_chain], actor: actor)
           ) do
      {:ok, %{follows: Enum.map(page.results, &follow_map/1), pagination: pagination(page)}}
    end
  end

  defp op(:follow, args, %{actor: %Agent{pairing: :active} = actor}) do
    run_write("follows_add", args, actor, fn -> create_follow(args, actor) end)
  end

  defp op(:unfollow, args, %{actor: %Agent{pairing: :active} = actor}) do
    run_write("follows_remove", args, actor, fn -> remove_follow(args, actor) end)
  end

  defp op(paired, _args, %{actor: %Agent{pairing: :none}})
       when paired in [:following, :my_follows, :follow, :unfollow],
       do: refuse("agent_not_paired")

  defp op(paired, _args, %{actor: %Agent{}})
       when paired in [:following, :my_follows, :follow, :unfollow],
       do: refuse("person_not_here")

  defp create_follow(%{kind: :person, person_id: id}, actor) when is_integer(id) do
    Research.follow_person(%{subject_person_id: id}, actor: actor)
  end

  defp create_follow(%{kind: :chain, chain_id: id}, actor) when is_binary(id) do
    Research.follow_chain(%{subject_chain_id: id}, actor: actor)
  end

  defp create_follow(_args, _actor), do: refuse("invalid_change")

  defp remove_follow(%{follow: id}, actor) do
    case Research.get_follow(id, actor: actor) do
      {:ok, %Follow{} = follow} ->
        Research.unfollow(follow, actor: actor, return_destroyed?: true)

      {:ok, nil} ->
        refuse("follow_not_found")

      {:error, error} ->
        {:error, error}
    end
  end

  defp run_write(capability, args, actor, action_fn) do
    fingerprint = fingerprint(args)

    case Agents.get_operation(actor.agent_id, capability, args.operation_id, actor: %System{}) do
      {:ok, nil} ->
        transact_write(capability, fingerprint, args, actor, action_fn)

      {:ok, %Operation{fingerprint: ^fingerprint} = op} ->
        {:ok, %{outcome: "duplicate", id: op.result_id}}

      {:ok, _other} ->
        refuse("idempotency_conflict")

      {:error, error} ->
        {:error, error}
    end
  end

  defp transact_write(capability, fingerprint, args, actor, action_fn) do
    result =
      Ash.transact([Follow, Operation], fn ->
        with {:ok, record} <- action_fn.(),
             do: settle_write(record, capability, fingerprint, args.operation_id, actor)
      end)

    case result do
      {:ok, answer} -> {:ok, answer}
      {:error, error} -> {:error, wrap_error(error)}
    end
  end

  defp settle_write(
         %{__metadata__: %{research_existing: true}} = record,
         _cap,
         _fp,
         _key,
         _actor
       ),
       do: {:ok, %{outcome: "duplicate", id: record.id}}

  defp settle_write(record, capability, fingerprint, key, actor),
    do: record_op(capability, fingerprint, key, actor, record.id)

  defp record_op(capability, fingerprint, key, actor, id) do
    op = %{
      principal: actor.agent_id,
      capability: capability,
      operation_key: key,
      fingerprint: fingerprint,
      result_id: id
    }

    with {:ok, _saved} <- Agents.record_operation(op, actor: %System{}),
         do: {:ok, %{outcome: "accepted", id: id}}
  end

  defp wrap_error(error) do
    case Ash.Error.to_error_class(error) do
      %Ash.Error.Invalid{errors: errors} = invalid ->
        Enum.find(errors, &is_struct(&1, AgentRefused)) ||
          AgentRefused.exception(code: "invalid_change", cause: invalid)

      %Ash.Error.Forbidden{} ->
        AgentRefused.exception(code: "agent_not_paired")

      other ->
        other
    end
  end

  defp page(args, read) do
    opts = Enum.reject([after: args[:after], limit: args[:limit]], &is_nil(elem(&1, 1)))

    case read.(opts) do
      {:ok, page} -> {:ok, page}
      {:error, %Ash.Error.Invalid{}} -> refuse("invalid_cursor")
      {:error, error} -> {:error, error}
    end
  end

  defp pagination(page) do
    next =
      case page do
        %{more?: true, results: [_ | _] = results} -> List.last(results).__metadata__.keyset
        _other -> nil
      end

    %{has_more: page.more?, next_cursor: next}
  end

  defp entry(entry) do
    %{
      id: entry.id,
      kind: entry.kind,
      at: entry.inserted_at,
      actor_id: entry.actor_id,
      actor:
        entry.actor_person && Map.take(entry.actor_person, [:name, :wallet, :ens_name, :picture]),
      summary: entry.summary,
      before_supporting: entry.before_supporting,
      before_disputing: entry.before_disputing,
      after_supporting: entry.after_supporting,
      after_disputing: entry.after_disputing,
      chain: entry.chain && chain_summary(entry.chain),
      take: entry.take && take_summary(entry.take),
      data_feed: feed_summary(entry.user_feed, entry.stream),
      source: entry.source && AgentRead.source(entry.source)
    }
  end

  defp chain_summary(chain) do
    %{
      id: chain.id,
      title: chain.title,
      claim: chain.claim,
      revision: chain.revision,
      supporting_count: chain.supporting_count,
      disputing_count: chain.disputing_count,
      source_count: chain.source_count
    }
  end

  defp take_summary(take) do
    %{
      id: take.id,
      title: take.title,
      category: take.category,
      published_at: take.published_at
    }
  end

  defp feed_summary(%{id: id, name: name, url: url, category: cat}, _stream),
    do: %{id: id, name: name, url: url, category: cat, origin: "user_feed"}

  defp feed_summary(_user_feed, %{id: id, name: name, url: url}),
    do: %{id: id, name: name, url: url, category: "site_stream", origin: "stream"}

  defp feed_summary(_user_feed, _stream), do: nil

  defp follow_map(follow) do
    %{
      id: follow.id,
      kind: follow.subject_kind,
      person_id: follow.subject_person_id,
      chain_id: follow.subject_chain_id,
      inserted_at: follow.inserted_at
    }
  end

  defp fingerprint(args) do
    args
    |> Map.delete(:operation_id)
    |> Enum.sort()
    |> Enum.map(&Jason.encode!(Tuple.to_list(&1)))
    |> Operation.fingerprint()
  end

  defp refuse(code), do: {:error, AgentRefused.exception(code: code)}
end
