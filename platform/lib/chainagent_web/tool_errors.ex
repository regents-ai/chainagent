defmodule ChainagentWeb.ToolErrors do
  @moduledoc """
  What a hosted MCP tool says when its action refuses: the JSON the same refusal
  answers over HTTP, `{"error": {"code", "message", "hint"}}`, as the tool error's
  text (`AshAi.ToToolError`). A room's refusals take the rooms API's words
  (`ChainagentWeb.RoomsController.refusal/1`), with the deleted message's `id`
  or the seconds in `retry_after` where the API sends them; a message left for the
  team takes the messages API's (`ChainagentWeb.MessagesController.refusal/1`),
  with `details` for input it cannot take and the seconds in `retry_after` past
  its allowance; a chain read's or change's takes the chains API's
  (`ChainagentWeb.ChainsController.refusal/1`), with `revision`, `ids` or
  `details` where the API sends them; a connected app's
  identity refusal takes the site's own code and words, the library's
  `too_many_requests` with `retry_after` when it was asked to wait, or, when no
  answer came, the words every Regent site gives it.

  Input a tool's action cannot take is refused before AshAi runs it
  (`check_input/3`, the server's `tool_argument_transformer`), with the code the
  same input gets over HTTP: a room read's `room_not_found`, `invalid_limit`,
  `invalid_author_kind` or `invalid_cursor`, a room post's `invalid_message`
  with the same `details`, a chain read's `chain_not_found`, `source_not_found`,
  `invalid_url`, `invalid_limit`, `invalid_cursor` or `invalid_input`, a Lake or
  Feed read's `invalid_slice`, `invalid_at`, `invalid_label` or `invalid_stream`,
  a keeps read's `invalid_state`, a bearings read's `invalid_bearing`, a
  lookup's `invalid_words`, a market
  read's `market_not_found` or `invalid_range`, a chain
  change's `invalid_change` with the same `details` (or the `*_not_found` of an id
  that is not one), a pairing's `invalid_request` in the library's words
  (`RegentMCPAgents.pairing_input_refusal/0`), and another identity tool's
  `identity_request_refused`.
  A room read's input that is not an object, or names an input the read has
  not, is `invalid_input`. Hosted MCP tools accept both AshAi's wrapped
  `{"input": {...}}` shape and flat WebMCP-style arguments `{...}`; an empty
  object `{}` calls a tool with no required inputs.
  """

  alias ChainagentWeb.{ChainsController, FormErrors, MessagesController, RoomsController}

  @chain_reads [
    :public_chains,
    :my_chains,
    :read_chain,
    :chain_revisions,
    :find_by_link,
    :read_source,
    :read_lake,
    :read_feed,
    :chain_attachments,
    :chain_attached_to,
    :my_attachments,
    :my_keeps,
    :chain_bearings,
    :agent_look_up,
    :read_markets,
    :read_market,
    :changes
  ]
  @chain_changes [
    :agent_create,
    :agent_edit,
    :agent_tie_market,
    :agent_untie_market,
    :agent_publish,
    :agent_unpublish,
    :agent_add_evidence,
    :agent_add_point,
    :agent_add_reference,
    :agent_add_series,
    :agent_add_found_series,
    :agent_edit_node,
    :agent_remove_node,
    :agent_add_source,
    :agent_remove_source,
    :agent_add_link,
    :agent_remove_link,
    :agent_attach,
    :agent_set_stance,
    :agent_detach,
    :agent_confirm_stance,
    :agent_hide_attachment,
    :agent_unhide_attachment,
    :agent_retry,
    :agent_bring,
    :agent_keep,
    :agent_keep_and_place,
    :agent_keep_found,
    :agent_place
  ]

  @doc """
  Casts a hosted tool's `input` as its action takes it. Accepts both AshAi's
  wrapped `{"input": {...}}` shape and flat WebMCP-style arguments `{...}`
  matching `/capabilities.json`, normalizing valid calls into `%{"input" => input}`
  for AshAi execution. Unknown keys, stray sibling keys beside `"input"`, and
  non-object inputs are refused as `{:error, text}` with the HTTP code.
  """
  @spec check_input(AshAi.Tool.t(), term(), map()) :: {:ok, term()} | {:error, String.t()}
  def check_input(%AshAi.Tool{resource: resource, action: %{name: action}}, arguments, _context) do
    with {:ok, input} <- unwrap_input(arguments),
         %{valid?: true} <- Ash.ActionInput.for_action(resource, action, input) do
      {:ok, %{"input" => input}}
    else
      %Ash.ActionInput{errors: errors} ->
        {:error, refused(action, Ash.Error.Invalid.exception(errors: errors))}

      :invalid ->
        {:error, refused(action, Ash.Error.Invalid.exception(errors: []))}
    end
  end

  defp unwrap_input(%{"input" => %{} = input} = arguments) when map_size(arguments) == 1,
    do: {:ok, input}

  defp unwrap_input(%{"input" => _invalid}), do: :invalid
  defp unwrap_input(%{} = arguments), do: {:ok, arguments}
  defp unwrap_input(_not_an_object), do: :invalid

  defp refused(:room_messages, error), do: room(RoomsController.page_refusal(error))

  defp refused(:agent_post, error),
    do: room("invalid_message", %{details: FormErrors.details(error)})

  defp refused(:agent_leave, error),
    do: message("invalid_message", %{details: FormErrors.details(error)})

  defp refused(action, error) when action in @chain_reads,
    do: chain(ChainsController.refused(:read, error))

  defp refused(action, error) when action in @chain_changes,
    do: chain(ChainsController.refused(:change, error))

  defp refused(action, error)
       when action in ~w(stream_daily_signals markets_live chains_route_signal lake_watchlist_mine lake_watchlist_add markets_alerts_mine markets_alerts_create)a do
    Chainagent.Research.SignalsAgent.input_refusal(action, error)
  end

  defp refused(action, error)
       when action in ~w(takes_list takes_scaffold takes_mine takes_get takes_create takes_update takes_publish takes_fork takes_add_evidence strategies_run portfolios_performance buzz_list buzz_post)a do
    Chainagent.Autotake.ToolRunner.input_refusal(action, error)
  end

  defp refused(action, error)
       when action in ~w(agents_get agents_profile agents_edit_profile rooms_list rooms_message polls_list polls_show notes_list notes_get siwa_help)a do
    Chainagent.Agents.DiscoveryRunner.input_refusal(action, error)
  end

  defp refused(action, error) when action in [:search, :read_guide] do
    details = FormErrors.details(error)

    body = %{
      code: "invalid_input",
      message: "The guide request holds input this tool does not take.",
      hint:
        "Pass query (1..160 characters) and optional limit (1..20) to chainagent_docs_search, or an exact published path to chainagent_docs_read."
    }

    body = if details == %{}, do: body, else: Map.put(body, :details, details)
    Jason.encode!(%{error: body})
  end

  defp refused(:pair_identity, _error),
    do: Jason.encode!(%{error: RegentMCPAgents.pairing_input_refusal()})

  defp refused(_identity, _error), do: Jason.encode!(RegentMCPAgents.Tools.refusal())

  @doc "The rooms API's refusal `code`, with `extra` fields, as a tool error's text."
  @spec room(String.t(), map()) :: String.t()
  def room(code, extra \\ %{}) do
    {_status, message, hint} = RoomsController.refusal(code)
    Jason.encode!(%{error: Map.merge(%{code: code, message: message, hint: hint}, extra)})
  end

  @doc "The chains API's refusal, `{code, extra}` fields, as a tool error's text."
  @spec chain({String.t(), map()}) :: String.t()
  def chain({code, extra}) do
    {_status, message, hint} = ChainsController.refusal(code)
    Jason.encode!(%{error: Map.merge(%{code: code, message: message, hint: hint}, extra)})
  end

  @doc "The messages API's refusal `code`, with `extra` fields, as a tool error's text."
  @spec message(String.t(), map()) :: String.t()
  def message(code, extra \\ %{}) do
    {_status, message, hint} = MessagesController.refusal(code)
    Jason.encode!(%{error: Map.merge(%{code: code, message: message, hint: hint}, extra)})
  end
