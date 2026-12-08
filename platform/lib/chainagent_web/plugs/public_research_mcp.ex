defmodule ChainagentWeb.Plugs.PublicResearchMcp do
  @moduledoc "Public research reads with the same anonymous actor as HTTP."
  @behaviour Plug

  @impl true
  def init(_opts) do
    AshAi.Mcp.Router.init(
      otp_app: :chainagent,
      tools: [
        :chains_list,
        :lake_list,
        :sources_find,
        :sources_get,
        :stream_daily_signals,
        :stream_heartbeat,
        :markets_live
      ],
      mcp_resources: [:published_chains, :current_lake],
      mcp_name: "chainagent-research",
      instructions:
        "Browse published chains with chains_list, public evidence with lake_list, ranked daily research events with stream_daily_signals, 30-to-120-minute delta digests with stream_heartbeat, and live Hyperliquid/Polymarket price markers with markets_live. Use sources_get for a source ID or sources_find for a URL to read the stored source and its published citing chains. For private work or writes, follow /auth.md.",
      tool_definition_transformer: &Chainagent.ToolDescriptions.describe_public_input/3,
      tool_argument_transformer: &ChainagentWeb.ToolErrors.check_input/3,
      allowed_origins: &(&1 == ChainagentWeb.Endpoint.url())
    )
  end

  @impl true
  defdelegate call(conn, options), to: AshAi.Mcp.Router
end
