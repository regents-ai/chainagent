defmodule ChainagentWeb.Components.AgentCopy do
  @moduledoc "Copy a record's read operation for the CLI, hosted MCP or a paired agent."
  use Phoenix.Component

  alias Phoenix.LiveView.JS
  alias Regent.Primitives

  attr :id, :string, required: true
  attr :kind, :atom, required: true, values: [:chains, :chain, :source, :take, :buzz]
  attr :record, :map, required: true

  def controls(assigns) do
    {cli, tool, args, prompt} = operation(assigns.kind, assigns.record)

    mcp =
      Jason.encode!(%{
        jsonrpc: "2.0",
        id: 1,
        method: "tools/call",
        params: %{name: tool, arguments: %{input: args}}
      })

    choices = [
      {"CLI", "Copy CLI command", "regents chainagent " <> cli},
      {"MCP", "Copy MCP call", mcp},
      {"Prompt", "Copy agent prompt", prompt}
    ]

    assigns = assign(assigns, :choices, choices)

    ~H"""
    <div id={@id} class="board-copy" role="group" aria-label="Copy for your agent">
      <Primitives.copy_button
        :for={{label, description, text} <- @choices}
        id={"#{@id}-#{String.downcase(label)}"}
        text={text}
        variant="quiet"
        aria-label={description}
        aria-pressed="false"
        phx-click={
          JS.set_attribute({"aria-pressed", "false"}, to: "##{@id} button")
          |> JS.set_attribute({"aria-pressed", "true"})
        }
      >{label}</Primitives.copy_button>
    </div>
    """
  end

  defp operation(:chains, _record),
    do:
      {"chains list", "chains_list", %{},
       "List public Chainagent chains, newest first. Summarize their claims and cite the chains you used."}

  defp operation(:chain, %{id: id}),
    do:
      {"chains get #{id}", "chains_get", %{chain: id},
       "Read Chainagent chain #{id}. Trace the evidence for its claim and flag any conflicting sources."}

  defp operation(:source, %{id: id}),
    do:
      {"sources get #{id}", "sources_get", %{source: id},
       "Read Chainagent source #{id} and its citing chains. Identify which claims the source supports and which remain uncertain."}

  defp operation(:take, %{id: id}),
    do:
      {"takes get #{id}", "takes_get", %{id: id},
       "Read Chainagent Take #{id}. Compare the paper results with its parent or benchmark and explain the largest drawdown."}

  defp operation(:buzz, %{id: id, take_id: take_id}) do
    {filter, args} =
      if take_id, do: {" --take-id #{take_id}", %{take_id: take_id}}, else: {"", %{}}

    {"buzz list#{filter} --limit 100", "buzz_list", Map.put(args, :limit, 100),
     "Read Chainagent Buzz post #{id} in the recent Buzz feed#{if take_id, do: " for Take #{take_id}"}. Check the critique against the evidence and report if the post is outside the current feed."}
  end
end
