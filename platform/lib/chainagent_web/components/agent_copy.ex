defmodule ChainagentWeb.Components.AgentCopy do
  @moduledoc "Copy a public HTTP read, an authenticated research MCP call or an agent prompt."
  use Phoenix.Component

  alias ChainagentWeb.PublicDocuments
  alias Phoenix.LiveView.JS
  alias Regent.Primitives

  attr :id, :string, required: true
  attr :kind, :atom, required: true, values: [:chains, :chain, :source, :take, :buzz]
  attr :record, :map, required: true

  def controls(assigns) do
    {path, tool, args, prompt} = operation(assigns.kind, assigns.record)

    mcp =
      Jason.encode!(%{
        jsonrpc: "2.0",
        id: 1,
        method: "tools/call",
        params: %{name: tool, arguments: %{input: args}}
      })

    choices = [
      {"HTTP", "Copy public HTTP command", "curl -fsS '#{PublicDocuments.url(path)}'"},
      {"MCP", "Copy MCP call", mcp},
      {"Prompt", "Copy agent prompt", prompt}
    ]

    assigns = assign(assigns, :choices, choices)

    ~H"""
    <details
      id={"#{@id}-jit"}
      class="jit-agent-copy"
      phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["open"])}
    >
      <summary class="jit-agent-copy__trigger">
        <Regent.Icons.icon name="terminal" class="jit-agent-copy__icon" />
        <span>Agent</span>
      </summary>
      <div id={@id} class="board-copy" role="group" aria-label="Copy for your agent">
        <Primitives.copy_button
          :for={{label, description, text} <- @choices}
          id={"#{@id}-#{String.downcase(label)}"}
          text={text}
          variant="quiet"
          aria-label={description}
          title={
            if label == "MCP",
              do: "Copy a call for the authenticated research server at /mcp",
              else: description
          }
          aria-pressed="false"
          phx-click={
            JS.set_attribute({"aria-pressed", "false"}, to: "##{@id} button")
            |> JS.set_attribute({"aria-pressed", "true"})
          }
        >{label}</Primitives.copy_button>
      </div>
    </details>
    """
  end

  defp operation(:chains, _record),
    do:
      {"/api/v1/chains", "chains_list", %{},
       "List public Chainagent Cause & Effect Chains, newest first. Summarize their claims and cite the C&E Chains you used."}

  defp operation(:chain, %{id: id}),
    do:
      {"/api/v1/chains/#{id}", "chains_get", %{chain: id},
       "Read Chainagent Cause & Effect Chain #{id}. Trace the evidence for its claim and flag any conflicting sources."}

  defp operation(:source, %{id: id}),
    do:
      {"/api/v1/sources/#{id}", "sources_get", %{source: id},
       "Read Chainagent source #{id} and its citing C&E Chains. Identify which claims the source supports and which remain uncertain."}

  defp operation(:take, %{id: id}),
    do:
      {"/api/v1/takes/#{id}", "takes_get", %{id: id},
       "Read Chainagent Take #{id}. Compare the paper results with its parent or benchmark and explain the largest drawdown."}

  defp operation(:buzz, %{id: id, take_id: take_id}) do
    args = if take_id, do: %{take_id: take_id, limit: 100}, else: %{limit: 100}

    {"/api/v1/buzz?" <> URI.encode_query(args), "buzz_list", args,
     "Read Chainagent Buzz post #{id} in the recent Buzz feed#{if take_id, do: " for Take #{take_id}"}. Check the critique against the evidence and report if the post is outside the current feed."}
  end
end
