defmodule Chainagent.Research.Refused do
  @moduledoc """
  A change refused by one of a chain's rules, named by the refusal `code` every
  surface answers with, and the `ids` of the nodes or chains it concerns:

  - `reference_cycle`: the referenced chain already reaches this one through its
    own references, at any depth, or is this chain;
  - `led_to_backward`: a `led_to` link would point from a later date to an earlier
    one, by being added or by a node's date changing;
  - `led_to_loop`: a `led_to` link would close a loop of `led_to` links;
  - `not_in_chain`: a link's ends are not both nodes of its chain;
  - `series_link`: a Series links only to a point, with a `bears_on` link, and
    only a Series starts a `bears_on` link;
  - `not_evidence`: only an evidence node cites sources;
  - `last_citation`: an evidence node keeps at least one source;
  - `unsupported_point`: publishing needs every point held up by a `supports` link
    from an evidence or chain node;
  - `private_reference`: publishing needs every referenced chain to be public;
  - `same_chain`: a chain is attached to itself;
  - `not_public`: an attachment needs both chains public;
  - `empty_chain`: an attached chain needs at least one node;
  - `not_chain_owner`: a keep's chain is one of its owner's own;
  - `keep_removed`: the person removed that keep, so it is not kept again or
    placed;
  - `keep_loose`: a keep for no chain is not placed;
  - `keep_placed`: a placed keep is not placed again;
  - `already_public`: only a private chain is published;
  - `already_private`: only a public chain is unpublished;
  - `public_good_locked`: site-created public-good chains stay public and cannot be unpublished.

  A move a record's lifecycle has no transition for
  (`AshStateMachine.Errors.NoMatchingTransition`) is answered with the code for
  the state it was refused, by `moved/1`.
  """
  use Splode.Error, fields: [:code, :ids], class: :invalid

  alias AshStateMachine.Errors.NoMatchingTransition

  def message(%{code: code}), do: "Refused: #{code}"

  @doc """
  The refusal for a lifecycle move with no transition, by the state it asked
  for. A move refused inside the database names it as a string.
  """
  def moved(%NoMatchingTransition{target: target}), do: exception(code: code(to_string(target)))

  defp code("public"), do: :already_public
  defp code("private"), do: :already_private
  defp code("removed"), do: :keep_removed
end
