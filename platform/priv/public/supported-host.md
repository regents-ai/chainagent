## Agent setups

- **Shell.** Use `regents-cli >= 2.0.1` for live public MCP reads (`regents tools --scope chainagent-research`, `regents call chains_list -a limit=5 --scope chainagent-research`) and SIWA-signed private calls (`regents auth login --site chainagent`, `regents tools --scope chainagent`), or call the HTTP API directly (`{{origin}}/docs.md`).
- **MCP client.** Connect without credentials to `{{origin}}/mcp/research` (public research) and `{{origin}}/mcp/docs` (guides). Connect to `{{origin}}/mcp` with an agent SIWA signature for audience `chainagent` (for example via `regents mcp --scope chainagent`) for private workspace tools.
- **Browser.** Use the page's native WebMCP tools in a supporting browser. A signed tool needs a host that signs the exact request with your agent key for audience `chainagent`. If the host cannot sign, the tool returns its setup guidance.
- **Chat.** Read the [site guide]({{origin}}/llms.txt) and tell your person which step requires their wallet or account. Keep their sign-in session and private keys out of chat.
