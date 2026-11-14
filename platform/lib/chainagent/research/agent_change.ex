defmodule Chainagent.Research.AgentChange do
  @moduledoc """
  A paired agent's change to a chain, the same on every surface:
  `%{outcome: "accepted" | "duplicate", chain_id, revision, id}`, where
  `revision` is the chain's revision after the change and `id` the chain, node,
  citation or link it made, changed or removed. A suggestion or dispute put to a
  chain, or one dismissed, answered or withdrawn, answers its own `id` and
  leaves the chain's revision as it is; an accepted one answers the node,
  citation or link it made.

  Only the chain's owner, through the agent, changes the chain and answers its
  suggestions and disputes; an agent suggests to, or disputes, any chain it may
  read, and withdraws its person's own suggestion or dispute.

  The agent's `operation_id` is spent once (`Chainagent.Agents.Operation`, for
  the capability `chains_<change>`), in the same transaction as the change and
  after it, so the row names what the change wrote. The database holds one row
  for each agent, capability and key: of two calls with one key at once, the
  second waits on the first's row, fails, and answers as a reuse. The key's
  fingerprint is taken from every input but the key itself.

  A reuse with the same input answers `duplicate`, the first answer again, once
  the chain is read again as the agent and is still its person's; nothing is
  written. A reuse with any other input is refused as `idempotency_conflict`. An
  add answered by the citation or link already there
  (`Chainagent.Research.Changes.ReturnExisting`) also answers `duplicate`, with
  the chain's revision as it stands, and spends no key.

  Every refusal is one `Chainagent.Research.AgentRefused`: a chain the agent may
  not read is `chain_not_found`, someone else's is `not_chain_owner`, a stale
  `expected_revision` is `revision_conflict`, a chain's rule its own code, a
  suggestion or dispute answered or withdrawn already `not_open`, someone else's
  suggestion to withdraw `not_suggester` and dispute `not_disputer`, a dispute
  to a private chain `chain_not_public`, a writer
  past their allowance `too_many_requests`
  with `retry_after`, and input the change cannot take `invalid_change`.
  """

  use Ash.Resource.Actions.Implementation

  alias Ash.Error.Changes.InvalidAttribute
  alias Chainagent.Actors.{Agent, System}
  alias Chainagent.Agents
  alias Chainagent.Agents.Operation
  alias Chainagent.Research
  alias Chainagent.Research.{AgentRefused, Chain, Conflict, Refused, Settled}

  # The changes an agent sends to any chain it may read; every other is to its
  # person's own chain.
  @to_any_chain [
    :suggest_evidence,
    :suggest_source,
    :suggest_link,
    :withdraw_suggestion,
    :dispute_node,
    :dispute_link,
    :withdraw_dispute
  ]

  @impl true
  def run(input, opts, %{actor: %Agent{pairing: :active} = actor}) do
    change = Keyword.fetch!(opts, :change)
    args = input.arguments
    capability = "chains_#{change}"
    fingerprint = fingerprint(args)

    case spent(actor, capability, args.operation_id) do
      {:ok, nil} -> write(change, capability, fingerprint, args, actor)
      {:ok, operation} -> reuse(operation, change, fingerprint, args, actor)
      {:error, error} -> {:error, error}
    end
  end

  def run(_input, _opts, %{actor: %Agent{pairing: :none}}), do: refuse("agent_not_paired")
  def run(_input, _opts, %{actor: %Agent{}}), do: refuse("person_not_here")

  defp write(change, capability, fingerprint, args, actor) do
    result =
      Ash.transact([Chain, Operation], fn ->
        with {:ok, chain} <- chain(change, args[:chain], actor),
             {:ok, record} <- change(change, chain, args, actor),
             do: settle(record, chain, capability, fingerprint, args, actor)
      end)

    case result do
      {:ok, answer} -> {:ok, answer}
      {:error, error} -> answer_spent(error, change, capability, fingerprint, args, actor)
    end
  end

  # An add answered by the citation or link already there spends no key; any other
  # change spends it on what it wrote, a new chain on itself.
  defp settle(record, chain, capability, fingerprint, args, actor) do
    cond do
      record.__metadata__[:research_existing] ->
        answer("duplicate", chain.id, chain.revision, record.id)

      chain ->
        spend(capability, fingerprint, args, actor, chain.id, record.id, revision(args, chain))

      true ->
        spend(capability, fingerprint, args, actor, record.id, record.id, 0)
    end
  end

  defp spend(capability, fingerprint, args, actor, chain_id, id, revision) do
    operation = %{
      principal: actor.agent_id,
      capability: capability,
      operation_key: args.operation_id,
      fingerprint: fingerprint,
      result_id: id
    }

    with {:ok, _operation} <- Agents.record_operation(operation, actor: %System{}),
         do: answer("accepted", chain_id, revision, id)
  end

  # The key was spent by a call that committed while this one waited.
  defp answer_spent(error, change, capability, fingerprint, args, actor) do
    case spent(actor, capability, args.operation_id) do
      {:ok, %Operation{} = operation} -> reuse(operation, change, fingerprint, args, actor)
      {:ok, nil} -> {:error, refusal(error)}
      {:error, error} -> {:error, error}
    end
  end

  defp reuse(%Operation{fingerprint: fingerprint} = operation, change, fingerprint, args, actor) do
    chain_id = if change == :create, do: operation.result_id, else: args.chain

    with {:ok, chain} <- chain(change, chain_id, actor) do
      revision = if change == :create, do: 0, else: revision(args, chain)
      {:ok, answer("duplicate", chain.id, revision, operation.result_id)}
    end
  end

  defp reuse(_operation, _change, _fingerprint, _args, _actor), do: refuse("idempotency_conflict")

  # The chain the change is to, as the agent reads it, and its person's unless
  # the change is one sent to any chain.
  defp chain(:create, nil, _actor), do: {:ok, nil}

  defp chain(change, id, actor) when change in @to_any_chain do
    case Research.get_chain(id, actor: actor) do
      {:ok, %Chain{} = chain} -> {:ok, chain}
      {:ok, nil} -> refuse("chain_not_found")
      {:error, error} -> {:error, error}
    end
  end

  defp chain(_change, id, actor) do
    case Research.get_chain(id, actor: actor) do
      {:ok, %Chain{owner_id: owner} = chain} when owner == actor.human_account_id -> {:ok, chain}
      {:ok, %Chain{}} -> refuse("not_chain_owner")
      {:ok, nil} -> refuse("chain_not_found")
      {:error, error} -> {:error, error}
    end
  end

  defp change(:create, nil, args, actor),
    do: Research.create_chain(Map.take(args, [:title, :claim, :description, :mode]), actor: actor)

  defp change(:edit, chain, args, actor),
    do:
      Research.edit_chain(chain, take(args, [:title, :claim, :description, :mode]), actor: actor)

  defp change(:publish, chain, args, actor),
    do: Research.publish_chain(chain, take(args, []), actor: actor)

  defp change(:unpublish, chain, args, actor),
    do: Research.unpublish_chain(chain, take(args, []), actor: actor)

  defp change(:add_evidence, chain, args, actor),
    do: add_node(chain, :evidence, take(args, [:title, :comment, :event_on, :sources]), actor)

  defp change(:add_point, chain, args, actor),
    do: add_node(chain, :point, take(args, [:title, :comment, :event_on]), actor)

  defp change(:add_reference, chain, args, actor) do
    with {:ok, _referenced} <-
           found(
             Research.get_chain(args.referenced_chain_id, actor: actor),
             "referenced_chain_not_found"
           ),
         do:
           add_node(chain, :chain, take(args, [:referenced_chain_id, :comment, :event_on]), actor)
  end

  defp change(:edit_node, chain, args, actor) do
    with {:ok, node} <-
           in_chain(Research.get_node(args.node, actor: actor), chain, "node_not_found"),
         do: Research.edit_node(node, take(args, [:title, :comment, :event_on]), actor: actor)
  end

  defp change(:remove_node, chain, args, actor) do
    with {:ok, node} <-
           in_chain(Research.get_node(args.node, actor: actor), chain, "node_not_found"),
         do: Research.remove_node(node, take(args, []), actor: actor, return_destroyed?: true)
  end

  defp change(:add_source, chain, args, actor) do
    with {:ok, node} <-
           in_chain(Research.get_node(args.node, actor: actor), chain, "node_not_found") do
      params = take(args, [:url, :title, :publisher, :published_on, :first_hand])
      Research.add_citation(node.id, params, actor: actor)
    end
  end

  defp change(:remove_source, chain, args, actor) do
    citation = Research.get_citation(args.citation, actor: actor, load: [:node])

    with {:ok, citation} <- found(citation, "citation_not_found"),
         {:ok, _node} <- in_chain({:ok, citation.node}, chain, "citation_not_found"),
         do:
           Research.remove_citation(citation, take(args, []),
             actor: actor,
             return_destroyed?: true
           )
  end

  defp change(:add_link, chain, args, actor),
    do:
      Research.add_link(chain.id, take(args, [:from_node_id, :to_node_id, :relation]),
        actor: actor
      )

  defp change(:remove_link, chain, args, actor) do
    with {:ok, link} <-
           in_chain(Research.get_link(args.link, actor: actor), chain, "link_not_found"),
         do: Research.remove_link(link, take(args, []), actor: actor, return_destroyed?: true)
  end

  defp change(:suggest_evidence, chain, args, actor) do
    params =
      args
      |> Map.take([
        :title,
        :url,
        :publisher,
        :published_on,
        :first_hand,
        :event_on,
        :comment,
        :reason
      ])
      |> Map.merge(%{
        kind: :evidence,
        to_node_id: args[:place_node_id],
        relation: args[:place_relation]
      })

    Research.suggest(chain.id, params, actor: actor)
  end

  defp change(:suggest_source, chain, args, actor) do
    params =
      args
      |> Map.take([:url, :title, :publisher, :published_on, :first_hand, :reason])
      |> Map.merge(%{kind: :source, node_id: args.node})

    Research.suggest(chain.id, params, actor: actor)
  end

  defp change(:suggest_link, chain, args, actor) do
    params =
      args
      |> Map.take([:from_node_id, :to_node_id, :relation, :reason])
      |> Map.put(:kind, :link)

    Research.suggest(chain.id, params, actor: actor)
  end

  defp change(:accept_suggestion, chain, args, actor) do
    params =
      args
      |> Map.take([:title, :event_on, :expected_revision])
      |> renamed(args, place_node_id: :to_node_id, place_relation: :relation)

    with {:ok, suggestion} <- suggestion(args, chain, actor),
         {:ok, accepted} <- Research.accept_suggestion(suggestion, params, actor: actor),
         do: {:ok, accepted.__metadata__.made}
  end

  defp change(:dismiss_suggestion, chain, args, actor) do
    with {:ok, suggestion} <- suggestion(args, chain, actor),
         do: Research.dismiss_suggestion(suggestion, Map.take(args, [:answer]), actor: actor)
  end

  defp change(:withdraw_suggestion, chain, args, actor) do
    with {:ok, suggestion} <- suggestion(args, chain, actor),
         :ok <- sent_by(suggestion, actor),
         do: Research.withdraw_suggestion(suggestion, %{}, actor: actor, return_destroyed?: true)
  end

  defp change(:dispute_node, chain, args, actor),
    do: open_dispute(chain, Map.put(disputed(args), :node_id, args.node), actor)

  defp change(:dispute_link, chain, args, actor),
    do: open_dispute(chain, Map.put(disputed(args), :link_id, args.link), actor)

  defp change(:accept_dispute, chain, args, actor) do
    with {:ok, dispute} <- dispute(args, chain, actor),
         {:ok, accepted} <-
           Research.accept_dispute(
             dispute,
             Map.take(args, [:title, :event_on, :expected_revision]),
             actor: actor
           ),
         do: {:ok, accepted.__metadata__.made}
  end

  defp change(:reply_dispute, chain, args, actor) do
    with {:ok, dispute} <- dispute(args, chain, actor),
         do:
           Research.reply_to_dispute(dispute, Map.take(args, [:answer, :answer_node_id]),
             actor: actor
           )
  end

  defp change(:withdraw_dispute, chain, args, actor) do
    with {:ok, dispute} <- dispute(args, chain, actor),
         :ok <- disputed_by(dispute, actor),
         do: Research.withdraw_dispute(dispute, %{}, actor: actor)
  end

  defp add_node(chain, kind, params, actor),
    do: Research.add_node(chain.id, Map.put(params, :kind, kind), actor: actor)

  defp suggestion(args, chain, actor),
    do:
      in_chain(
        Research.get_suggestion(args.suggestion, actor: actor),
        chain,
        "suggestion_not_found"
      )

  defp sent_by(%{suggested_by_id: id}, %{human_account_id: id}), do: :ok
  defp sent_by(_suggestion, _actor), do: refuse("not_suggester")

  defp disputed(args), do: Map.take(args, [:url, :title, :publisher, :published_on, :reason])

  # Only a public chain takes disputes, its owner's own included.
  defp open_dispute(%Chain{visibility: :public} = chain, params, actor),
    do: Research.dispute(chain.id, params, actor: actor)

  defp open_dispute(_private, _params, _actor), do: refuse("chain_not_public")

  defp dispute(args, chain, actor),
    do: in_chain(Research.get_dispute(args.dispute, actor: actor), chain, "dispute_not_found")

  defp disputed_by(%{disputed_by_id: id}, %{human_account_id: id}), do: :ok
  defp disputed_by(_dispute, _actor), do: refuse("not_disputer")

  # The inputs sent under the agent's names, under the action's own.
  defp renamed(params, args, names) do
    Enum.reduce(names, params, fn {sent, name}, params ->
      if Map.has_key?(args, sent), do: Map.put(params, name, args[sent]), else: params
    end)
  end

  # The inputs sent of `fields`, with the revision the change was made against
  # and its reason.
  defp take(args, fields), do: Map.take(args, [:expected_revision, :reason | fields])

  defp found({:ok, nil}, code), do: refuse(code)
  defp found(read, _code), do: read

  defp in_chain(read, chain, code) do
    case found(read, code) do
      {:ok, %{chain_id: id} = record} when id == chain.id -> {:ok, record}
      {:ok, _elsewhere} -> refuse(code)
      error -> error
    end
  end

  # The chain's revision after the change: a new chain is 0, a change to the chain
  # moves it on from `expected_revision` by one, and any other leaves it as read.
  defp revision(%{expected_revision: expected}, _chain), do: expected + 1
  defp revision(_args, %Chain{revision: revision}), do: revision

  defp answer(outcome, chain_id, revision, id),
    do: %{outcome: outcome, chain_id: chain_id, revision: revision, id: id}

  defp fingerprint(args) do
    args
    |> Map.delete(:operation_id)
    |> Enum.sort()
    |> Enum.map(&Jason.encode!(Tuple.to_list(&1)))
    |> Operation.fingerprint()
  end

  defp spent(actor, capability, key),
    do: Agents.get_operation(actor.agent_id, capability, key, actor: %System{})

  defp refusal(error) do
    error = Ash.Error.to_error_class(error)
    errors = error.errors

    cond do
      refused = Enum.find(errors, &is_struct(&1, AgentRefused)) ->
        refused

      conflict = Enum.find(errors, &is_struct(&1, Conflict)) ->
        AgentRefused.exception(code: "revision_conflict", revision: conflict.revision)

      rule = Enum.find(errors, &is_struct(&1, Refused)) ->
        AgentRefused.exception(code: Atom.to_string(rule.code), ids: rule.ids)

      Enum.find(errors, &is_struct(&1, Settled)) ->
        AgentRefused.exception(code: "not_open")

      seconds =
          Enum.find_value(errors, &(is_struct(&1, InvalidAttribute) && &1.vars[:retry_after])) ->
        AgentRefused.exception(code: "too_many_requests", retry_after: seconds)

      true ->
        class_refusal(error)
    end
  end

  # The pairing ended while the change ran.
  defp class_refusal(%Ash.Error.Forbidden{}), do: AgentRefused.exception(code: "agent_not_paired")

  defp class_refusal(%Ash.Error.Invalid{} = error),
    do: AgentRefused.exception(code: "invalid_change", cause: error)

  defp class_refusal(error), do: error

  defp refuse(code), do: {:error, AgentRefused.exception(code: code)}
end
