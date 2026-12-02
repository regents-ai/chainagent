defmodule ChainagentWeb.Plugs.PublicResearchMcp do
  @moduledoc "The published-chains and public-lake reads, with the same anonymous actor as HTTP."
  @behaviour Plug

  @impl true
  def init(_opts) do
    AshAi.Mcp.Router.init(
      otp_app: :chainagent,
      tools: [:chains_list, :lake_list],
      mcp_resources: [:published_chains, :current_lake],
      mcp_name: "chainagent-research",
      instructions:
        "Use chains_list to browse published research chains and lake_list to read public evidence. For a private workspace or a write, follow the signing instructions at /auth.md.",
      tool_definition_transformer: &Chainagent.ToolDescriptions.describe_public_input/3,
      allowed_origins: &(&1 == ChainagentWeb.Endpoint.url())
    )
  end

  @impl true
  defdelegate call(conn, options), to: AshAi.Mcp.Router
end
