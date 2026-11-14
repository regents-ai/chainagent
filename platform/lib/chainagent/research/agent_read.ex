defmodule Chainagent.Research.AgentRead do
  @moduledoc """
  The chain reads every agent surface answers, the same on each:

  - `:public_chains`: `%{chains: [tile], pagination}`, the public chains, most
    recently published first, read as a signed-out reader reads them;
  - `:my_chains`: the same for the chains of the person the agent is paired with,
    private ones included, most recently changed first;
  - `:read_chain`: `%{chain: chain}`, one chain the agent may read, with its
    nodes, their sources, its links and its spine;
  - `:chain_revisions`: `%{revisions: [revision], pagination}`, newest first;
  - `:find_by_link`: `%{url, source, chains: [tile], pagination}`, the source
    already here under the link, in its one spelling, and the public chains
    citing it; `source` is nil and `chains` empty when nobody has cited it;
  - `:inbox_chains`: `%{chains: [tile], pagination}`, the chains of the agent's
    person with a suggestion open, most recently changed first;
  - `:chain_suggestions`: `%{suggestions: [suggestion], pagination}`, a chain's
    open suggestions, oldest first: all of them for its owner's agents, its
    person's own for any other agent;
  - `:my_suggestions`: the same for the suggestions the agent's person sent,
    newest first, in any state;
  - `:chain_attachments`: `%{counts, attachments: [attachment], pagination}`,
    the chains attached to a public chain, newest first, optionally of one
    `stance`, with how many there are of each stance (`counts`, `supports`,
    `disputes` and `none`), read as a signed-out reader reads them;
  - `:chain_attached_to`: `%{attachments: [attachment], pagination}`, the
    chains a public chain is attached to, newest first, read the same way;
  - `:my_attachments`: the same for the attachments of the agent's person.

  `pagination` is `%{has_more, next_cursor}`. A chain the agent may not read is
  `chain_not_found`, whoever owns it. A node referring to a chain the reader may
  not read keeps the referenced chain's id and shows `referenced_chain: nil`.
  A tile's `open_suggestion_count` counts the open suggestions the reader may see,
  and its `supporting_count` and `disputing_count` the chains attached to it
  supporting or disputing its claim. An attachment is seen only while both its
  chains are public (`Chainagent.Research.Attachment`).
  """

  use Ash.Resource.Actions.Implementation

  alias Chainagent.Actors.Agent
  alias Chainagent.Research
  alias Chainagent.Research.{AgentRefused, Chain, SourceUrl}

  @tile [
    :first_on,
    :last_on,
    :source_count,
    :owner_person,
    :open_suggestion_count,
    :supporting_count,
    :disputing_count
  ]
  @suggestion [:source, :suggester, :already_here, :target_removed]
  @attachment [attached_chain: @tile, target_chain: @tile]
  @counts [:supporting_count, :disputing_count, :other_count]

  # The reads of a person's own: an agent reads them only for its person.
  @own [:my_chains, :inbox_chains, :chain_suggestions, :my_suggestions, :my_attachments]

  @impl true
  def run(input, opts, context), do: read(Keyword.fetch!(opts, :read), input.arguments, context)

  # The public reads read as a signed-out reader, so every surface answers the
  # same page for the same input.
  defp read(:public_chains, args, _context) do
    with {:ok, page} <- page(args, &Research.list_public_chains(page: &1, load: @tile)),
         do: {:ok, chains_page(page)}
  end

  defp read(:my_chains, args, %{actor: %Agent{pairing: :active} = actor}) do
    with {:ok, page} <-
           page(
             args,
             &Research.list_chains_by_owner(actor.human_account_id,
               page: &1,
               load: @tile,
               actor: actor
             )
           ),
         do: {:ok, chains_page(page)}
  end

  defp read(:inbox_chains, args, %{actor: %Agent{pairing: :active} = actor}) do
    with {:ok, page} <-
           page(args, &Research.list_inbox_chains(page: &1, load: @tile, actor: actor)),
         do: {:ok, chains_page(page)}
  end

  defp read(:chain_suggestions, %{chain: id} = args, %{actor: %Agent{pairing: :active} = actor}) do
    with {:ok, %Chain{} = chain} <- Research.get_chain(id, actor: actor),
         {:ok, page} <-
           page(
             args,
             &Research.list_open_suggestions(chain.id, page: &1, load: @suggestion, actor: actor)
           ) do
      {:ok, suggestions_page(page)}
    else
      {:ok, nil} -> refuse("chain_not_found")
      {:error, error} -> {:error, error}
    end
  end

  defp read(:my_suggestions, args, %{actor: %Agent{pairing: :active} = actor}) do
    with {:ok, page} <-
           page(args, &Research.list_my_suggestions(page: &1, load: @suggestion, actor: actor)),
         do: {:ok, suggestions_page(page)}
  end

  defp read(:my_attachments, args, %{actor: %Agent{pairing: :active} = actor}) do
    with {:ok, page} <-
           page(
             args,
             &Research.list_my_attachments(page: &1, load: @attachment, actor: actor)
           ),
         do: {:ok, attachments_page(page)}
  end

  defp read(own, _args, %{actor: %Agent{pairing: :none}}) when own in @own,
    do: refuse("agent_not_paired")

  defp read(own, _args, %{actor: %Agent{}}) when own in @own, do: refuse("person_not_here")

  defp read(:read_chain, %{chain: id}, %{actor: actor}) do
    case Research.get_chain_for_display(id, load: @tile, actor: actor) do
      {:ok, %Chain{} = chain} -> {:ok, %{chain: chain(chain)}}
      {:ok, nil} -> refuse("chain_not_found")
      {:error, error} -> {:error, error}
    end
  end

  defp read(:chain_revisions, %{chain: id} = args, %{actor: actor}) do
    with {:ok, %Chain{} = chain} <- Research.get_chain(id, actor: actor),
         {:ok, page} <- page(args, &Research.list_revisions(chain.id, page: &1, actor: actor)) do
      {:ok,
       %{
         revisions: Enum.map(page.results, &revision/1),
         pagination: pagination(page)
       }}
    else
      {:ok, nil} -> refuse("chain_not_found")
      {:error, error} -> {:error, error}
    end
  end

  defp read(:chain_attachments, %{chain: id} = args, _context) do
    with {:ok, %Chain{} = chain} <- Research.get_chain(id, load: @counts),
         {:ok, page} <-
           page(
             args,
             &Research.list_chain_attachments(chain.id, Map.take(args, [:stance]),
               page: &1,
               load: @attachment
             )
           ) do
      {:ok, Map.put(attachments_page(page), :counts, counts(chain))}
    else
      {:ok, nil} -> refuse("chain_not_found")
      {:error, error} -> {:error, error}
    end
  end

  defp read(:chain_attached_to, %{chain: id} = args, _context) do
    with {:ok, %Chain{} = chain} <- Research.get_chain(id),
         {:ok, page} <-
           page(args, &Research.list_attached_to(chain.id, page: &1, load: @attachment)) do
      {:ok, attachments_page(page)}
    else
      {:ok, nil} -> refuse("chain_not_found")
      {:error, error} -> {:error, error}
    end
  end

  defp read(:find_by_link, %{url: url} = args, _context) do
    with {:ok, url} <- link(url),
         {:ok, source} <- Research.get_source_by_url(url),
         do: citing(url, source, args)
  end

  # The public chains citing the source kept under `url`; none when nobody cited it.
  defp citing(url, nil, _args),
    do:
      {:ok,
       %{url: url, source: nil, chains: [], pagination: %{has_more: false, next_cursor: nil}}}

  defp citing(url, source, args) do
    with {:ok, page} <-
           page(args, &Research.list_public_chains_citing(source.id, page: &1, load: @tile)),
         do: {:ok, Map.merge(%{url: url, source: source(source)}, chains_page(page))}
  end

  defp link(url) do
    case SourceUrl.normalize(url) do
      {:ok, url} -> {:ok, url}
      :error -> refuse("invalid_url")
    end
  end

  # A limit or cursor left out is left out of the page, which then has the read's
  # own size and starts at the newest. A cursor the read cannot take is
  # `invalid_cursor`.
  defp page(args, read) do
    page = Enum.reject([after: args[:after], limit: args[:limit]], &is_nil(elem(&1, 1)))

    case read.(page) do
      {:ok, page} -> {:ok, page}
      {:error, %Ash.Error.Invalid{}} -> refuse("invalid_cursor")
      {:error, error} -> {:error, error}
    end
  end

  defp chains_page(page),
    do: %{chains: Enum.map(page.results, &tile/1), pagination: pagination(page)}

  defp suggestions_page(page),
    do: %{suggestions: Enum.map(page.results, &suggestion/1), pagination: pagination(page)}

  defp attachments_page(page),
    do: %{attachments: Enum.map(page.results, &attachment/1), pagination: pagination(page)}

  defp counts(chain),
    do: %{
      supports: chain.supporting_count,
      disputes: chain.disputing_count,
      none: chain.other_count
    }

  defp pagination(page), do: %{has_more: page.more?, next_cursor: next_cursor(page)}

  defp next_cursor(%{more?: true, results: results}), do: List.last(results).__metadata__.keyset
  defp next_cursor(_page), do: nil

  defp tile(chain) do
    %{
      id: chain.id,
      title: chain.title,
      claim: chain.claim,
      mode: chain.mode,
      visibility: chain.visibility,
      revision: chain.revision,
      published_at: chain.published_at,
      updated_at: chain.updated_at,
      first_on: chain.first_on,
      last_on: chain.last_on,
      source_count: chain.source_count,
      open_suggestion_count: chain.open_suggestion_count,
      supporting_count: chain.supporting_count,
      disputing_count: chain.disputing_count,
      owner: person(chain.owner_person)
    }
  end

  defp attachment(attachment) do
    %{
      id: attachment.id,
      stance: attachment.stance,
      chain: tile(attachment.attached_chain),
      target: tile(attachment.target_chain),
      via_agent_id: attachment.via_agent_id,
      inserted_at: attachment.inserted_at,
      updated_at: attachment.updated_at
    }
  end

  defp person(person), do: Map.take(person, [:name, :wallet, :ens_name, :picture])

  defp suggestion(suggestion) do
    %{
      id: suggestion.id,
      chain_id: suggestion.chain_id,
      kind: suggestion.kind,
      state: suggestion.state,
      title: suggestion.title,
      comment: suggestion.comment,
      event_on: suggestion.event_on,
      first_hand: suggestion.first_hand,
      source: suggestion.source && source(suggestion.source),
      node_id: suggestion.node_id,
      from_node_id: suggestion.from_node_id,
      to_node_id: suggestion.to_node_id,
      relation: suggestion.relation,
      reason: suggestion.reason,
      answer: suggestion.answer,
      chain_revision: suggestion.chain_revision,
      already_here: suggestion.already_here,
      target_removed: suggestion.target_removed,
      suggester: person(suggestion.suggester),
      via_agent_id: suggestion.via_agent_id,
      inserted_at: suggestion.inserted_at,
      updated_at: suggestion.updated_at
    }
  end

  defp chain(chain) do
    chain
    |> tile()
    |> Map.merge(%{
      description: chain.description,
      inserted_at: chain.inserted_at,
      nodes: Enum.map(chain.nodes, &node_row/1),
      links: Enum.map(chain.links, &link_row/1),
      spine: chain.spine
    })
  end

  defp node_row(node) do
    %{
      id: node.id,
      kind: node.kind,
      title: node.title,
      comment: node.comment,
      event_on: node.event_on,
      inserted_at: node.inserted_at,
      via_agent_id: node.via_agent_id,
      referenced_chain_id: node.referenced_chain_id,
      referenced_revision: node.referenced_revision,
      referenced_chain: node.referenced_chain && referenced(node.referenced_chain),
      contributor: contributor(node),
      citations: Enum.map(node.citations, &citation/1)
    }
  end

  # The person a node, citation or link was taken from, nil when the owner wrote it.
  defp contributor(%{contributor: nil}), do: nil
  defp contributor(%{contributor: person}), do: person(person)

  defp referenced(chain) do
    %{
      id: chain.id,
      title: chain.title,
      claim: chain.claim,
      visibility: chain.visibility,
      revision: chain.revision
    }
  end

  defp citation(citation) do
    %{
      id: citation.id,
      first_hand: citation.first_hand,
      via_agent_id: citation.via_agent_id,
      inserted_at: citation.inserted_at,
      contributor: contributor(citation),
      source: source(citation.source)
    }
  end

  defp source(source) do
    %{
      id: source.id,
      url: source.url,
      title: source.title,
      publisher: source.publisher,
      published_on: source.published_on
    }
  end

  defp link_row(link) do
    %{
      id: link.id,
      from_node_id: link.from_node_id,
      to_node_id: link.to_node_id,
      relation: link.relation,
      inserted_at: link.inserted_at,
      contributor: contributor(link)
    }
  end

  defp revision(revision) do
    %{
      number: revision.number,
      reason: revision.reason,
      inserted_at: revision.inserted_at,
      via_agent_id: revision.via_agent_id,
      snapshot: revision.snapshot
    }
  end

  defp refuse(code), do: {:error, AgentRefused.exception(code: code)}
end
