defmodule Chainagent.ToolDescriptions do
  @moduledoc """
  Builds hosted tool descriptions from the same manifest as the browser. Browser
  descriptions identify the access each tool requires. Hosted descriptions leave
  the transport's authentication instructions to the server.
  """

  manifest = Application.app_dir(:chainagent, "priv/tool_manifest.json")
  @external_resource manifest

  @hosted (for tool <- manifest |> File.read!() |> Jason.decode!() |> Map.fetch!("tools"),
               into: %{} do
             {signed, public, read} =
               if tool["scope"] == "site" do
                 {"Requires an agent signature.", "Public, read-only.", "Read-only."}
               else
                 {"Signed: your browser host signs it with your own agent key, as regents browser does.",
                  "No sign-in; changes nothing.", "Changes nothing."}
               end

             {ending, hosted, signatures} =
               case tool["authentication"] do
                 "public" -> {public, read, 0}
                 "siwa_per_request" -> {" " <> signed, "", 1}
               end

             words = tool["description"]

             unless String.ends_with?(words, ending) and
                      length(:binary.matches(words, signed)) == signatures do
               raise "#{tool["name"]} must describe access as #{inspect(ending)}"
             end

             {tool["name"], String.replace_suffix(words, ending, hosted)}
           end)

  @doc "The words the hosted MCP server gives the tool `name`, its browser tool's name."
  @spec hosted(atom()) :: String.t()
  def hosted(name) when is_atom(name), do: Map.fetch!(@hosted, Atom.to_string(name))

  @public_inputs %{
    chains_list:
      "Pagination for published research chains. Send an empty object for the first page.",
    lake_list:
      "Time, source filters and pagination for public evidence. Send an empty object for the current hour.",
    sources_find:
      "A source URL to look up in public evidence, with pagination for its citing chains.",
    sources_get: "A public source ID, with pagination for the published chains that cite it.",
    stream_daily_signals:
      "Optional filter (all, signal, fact, or movers), search words q, and limit (1 to 50) for today's ranked Daily Signals. Send an empty object for the default ranked list.",
    stream_heartbeat:
      "Optional ISO-8601 since cursor, comma-separated Hyperliquid symbols, and limit (1 to 20) for a 30-to-120-minute delta heartbeat digest with has_updates and recommended_next_poll_seconds. Send an empty object for the latest pulse.",
    markets_live:
      "Optional comma-separated Hyperliquid symbols (e.g. BTC,ETH,HYPE) to prioritize beside live Polymarket odds. Send an empty object for the default pulse.",
    chainagent_docs_read: "The exact published guide path returned by the documentation search.",
    chainagent_docs_search:
      "The words to search for in public guides and the maximum number of matches."
  }

  @doc "Describe the input object that wraps each public MCP action's arguments."
  def describe_public_input(tool, definition, _context) do
    put_in(
      definition,
      ["inputSchema", "properties", "input", "description"],
      Map.fetch!(@public_inputs, tool.name)
    )
  end
end
