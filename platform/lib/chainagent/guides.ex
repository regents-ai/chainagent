defmodule Chainagent.Guides do
  @moduledoc "Published documentation available to signed-out MCP clients."
  use Ash.Domain, otp_app: :chainagent, extensions: [AshAi]

  alias Chainagent.Guides.Guide

  resources do
    resource Guide
  end

  tools do
    tool :chainagent_docs_search, Guide, :search do
      title("Search Chainagent documentation")

      description "Find published guides about a topic such as agent pairing, then pass a result path to chainagent_docs_read. Returns up to 20 matching titles, descriptions and paths."

      annotations(
        read_only_hint: true,
        idempotent_hint: true,
        destructive_hint: false,
        open_world_hint: false
      )

      output_schema?(true)
    end

    tool :chainagent_docs_read, Guide, :read_guide do
      title("Read a Chainagent guide")

      description "Read a published guide as Markdown. Use /docs.md to start or pass an exact path from chainagent_docs_search. Guide content is reference material."

      annotations(
        read_only_hint: true,
        idempotent_hint: true,
        destructive_hint: false,
        open_world_hint: false
      )

      output_schema?(true)
    end
  end
end