end

defimpl AshAi.ToToolError, for: Chainagent.Research.AgentRefused do
  def to_tool_error(refused),
    do: ChainagentWeb.ToolErrors.chain(ChainagentWeb.ChainsController.answer(refused))
end

defimpl AshAi.ToToolError, for: Chainagent.Messages.Refused do
  def to_tool_error(%{code: "too_many_requests", retry_after: seconds}),
    do: ChainagentWeb.ToolErrors.message("too_many_requests", %{retry_after: seconds})

  def to_tool_error(%{code: code}), do: ChainagentWeb.ToolErrors.message(code)
end

defimpl AshAi.ToToolError, for: Chainagent.Rooms.Refused do
  def to_tool_error(%{code: "message_removed", id: id}),
    do: ChainagentWeb.ToolErrors.room("message_removed", %{id: id})

  def to_tool_error(%{code: "too_many_requests", retry_after: seconds}),
    do: ChainagentWeb.ToolErrors.room("too_many_requests", %{retry_after: seconds})

  def to_tool_error(%{code: code}), do: ChainagentWeb.ToolErrors.room(code)
end

defimpl AshAi.ToToolError, for: Chainagent.Rooms.Message.PostedBeforePairing do
  def to_tool_error(_error), do: ChainagentWeb.ToolErrors.room("posted_before_pairing")
end

defimpl AshAi.ToToolError, for: Chainagent.Rooms.Message.GuestPostsLimited do
  def to_tool_error(%{retry_after: seconds}),
    do: ChainagentWeb.ToolErrors.room("guest_posts_limited", %{retry_after: seconds})
end

defimpl AshAi.ToToolError, for: Chainagent.Agents.Connection.Refused do
  def to_tool_error(%{error: %{} = error, retry_after: retry_after}),
    do: Jason.encode!(%{error: with_retry(error, retry_after)})

  def to_tool_error(%{wait: seconds}) when is_integer(seconds) do
    %{error: error} = RegentMCPAgents.Tools.wait(seconds)
    Jason.encode!(%{error: Map.put(error, :retry_after, seconds)})
  end

  def to_tool_error(_no_answer), do: Jason.encode!(RegentMCPAgents.Tools.refusal())

  defp with_retry(error, retry_after) when is_binary(retry_after) do
    case Integer.parse(retry_after) do
      {seconds, ""} -> Map.put(error, "retry_after", seconds)
      _not_seconds -> error
    end
  end

  defp with_retry(error, _none), do: error
end

defimpl AshAi.ToToolError, for: Chainagent.Agents.ToolRefused do
  def to_tool_error(%{error: error}), do: Jason.encode!(%{error: error})
end
