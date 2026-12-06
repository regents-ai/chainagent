defmodule Chainagent.Research.AgentChange do
  @moduledoc """
  A paired agent's change to a chain, the same on every surface:
  `%{outcome: "accepted" | "duplicate", chain_id, revision, id}`, where
  `revision` is the chain's revision after the change and `id` the chain, node,
  citation or link it made, changed or removed. An attachment made, changed or
  removed answers the attachment's `id` and the attached chain's, whose revision
  it leaves as it is.

  A keep (`Chainagent.Research.Keep`: keep, keep and place, place, and keep a
  find) answers
  `%{outcome, id, chain_id, bearing, revision, node_id}`: the keep's `id`, its
  chain (nil when loose), its bearing on that chain's claim as stored (a keep
  answered as it already was keeps the bearing it has; nil when loose), the
  chain's revision after the change (as it stands when nothing was placed, nil
  when loose) and the node it was placed as, if it was.
  Keeping and placing in one call is one change, spent once, and so is keeping
  and placing a page a lookup found (`Keep` `:keep_found`).

  A Series of a market a lookup found reads its market first, outside the
  change's transaction, for a chain that is its person's: the market the site
  lists, or listed now at Polymarket, with its prices
  (`Chainagent.Research.Node.FoundSeries.series/2`). The Series is then added
  and the key spent in the transaction. A market listed then stays listed when
  the add is refused, as it does for the person.

  Only the chain's owner, through the agent, changes the chain, attaches it to
  another chain, and confirms or detaches its attachment; and only the owner of
  the chain another is attached to hides that attachment or shows it again.

  The agent's `operation_id` is spent once (`Chainagent.Agents.Operation`, for
  the capability `chains_<change>`), in the same transaction as the change and
  after it, so the row names what the change wrote. The database holds one row
  for each agent, capability and key: of two calls with one key at once, the
  second waits on the first's row, fails, and answers as a reuse. The key's
  fingerprint is taken from every input but the key itself.

  A reuse with the same input answers `duplicate`, the first answer again, once
  the chain is read again as the agent and is still its person's; nothing is
  written. A reuse with any other input is refused as `idempotency_conflict`. An
  add answered by the citation, link or attachment already there
  (`Chainagent.Research.Changes.ReturnExisting`) also answers `duplicate`, with
  the chain's revision as it stands, and spends no key.

  Every refusal is one `Chainagent.Research.AgentRefused`: a chain the agent may
  not read is `chain_not_found`, someone else's is `not_chain_owner`, a stale
  `expected_revision` is `revision_conflict`, a chain's rule its own code, a
  chain to attach to the agent may not read `target_not_found`, an attachment
  that is not the chain's `attachment_not_found`, a writer past their allowance
  `too_many_requests` with `retry_after`, and input the change cannot take
  `invalid_change`. A market to tie a chain to, or for a Series to follow, that
  is not on the site's list is `market_not_found`; a found Series' market that
  cannot be listed or has no prices yet is `invalid_change`, and one listed past
  the person's allowance `too_many_requests`. An item to keep the agent
  may not read is `source_not_found`, a keep that is not its person's
  `keep_not_found`, one its person removed `keep_removed`, and a keep for no
  chain or already placed `keep_loose` or `keep_placed`. Publishing a chain already public is
  `already_public`, and unpublishing one already private `already_private`.
  """

  use Ash.Resource.Actions.Implementation

  alias Ash.Error.Changes.InvalidAttribute
  alias AshStateMachine.Errors.NoMatchingTransition
  alias Chainagent.Actors.{Agent, System}
  alias Chainagent.Agents
  alias Chainagent.Agents.Operation
  alias Chainagent.Research
  alias Chainagent.Research.{AgentRefused, Chain, Conflict, Keep, Market, Refused}
  alias Chainagent.Research.Node.FoundSeries

  @keeps [:keep, :keep_and_place, :place, :keep_found]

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
      with {:ok, args} <- ready(change, args, actor),
           do: transact(change, capability, fingerprint, args, actor)

    case result do
      {:ok, answer} -> {:ok, answer}
      {:error, error} -> answer_spent(error, change, capability, fingerprint, args, actor)
    end
  end

  defp transact(change, capability, fingerprint, args, actor) do
    Ash.transact([Chain, Operation], fn ->
      with {:ok, chain} <- chain_of(change, args, actor),
           {:ok, record} <- change(change, chain, args, actor),
           do: settle(record, chain, capability, fingerprint, args, actor)
    end)
  end

  # What a change reads from outside the site before its transaction, so no call
  # holds a database connection: a found Series' market, for a chain that is the
  # agent's person's.
  defp ready(:add_found_series, args, actor) do
    with {:ok, _chain} <- chain(:add_found_series, args.chain, actor),
         {:ok, series} <-
           FoundSeries.series(
             %{chain_id: args.chain, slug: args.slug, outcome: args.outcome},
             actor: actor
           ),
         do: {:ok, Map.put(args, :series, series)}
  end

  defp ready(_change, args, _actor), do: {:ok, args}

  # An add answered by the citation, link, attachment or keep already there
  # spends no key; any other change spends it on what it wrote, a new chain on
  # itself.
  defp settle(%Keep{} = keep, chain, capability, fingerprint, args, actor) do
    if keep.__metadata__[:research_existing],
      do: keep_answer("duplicate", keep, chain && chain.revision),
      else:
        spend(capability, fingerprint, args, actor, keep.id, fn ->
          keep_answer("accepted", keep, revision(args, chain))
        end)
  end

  defp settle(record, chain, capability, fingerprint, args, actor) do
    cond do
      record.__metadata__[:research_existing] ->
        answer("duplicate", chain.id, chain.revision, record.id)

      chain ->
        spend(capability, fingerprint, args, actor, record.id, fn ->
          answer("accepted", chain.id, revision(args, chain), record.id)
        end)

      true ->
        spend(capability, fingerprint, args, actor, record.id, fn ->
          answer("accepted", record.id, 0, record.id)
        end)
    end
  end

  defp spend(capability, fingerprint, args, actor, id, answer) do
    operation = %{
      principal: actor.agent_id,
      capability: capability,
      operation_key: args.operation_id,
      fingerprint: fingerprint,
      result_id: id
    }

    with {:ok, _operation} <- Agents.record_operation(operation, actor: %System{}),
         do: answer.()
  end

  # The key was spent by a call that committed while this one waited.
  defp answer_spent(error, change, capability, fingerprint, args, actor) do
    case spent(actor, capability, args.operation_id) do
      {:ok, %Operation{} = operation} -> reuse(operation, change, fingerprint, args, actor)
      {:ok, nil} -> {:error, refusal(error)}
      {:error, error} -> {:error, error}
    end
  end

  defp reuse(%Operation{fingerprint: fingerprint} = operation, change, fingerprint, args, actor)
       when change in @keeps do
    with {:ok, keep} <-
           found(Research.get_keep(operation.result_id, actor: actor), "keep_not_found"),
         {:ok, chain} <- chain(change, keep.chain_id, actor),
         do: {:ok, keep_answer("duplicate", keep, revision(args, chain))}
  end

  defp reuse(%Operation{fingerprint: fingerprint} = operation, change, fingerprint, args, actor) do
    chain_id = if change == :create, do: operation.result_id, else: args.chain

    with {:ok, chain} <- chain(change, chain_id, actor) do
      revision = if change == :create, do: 0, else: revision(args, chain)
      {:ok, answer("duplicate", chain.id, revision, operation.result_id)}
    end
  end

  defp reuse(_operation, _change, _fingerprint, _args, _actor), do: refuse("idempotency_conflict")

  # The chain the change is to, as the agent reads it, and its person's: a
  # placing's is its keep's.
  defp chain_of(:place, %{keep: id}, actor) do
    case found(Research.get_keep(id, actor: actor, load: [:placement]), "keep_not_found") do
      {:ok, %Keep{placement: :removed}} -> refuse("keep_removed")
      {:ok, %Keep{placement: :loose}} -> refuse("keep_loose")
      {:ok, %Keep{chain_id: chain_id}} -> chain(:place, chain_id, actor)
      error -> error
    end
  end

  defp chain_of(change, args, actor), do: chain(change, args[:chain], actor)

  # A new chain has none yet, and a loose keep none at all.
  defp chain(change, nil, _actor) when change in [:create, :keep], do: {:ok, nil}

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

  defp change(:tie_market, chain, args, actor) do
    case Research.get_listed_market(args.market) do
      {:ok, %Market{id: id}} ->
        Research.tie_chain(chain, Map.put(take(args, []), :market_id, id), actor: actor)

      {:ok, nil} ->
        refuse("market_not_found")

      {:error, error} ->
        {:error, error}
    end
  end

  defp change(:untie_market, chain, args, actor),
    do: Research.untie_chain(chain, take(args, []), actor: actor)

  defp change(:publish, chain, args, actor),
    do: Research.publish_chain(chain, take(args, []), actor: actor)

  defp change(:unpublish, chain, args, actor),
    do: Research.unpublish_chain(chain, take(args, []), actor: actor)

  defp change(:add_evidence, chain, args, actor),
    do:
      add_node(
        chain,
        :evidence,
        take(args, [:title, :comment, :event_on, :importance, :sources]),
        actor
      )

  defp change(:add_point, chain, args, actor),
    do: add_node(chain, :point, take(args, [:title, :comment, :event_on, :importance]), actor)

  defp change(:add_reference, chain, args, actor) do
    with {:ok, _referenced} <-
           found(
             Research.get_chain(args.referenced_chain_id, actor: actor),
             "referenced_chain_not_found"
           ),
         do:
           add_node(
             chain,
             :chain,
             take(args, [:referenced_chain_id, :comment, :event_on, :importance]),
             actor
           )
  end

  defp change(:add_series, chain, args, actor) do
    with {:ok, %Market{id: id}} <-
           found(Research.get_listed_market(args.market), "market_not_found") do
      params = take(args, [:title, :comment, :event_on, :rise, :importance])
      add_node(chain, :series, Map.put(params, :market_id, id), actor)
    end
  end

  # The market was read before the transaction (`ready/3`).
  defp change(:add_found_series, chain, args, actor),
    do: Research.add_node(chain.id, Map.merge(args.series, take(args, [:rise])), actor: actor)

  defp change(:edit_node, chain, args, actor) do
    with {:ok, node} <-
           in_chain(Research.get_node(args.node, actor: actor), chain, "node_not_found"),
         do:
           Research.edit_node(
             node,
             take(args, [:title, :comment, :event_on, :importance, :rise]),
             actor: actor
           )
  end

  defp change(:remove_node, chain, args, actor) do
    with {:ok, node} <-
           in_chain(Research.get_node(args.node, actor: actor), chain, "node_not_found"),
         do: Research.remove_node(node, take(args, []), actor: actor, return_destroyed?: true)
  end

  defp change(:add_source, chain, args, actor) do
    with {:ok, node} <-
           in_chain(Research.get_node(args.node, actor: actor), chain, "node_not_found") do
      params = take(args, [:url, :title, :publisher, :published_on, :first_hand, :quote])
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

  defp change(:attach, chain, args, actor) do
    with {:ok, target} <- found(Research.get_chain(args.target, actor: actor), "target_not_found"),
         do:
           Research.attach_chain(
             target.id,
             Map.put(Map.take(args, [:stance]), :attached_chain_id, chain.id),
             actor: actor
           )
  end

  defp change(:set_stance, chain, args, actor) do
    with {:ok, attachment} <- attachment(args, chain, actor),
         do: Research.set_attachment_stance(attachment, %{stance: args.stance}, actor: actor)
  end

  defp change(:detach, chain, args, actor) do
    with {:ok, attachment} <- attachment(args, chain, actor),
         do: Research.detach_chain(attachment, %{}, actor: actor, return_destroyed?: true)
  end

  defp change(:confirm_stance, chain, args, actor) do
    with {:ok, attachment} <- attachment(args, chain, actor),
         do: Research.confirm_attachment(attachment, %{}, actor: actor)
  end

  defp change(:hide_attachment, chain, args, actor) do
    with {:ok, attachment} <- attachment(args, chain, actor, :target_chain_id),
         do: Research.hide_attachment(attachment, %{}, actor: actor)
  end

  defp change(:unhide_attachment, chain, args, actor) do
    with {:ok, attachment} <- attachment(args, chain, actor, :target_chain_id),
         do: Research.unhide_attachment(attachment, %{}, actor: actor)
  end

  defp change(:keep, chain, args, actor), do: keep(chain, args, actor)

  # A keep already placed answers as it is; any other is placed now.
  defp change(:keep_and_place, chain, args, actor) do
    with {:ok, keep} <- keep(chain, args, actor) do
      if keep.placement == :on, do: {:ok, keep}, else: place(keep, args, actor)
    end
  end

  defp change(:place, _chain, args, actor) do
    with {:ok, keep} <- found(Research.get_keep(args.keep, actor: actor), "keep_not_found"),
         do: place(keep, args, actor)
  end

  # A page a lookup found, kept for the chain with the keep's own reason and
  # placed at the revision sent.
  defp change(:keep_found, chain, args, actor) do
    found = take(args, [:url, :page_title, :publisher, :title, :on, :bearing])
    Research.keep_found(Map.put(found, :chain_id, chain.id), actor: actor)
  end

  # The item kept is one the agent may read (`Chainagent.Research.Source` `in_lake`).
  defp keep(chain, args, actor) do
    with {:ok, source} <-
           found(Research.get_source(args.source, actor: actor), "source_not_found"),
         do:
           Research.keep_item(
             %{
               source_id: source.id,
               chain_id: chain && chain.id,
               bearing: args[:bearing],
               reason: args.reason
             },
             actor: actor,
             load: [:placement]
           )
  end

  # Only the revision it is placed against: the keep's reason stays the keep's.
  defp place(keep, args, actor),
    do: Research.place_keep(keep, Map.take(args, [:expected_revision]), actor: actor)

  defp add_node(chain, kind, params, actor),
    do: Research.add_node(chain.id, Map.put(params, :kind, kind), actor: actor)

  # The attachment the agent may read of `chain` to another, or, by `side`, of
  # another to `chain`.
  defp attachment(args, chain, actor, side \\ :attached_chain_id) do
    with {:ok, attachment} <-
           found(Research.get_attachment(args.attachment, actor: actor), "attachment_not_found") do
      if Map.fetch!(attachment, side) == chain.id,
        do: {:ok, attachment},
        else: refuse("attachment_not_found")
    end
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
  defp revision(_args, nil), do: nil

  defp answer(outcome, chain_id, revision, id),
    do: %{outcome: outcome, chain_id: chain_id, revision: revision, id: id}

  defp keep_answer(outcome, keep, revision),
    do: %{
      outcome: outcome,
      id: keep.id,
      chain_id: keep.chain_id,
      bearing: keep.bearing,
      revision: revision,
      node_id: keep.node_id
    }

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

      move = Enum.find(errors, &is_struct(&1, NoMatchingTransition)) ->
        AgentRefused.exception(code: Atom.to_string(Refused.moved(move).code))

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
