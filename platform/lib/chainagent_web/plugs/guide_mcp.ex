defmodule ChainagentWeb.Plugs.GuideMcp do
  @moduledoc "Stateless MCP access to the site's public documentation domain."
  @behaviour Plug

  @impl true
  def init(_opts), do: []

  @impl true
  def call(conn, _opts) do
    options =
      AshAi.Mcp.Router.init(
        otp_app: :chainagent,
        tools: Enum.map(AshAi.Info.tools(Chainagent.Guides), & &1.name),
        mcp_resources: [],
        mcp_name: "chainagent-docs",
        instructions:
          "Search the published Chainagent guides with chainagent_docs_search, then use a result path with chainagent_docs_read. Start at /docs.md for an overview. Both tools work without signing in.",
        tool_definition_transformer: &Chainagent.ToolDescriptions.describe_public_input/3,
        tool_argument_transformer: &ChainagentWeb.ToolErrors.check_input/3,
        allowed_origins: &(&1 == ChainagentWeb.Endpoint.url())
      )

    AshAi.Mcp.Router.call(conn, options)
  end
end
