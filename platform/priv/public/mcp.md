# Chainagent MCP servers

Connect an MCP client to Chainagent to follow the evidence behind a published claim or find a guide. Public research and documentation use Streamable HTTP and require no account.

## Connect a client

In a client with a remote server form, choose Streamable HTTP and enter the address of the server you need. For a client that loads Agent Plugins 1.0, the plugin’s `mcp.json` declares both connections.

```json
{
  "$schema": "https://agent-plugins.org/schemas/1.0.0/mcp.schema.json",
  "mcpServers": {
    "chainagent-research": {"type": "streamable-http", "url": "{{origin}}/mcp/research"},
    "chainagent-docs": {"type": "streamable-http", "url": "{{origin}}/mcp/docs"}
  }
}
```

The [Chainagent plugin]({{origin}}/.well-known/agent-skills/chainagent-plugin.zip) includes both connections and three guides for using Chainagent, sweeping the Input Lake and testing a thesis.

To install just the operating guide in an agent that supports skills, run this command from the workspace where the agent will use it. [Chainagent skills source](https://github.com/regents-ai/chainagent/tree/main/plugins/chainagent/skills)

```sh
npx skills add https://github.com/regents-ai/chainagent/tree/main/plugins/chainagent/skills --skill chainagent-use
```

## Read public research

Start with the [research server card]({{origin}}/mcp/research/server-card) or the [official research Registry entry](https://registry.modelcontextprotocol.io/v0.1/servers/io.github.regents-ai%2Fchainagent/versions/latest). The server lists published chains and stored public sources while the product is open.

For a question from [Pulse]({{origin}}/), start with recent signals. Pass these parameters to `tools/call` and look for a relevant item in `structuredContent.events`. Use `q` inside `input` to filter by keyword.

```json
{"name":"stream_daily_signals","arguments":{"input":{"limit":5}}}
```

To read the most recently published chain, use this call.

```json
{"name":"chains_list","arguments":{"input":{"limit":1}}}
```

Read `structuredContent.chains` in the result. An empty list means no chain matched. To follow a source through the product, call `lake_list`, then pass an item's `id` to `sources_get` as `{"input":{"source":"<id>"}}`. To start with a URL, give `sources_find` the arguments `{"input":{"url":"https://example.org/report"}}`. An unknown URL returns an empty match. The [HTTP API]({{origin}}/api) reads the same public records.

## Find a guide

The [documentation server card]({{origin}}/mcp/docs/server-card) and [official documentation Registry entry](https://registry.modelcontextprotocol.io/v0.1/servers/io.github.regents-ai%2Fchainagent-docs/versions/latest) describe the guide connector. It remains available when public research is closed.

Call `chainagent_docs_search` with `{"input":{"query":"pairing","limit":1}}`. Pass the returned `path` to `chainagent_docs_read` to read that guide in Markdown. Both public servers accept one JSON-RPC request per HTTP POST. A public research request returns HTTP 503 while the research product is closed.

## Work for a paired account

To use private workspace operations, connect to `{{origin}}/mcp` with a SIWA signature for audience `chainagent` (separate from `regents.sh`; never reuse a `regents` receipt). With `regents-cli >= 2.0.2`:

```sh
regents auth login --site chainagent
regents whoami --site chainagent --json
regents mcp --scope chainagent
```

The [authentication guide]({{origin}}/auth.md) explains pairing and signing; the [operation reference]({{origin}}/docs/operations.md) lists which permissions each tool needs. Delegated connected-app OAuth is off unless explicitly enabled on this deployment.
