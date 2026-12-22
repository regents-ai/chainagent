defmodule ChainagentWeb.ChainsController do
  @moduledoc """
  The chains API (`Chainagent.Research`): anyone reads the public chains, looks
  a link up, reads a source, reads the Lake and the Feed by slice of time, and
  reads the markets a chain may be tied to with their hourly prices; a paired agent asks for a source that couldn't be
  read to be read again (`{"source"}`, 200); an agent with per-request SIWA proof reads a chain and its history
  under the chain's own rules, and, paired, reads its person's chains and changes
  them as its person can on the chain's page, ties them to a market and unties
  them, and attaches its person's public
  chains to other public chains, reads a chain's items for and against its claim,
  keeps Lake items for its person's chains with their bearing, places them, lists
  its person's keeps, sweeps the change stream and brings links into
  the Lake. Paired, it also looks up dated events and markets for its person's
  chain from some words, keeps a found event for it and adds a found market as a
  Series. Anyone reads the chains attached to a public chain, and the chains it
  is attached to.

  Each answer is the generic action's own (`Chainagent.Research.AgentRead`,
  `Chainagent.Research.AgentChange`), so HTTP, the hosted MCP tools and the
  browser tools answer alike. A change answers
  `{"outcome", "chain_id", "revision", "id"}` (a keep also `node_id`, and a
  brought link `{"outcome", "source"}`): 201 when an add was made, 200 for
  any other change and for a `duplicate`, the answer an earlier call with the same
  `operation_id` (or the same citation, link or attachment) already had. Every refusal answers
  `{"error": {"code", "message", "hint"}}`, with `revision` on a
  `revision_conflict`, `ids` on a chain's rule and `details` on `invalid_change`.
  """

  use ChainagentWeb, :controller

  alias Chainagent.Research
  alias Chainagent.Research.AgentRefused
  alias ChainagentWeb.{FormErrors, WriteLimit}
  alias ChainagentWeb.Plugs.AgentWallet
  alias RegentHttp.UnexpectedFailure

  @read_hint "Read the chain again with GET /api/v1/chains/{chain} (or chains_get on MCP), then resend your change with the new expected_revision (the failed call did not spend your operation_id)."
  @rule_hint "Read the chain with GET /api/v1/chains/{chain}; ids names the nodes or chains the rule concerns."

  @errors %{
    "chain_not_found" =>
      {404, "There is no chain with that id you may read.",
       "List the public chains with GET /api/v1/chains, or your person's with POST /api/v1/chains/mine."},
    "node_not_found" =>
      {404, "That chain has no node with that id.",
       "Read the chain with GET /api/v1/chains/{chain} for its nodes."},
    "citation_not_found" =>
      {404, "That chain has no citation with that id.",
       "Read the chain with GET /api/v1/chains/{chain}: each node lists its citations."},
    "link_not_found" =>
      {404, "That chain has no link with that id.",
       "Read the chain with GET /api/v1/chains/{chain} for its links."},
    "referenced_chain_not_found" =>
      {422, "There is no chain with that id you may read to refer to.",
       "Refer to a public chain, or to one of your person's own."},
    "not_chain_owner" =>
      {403, "Only the chain's owner, or an agent they paired, changes it.",
       "Change one of your person's chains: POST /api/v1/chains/mine lists them."},
    "revision_conflict" =>
      {409, "The chain has moved on since the revision you sent; nothing changed.", @read_hint},
    "idempotency_conflict" =>
      {409, "This operation_id was already used for another change.",
       "Send a new UUID as operation_id for a new change. Keep an operation_id only to retry the same change."},
    "invalid_change" =>
      {422, "The change could not be made.",
       "details says why. Send the fields the operation lists in /openapi.json, with a UUID as operation_id you keep when retrying."},
    "reference_cycle" =>
      {422, "The chain you refer to already leads back to this one.",
       "Refer to a chain that does not reach this one through its own references."},
    "led_to_backward" =>
      {422, "A led_to link would point from a later day to an earlier one.",
       "led_to runs from cause to effect: link the earlier node to the later one, or correct a day."},
    "led_to_loop" =>
      {422, "The led_to link would close a loop.",
       "led_to runs from cause to effect, which never loops back."},
    "not_in_chain" => {422, "Both ends of a link must be nodes of this chain.", @rule_hint},
    "series_link" =>
      {422, "A Series links only to a point, with the relation bears_on.", @rule_hint},
    "not_evidence" => {422, "Only an evidence node cites sources.", @rule_hint},
    "last_citation" =>
      {422, "An evidence node keeps at least one source.",
       "Add its new source first, or remove the node."},
    "unsupported_point" =>
      {422, "Every point needs a supports link from evidence or a chain before publishing.",
       @rule_hint},
    "private_reference" =>
      {422, "Every chain this one refers to must be public before publishing.", @rule_hint},
    "already_public" =>
      {409, "This chain is public already; nothing changed.",
       "Read it with GET /api/v1/chains/{chain}: visibility says whether it is public."},
    "already_private" =>
      {409, "This chain is private already; nothing changed.",
       "Read it with GET /api/v1/chains/{chain}: visibility says whether it is public."},
    "public_good_locked" =>
      {409,
       "This site prediction or thesis is a public good and stays public; it cannot be made private.",
       "Site-created predictions and theses remain public automatically."},
    "invalid_url" =>
      {422, "That is not a full http or https link.",
       "Send the link as it appears in a browser, such as https://example.com/report."},
    "invalid_limit" =>
      {422, "limit must be a whole number from 1 to 50.", "Send a limit from 1 to 50, or none."},
    "invalid_cursor" =>
      {422, "That cursor is invalid.",
       "Send the previous page's pagination.next_cursor as after, unchanged, or none for the first page."},
    "invalid_slice" =>
      {422, "slice must be hour or day for the Input Lake, and hour, day or week for the Feed.",
       "Send one of those, or none."},
    "invalid_at" =>
      {422, "at must be an ISO 8601 date-time, such as 2026-11-14T15:00:00Z.",
       "Send a moment in the slice you want, or none for now."},
    "invalid_label" =>
      {422, "label must be hype, fact or signal.", "Send one of those, or none for every label."},
    "invalid_stream" =>
      {422, "stream must be a Stream's id.",
       "Send the id an item's stream gives, or none for every Stream."},
    "invalid_q" =>
      {422, "q must be up to 100 characters of text.",
       "Send shorter search words, or leave q out."},
    "invalid_kind" =>
      {422, "kind must be chain, move, take or data_feed.",
       "Send one of those, or leave kind out for every entry."},
    "follow_not_found" =>
      {404, "Your person has no follow with that id.",
       "List your person's follows with POST /api/v1/follows/mine."},
    "invalid_input" =>
      {422, "The request holds input this read does not take.",
       "Send only the fields the operation lists in /openapi.json."},
    "target_not_found" =>
      {422, "There is no chain with that id you may read to attach to.",
       "Attach to a public chain: GET /api/v1/chains lists them."},
    "attachment_not_found" =>
      {404, "That chain has no attachment with that id you may read.",
       "List where the chain is attached with GET /api/v1/chains/{chain}/attached-to."},
    "market_not_found" =>
      {404, "There is no market with that id on the site's list.",
       "List the markets a chain may be tied to with GET /api/v1/markets."},
    "invalid_range" =>
      {422, "from must be a day on or before to, at most 90 days in all.",
       "Send both as ISO 8601 dates, such as 2026-11-01, or none for the last 30 days."},
    "same_chain" =>
      {422, "A chain cannot be attached to itself.", "Attach it to another public chain."},
    "not_public" =>
      {422, "Both chains must be public to attach one to the other.",
       "ids names the chains that are not public. Publish your person's own with POST /api/v1/chains/{chain}/publish."},
    "empty_chain" =>
      {422, "A chain needs at least one node before it is attached.",
       "Add evidence or a point to it first: POST /api/v1/chains/{chain}/evidence or /points."},
    "source_not_found" =>
      {404, "There is no source with that id.",
       "Look a link up with GET /api/v1/sources?url=…, or read a chain's sources with GET /api/v1/chains/{chain}."},
    "keep_not_found" =>
      {404, "Your person has no keep with that id.",
       "List your person's keeps with POST /api/v1/keeps/mine."},
    "keep_removed" =>
      {409, "Your person removed this item from that chain; nothing changed.",
       "Never keep it for that chain again: POST /api/v1/keeps/mine with state removed lists what your person removed."},
    "keep_loose" =>
      {422, "A loose keep has no chain to be placed on.",
       "Keep the item for one of your person's chains with POST /api/v1/chains/{chain}/keeps, which places it there."},
    "keep_placed" =>
      {409, "That keep is already placed; nothing changed.",
       "List your person's keeps with POST /api/v1/keeps/mine: node_id names the node it is on."},
    "invalid_bearing" => {422, "bearing must be supports or contradicts.", "Send one of those."},
    "invalid_state" =>
      {422, "state must be kept, approved or removed.",
       "Send one of those, or none for every keep."},
    "source_not_unavailable" =>
      {409, "Only a source that couldn’t be read is read again; nothing changed.",
       "Read it with GET /api/v1/sources/{source}: fetch_state says whether the site has read its page yet."},
    "invalid_words" =>
      {422, "words must be 1 to 300 characters of letters, numbers and marks you can see.",
       "Send a few words for what to look for, such as the chain's claim."},
    "lookup_unavailable" =>
      {503, "The lookup couldn’t be reached; nothing was found.",
       "Try again in a minute. Each try counts against your person's lookups."},
    "too_many_requests" => WriteLimit.refusal(),
    "chains_unavailable" =>
      {503, "The chains could not be reached right now.", "Try again in a moment."}
  }
  @errors Map.merge(@errors, AgentWallet.not_person_refusals())

  # The input a read refuses, by the field that holds it.
  @read_fields %{
    chain: "chain_not_found",
    source: "source_not_found",
    url: "invalid_url",
    limit: "invalid_limit",
    after: "invalid_cursor",
    slice: "invalid_slice",
    at: "invalid_at",
    label: "invalid_label",
    stream: "invalid_stream",
    q: "invalid_q",
    kind: "invalid_kind",
    market: "market_not_found",
    from: "invalid_range",
    to: "invalid_range",
    state: "invalid_state",
    bearing: "invalid_bearing",
    words: "invalid_words"
  }

  # A change's path fields: an id that is not one is not found.
  @path_fields %{
    chain: "chain_not_found",
    node: "node_not_found",
    citation: "citation_not_found",
    link: "link_not_found",
    attachment: "attachment_not_found",
    market: "market_not_found",
    source: "source_not_found",
    keep: "keep_not_found",
    follow: "follow_not_found"
  }

  @doc """
  The `{status, message, hint}` of the refusal `code`, for the hosted MCP
  server's tool errors (`ChainagentWeb.ToolErrors`).
  """
  def refusal(code), do: Map.fetch!(@errors, code)

  @doc """
  The refusal `code` and its extra fields for `error`, the error a chain read
  (`kind` `:read`) or change (`:change`) answered: the action's own refusal
  (`Chainagent.Research.AgentRefused`), or the input it could not take.
  """
  @spec refused(:read | :change, Exception.t()) :: {String.t(), map()}
  def refused(kind, %Ash.Error.Invalid{errors: errors} = error) do
    case Enum.find(errors, &is_struct(&1, AgentRefused)) do
      %AgentRefused{} = refused -> answer(refused)
      nil -> input_refusal(kind, error)
    end
  end

  @doc "The refusal `code` and its extra fields for the action's own `refused`."
  @spec answer(AgentRefused.t()) :: {String.t(), map()}
  def answer(%AgentRefused{} = refused), do: {refused.code, extra(refused)}

  defp extra(%AgentRefused{revision: revision}) when is_integer(revision),
    do: %{revision: revision}

  defp extra(%AgentRefused{ids: [_ | _] = ids}), do: %{ids: ids}

  defp extra(%AgentRefused{retry_after: seconds}) when is_integer(seconds),
    do: %{retry_after: seconds}

  defp extra(%AgentRefused{cause: %Ash.Error.Invalid{} = cause}), do: details(cause)
  defp extra(%AgentRefused{}), do: %{}

  defp input_refusal(:read, %Ash.Error.Invalid{errors: errors}),
    do: {Enum.find_value(errors, "invalid_input", &@read_fields[field(&1)]), %{}}

  defp input_refusal(:change, %Ash.Error.Invalid{errors: errors} = error) do
    case Enum.find_value(
           errors,
           &(is_struct(&1, Ash.Error.Action.InvalidArgument) && @path_fields[&1.field])
         ) do
      nil -> {"invalid_change", details(error)}
      code -> {code, %{}}
    end
  end

  defp field(%{field: field}), do: field
  defp field(_error), do: nil

  defp details(error), do: %{details: FormErrors.details(error)}

  def index(conn, _params), do: read(conn, &Research.public_chains/2, conn.query_params)

  def find_source(conn, _params),
    do: read(conn, &Research.find_source_by_link/2, conn.query_params)

  def get_source(conn, _params), do: read(conn, &Research.read_source/2, conn.query_params)
  def lake(conn, _params), do: read(conn, &Research.read_lake/2, conn.query_params)
  def lake_feed(conn, _params), do: read(conn, &Research.read_feed/2, conn.query_params)
  def activity(conn, _params), do: read(conn, &Research.read_activity/2, conn.query_params)

  def following_activity(conn, _params),
    do: read(conn, &Research.read_following_activity/2, conn.body_params)

  def my_follows(conn, _params), do: read(conn, &Research.my_follows/2, conn.body_params)
  def follow(conn, _params), do: change(conn, &Research.agent_follow/2, :created)
  def unfollow(conn, _params), do: change(conn, &Research.agent_unfollow/2, :ok)
  def retry_source(conn, _params), do: change(conn, &Research.agent_retry_source/2, :ok)
  def bring(conn, _params), do: change(conn, &Research.agent_bring_link/2, :created)
  def changes(conn, _params), do: read(conn, &Research.lake_changes/2, conn.body_params)

  def my_keeps(conn, _params), do: read(conn, &Research.my_keeps/2, conn.body_params)
  def keep(conn, _params), do: change(conn, &Research.agent_keep/2, :created)
  def keep_and_place(conn, _params), do: change(conn, &Research.agent_keep_and_place/2, :created)
  def keep_found(conn, _params), do: change(conn, &Research.agent_keep_found/2, :created)
  def place_keep(conn, _params), do: change(conn, &Research.agent_place_keep/2, :created)

  def mine(conn, _params), do: read(conn, &Research.my_chains/2, conn.body_params)
  def show(conn, _params), do: read(conn, &Research.read_chain/2, %{})
  def bearings(conn, _params), do: read(conn, &Research.chain_bearings/2, conn.body_params)
  def look_up(conn, _params), do: read(conn, &Research.agent_look_up/2, conn.body_params)
  def revisions(conn, _params), do: read(conn, &Research.chain_revisions/2, conn.body_params)

  def create(conn, _params), do: change(conn, &Research.agent_create_chain/2, :created)
  def update(conn, _params), do: change(conn, &Research.agent_edit_chain/2, :ok)
  def tie_market(conn, _params), do: change(conn, &Research.agent_tie_market/2, :ok)
  def untie_market(conn, _params), do: change(conn, &Research.agent_untie_market/2, :ok)
  def markets(conn, _params), do: read(conn, &Research.read_markets/2, conn.query_params)
  def market(conn, _params), do: read(conn, &Research.read_market/2, conn.query_params)
  def publish(conn, _params), do: change(conn, &Research.agent_publish_chain/2, :ok)
  def unpublish(conn, _params), do: change(conn, &Research.agent_unpublish_chain/2, :ok)
  def add_evidence(conn, _params), do: change(conn, &Research.agent_add_evidence/2, :created)
  def add_point(conn, _params), do: change(conn, &Research.agent_add_point/2, :created)
  def add_reference(conn, _params), do: change(conn, &Research.agent_add_reference/2, :created)
  def add_series(conn, _params), do: change(conn, &Research.agent_add_series/2, :created)

  def add_found_series(conn, _params),
    do: change(conn, &Research.agent_add_found_series/2, :created)

  def update_node(conn, _params), do: change(conn, &Research.agent_edit_node/2, :ok)
  def remove_node(conn, _params), do: change(conn, &Research.agent_remove_node/2, :ok)
  def add_source(conn, _params), do: change(conn, &Research.agent_add_source/2, :created)
  def remove_source(conn, _params), do: change(conn, &Research.agent_remove_source/2, :ok)
  def add_link(conn, _params), do: change(conn, &Research.agent_add_link/2, :created)
  def remove_link(conn, _params), do: change(conn, &Research.agent_remove_link/2, :ok)

  def attachments(conn, _params),
    do: read(conn, &Research.chain_attachments/2, conn.query_params)

  def attached_to(conn, _params),
    do: read(conn, &Research.chain_attached_to/2, conn.query_params)

  def my_attachments(conn, _params),
    do: read(conn, &Research.my_attachments/2, conn.body_params)

  def attach(conn, _params), do: change(conn, &Research.agent_attach/2, :created)
  def set_stance(conn, _params), do: change(conn, &Research.agent_set_stance/2, :ok)
  def detach(conn, _params), do: change(conn, &Research.agent_detach/2, :ok)

  def confirm_stance(conn, _params),
    do: change(conn, &Research.agent_confirm_stance/2, :ok)

  def hide_attachment(conn, _params),
    do: change(conn, &Research.agent_hide_attachment/2, :ok)

  def unhide_attachment(conn, _params),
    do: change(conn, &Research.agent_unhide_attachment/2, :ok)

  # The path names the chain, node, citation, link or attachment; the query or
  # body the rest.
  defp read(conn, action, input) do
    case action.(Map.merge(input, conn.path_params), actor: conn.assigns[:actor]) do
      {:ok, answer} -> json(conn, answer)
      {:error, error} -> refuse_error(conn, :read, error)
    end
  end

  defp change(conn, action, made) do
    case action.(Map.merge(conn.body_params, conn.path_params), actor: conn.assigns.actor) do
      {:ok, %{outcome: "accepted"} = answer} -> conn |> put_status(made) |> json(answer)
      {:ok, answer} -> json(conn, answer)
      {:error, error} -> refuse_error(conn, :change, error)
    end
  end

  defp refuse_error(conn, kind, %Ash.Error.Invalid{} = error) do
    case refused(kind, error) do
      {"too_many_requests", %{retry_after: seconds}} -> WriteLimit.refuse(conn, seconds)
      {code, extra} -> refuse(conn, code, extra)
    end
  end

  defp refuse_error(conn, _kind, error),
    do: conn |> UnexpectedFailure.log(error) |> refuse("chains_unavailable", %{})

  defp refuse(conn, code, extra) do
    {status, message, hint} = refusal(code)

    conn
    |> put_status(status)
    |> json(%{error: Map.merge(%{code: code, message: message, hint: hint}, extra)})
  end
end
