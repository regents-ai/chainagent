defmodule Chainagent.Research do
  @moduledoc """
  Chains of cause and effect a person or their paired agents build from shared
  sources. Unrelated to `Chainagent.ChainHead` and its neighbours, which read a
  blockchain.

  - A **Source** (`Chainagent.Research.Source`) is one normalised http(s) link,
    shared by the whole site.
  - A **Chain** (`Chainagent.Research.Chain`) argues for one sentence, its claim.
    It starts private; its owner publishes it.
  - A **Node** (`Chainagent.Research.Node`) is evidence (citing sources through
    `Chainagent.Research.Citation`), a point the author makes, or a reference to
    another chain pinned at that chain's revision.
  - A **Link** (`Chainagent.Research.Link`) joins two nodes of one chain:
    `led_to`, `supports`, `contradicts` or `related`.
  - A **Revision** (`Chainagent.Research.Revision`) records each accepted change.

  The rules every change keeps:

  1. **One revision per change.** Every change to a chain or its content names the
     `expected_revision` it was made against. The chain's row is moved on by one
     inside the change's own transaction, only when it is still at that revision
     (`Chainagent.Research.Changes.TakeTurn`); otherwise the change fails with
     `Chainagent.Research.Conflict` and nothing is written. That row stays locked
     until the change commits, so the changes to one chain happen one at a time
     and each rule below is checked against the chain as it is. The same
     transaction writes the `Revision`, with a snapshot of the chain after the
     change. A new chain is revision 0, recorded the same way.
  2. **Only the owner writes,** in person or through an agent they paired. Anyone,
     signed in or not, reads a public chain and everything in it; only the owner
     and their paired agents read a private one. Every source is public. A
     reference to a chain grants nothing: the referenced chain is read under its
     own rules.
  3. **Links keep time.** A `led_to` link never points from a later date to an
     earlier one and `led_to` links never form a loop. References between chains
     never form a loop either.
  4. **Publishing** needs every point held up by a `supports` link from evidence or
     a chain, and every referenced chain to be public.
  """

  use Ash.Domain, extensions: [AshPhoenix]

  alias Chainagent.Research.{Chain, Citation, Link, Node, Revision, Source}

  # The forms the pages add with name the chain or node they add to, as their
  # code interfaces do.
  forms do
    form(:add_node, args: [:chain_id])
    form(:add_link, args: [:chain_id])
    form(:add_citation, args: [:node_id])
  end

  resources do
    resource Source do
      define :find_or_create_source, action: :find_or_create
      define :get_source, action: :read, get_by: [:id], not_found_error?: false
      define :list_sources, action: :listed, args: [:ids]
    end

    resource Chain do
      define :create_chain, action: :create
      define :edit_chain, action: :edit
      define :publish_chain, action: :publish
      define :unpublish_chain, action: :unpublish
      define :get_chain, action: :read, get_by: [:id], not_found_error?: false
      define :get_chain_for_display, action: :display, args: [:id], not_found_error?: false
      define :list_chains_by_owner, action: :by_owner, args: [:owner_id]
      define :list_public_chains, action: :public
      define :list_public_chains_citing, action: :citing_source, args: [:source_id]
      define_calculation :chain_spine, calculation: :spine, args: [:_record]
    end

    resource Node do
      define :add_node, action: :add, args: [:chain_id]
      define :edit_node, action: :edit
      define :remove_node, action: :remove
    end

    resource Citation do
      define :add_citation, action: :add, args: [:node_id]
      define :remove_citation, action: :remove
    end

    resource Link do
      define :add_link, action: :add, args: [:chain_id]
      define :remove_link, action: :remove
    end

    resource Revision do
      define :list_revisions, action: :for_chain, args: [:chain_id]
      define :get_revision, action: :read, get_by: [:chain_id, :number], not_found_error?: false
    end
  end
end
