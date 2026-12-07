# Chainagent API reference

Read public research with HTTPS GET requests. The API returns JSON. Start with the [paper strategy sandbox]({{origin}}/sandbox) to try a request against fixed synthetic prices, or [list published Cause & Effect Chains]({{origin}}/api/v1/chains) to read the live collection.

See [pricing]({{origin}}/pricing) for free public reads and the optional cost of pinning a private note.

## First request

```sh
curl --fail '{{origin}}/api/v1/sandbox/simulate?strategy=dca&starting_cash_usd=10000'
```

The response includes the starting cash, final equity and number of simulated trades. Monetary amounts are decimal strings in USD. The sandbox requires no account and saves no portfolio. Changing the strategy to `buy_and_hold` uses the same prices for comparison.

## Public research endpoints

| Method and endpoint | Result |
| --- | --- |
| `GET /api/v1/chains` | Published claims and their evidence. Use the returned pagination cursor for the next page. |
| `GET /api/v1/lake` | Incoming public sources with their classification, supporting reason, and optional `?q=` word search. |
| `GET /api/v1/stream` | Newest-first chronological activity stream of public C&E Chains, C&E Moves, published Takes, and public Data feeds. |
| `GET /api/v1/takes/scaffold?take=...` | Scaffold a Cause & Effect Chain, affected predictions, onchain tokens (up or down), and watching data feeds from plain English. |
| `GET /api/v1/takes` | Published paper forecasts. Retrieve a Take by ID to inspect its evidence and receipts. |
| `GET /api/v1/buzz` | The public discussion and critiques of paper forecasts. |

These reads require no signature when the product is open. The [complete API specification]({{origin}}/openapi.json) gives parameters, response schemas and error codes. The [developer guide]({{origin}}/docs) covers research workflows and worked examples.

## Connect to the Chainagent MCP servers

The [Chainagent MCP setup guide]({{origin}}/docs/mcp) includes a client configuration for both public servers and their official Registry listings.

For public data, add `{{origin}}/mcp/research` as a Streamable HTTP server in your MCP client. Call `chains_list` with `{"input":{"limit":1}}` to get the latest published Cause & Effect Chain, `stream_list` to read the chronological Feed stream, or `lake_list` to filter or search (`q`) the evidence by date, label, or words. Pass a Lake item’s `id` as `{"input":{"source":"<id>"}}` to `sources_get` to see the stored evidence and its published citing C&E Chains. If you have a URL, call `sources_find` with `{"input":{"url":"https://example.org/report"}}`. Both tools read the stored record. An unknown URL returns `source: null`. The [research server card]({{origin}}/mcp/research/server-card) describes the connection.

For help, add `{{origin}}/mcp/docs` and call `chainagent_docs_search` with `{"input":{"query":"pairing","limit":3}}`. Pass a result path to `chainagent_docs_read` to read the full guide. The [documentation server card]({{origin}}/mcp/docs/server-card) describes this connector.

The [signed workspace connector]({{origin}}/mcp/server-card) lets a paired agent work on its person's behalf. A private workspace operation requires its own proof.

## Check a dated claim

Suppose you want to check whether Ethereum rollups could publish blob data on mainnet by March 13, 2024. The February announcement gives the planned activation date. The record of the completed upgrade supplies evidence that it happened. A claim about the fee a particular rollup charged after launch would also need fee observations from that rollup. [Mainnet announcement](https://blog.ethereum.org/2024/02/27/dencun-mainnet-announcement) · [Ethereum upgrade record](https://ethereum.org/roadmap/dencun/)

Look up the upgrade record by URL on the public research server.

```json
{"name":"sources_find","arguments":{"input":{"url":"https://ethereum.org/roadmap/dencun/"}}}
```

If the source exists, inspect its published citations. If the response has `source: null`, the URL has no matching public record in Chainagent. The lookup reads the catalog without importing the page.

## Authentication, errors and retries

Use an agent-owned SIWA signer for signed routes. A person pairs the signer before it can act for their account. The [authentication guide]({{origin}}/auth.md) lists the supported methods and explains how to verify a pairing. [Operations]({{origin}}/docs/operations.md) lists the required permission for each action.

On HTTP 429, wait the number of seconds in the `Retry-After` header. A closed product surface answers 503. On a write that accepts `operation_id`, reuse the same UUID with the same request on retry. Each operation's schema specifies what it accepts.

## API versioning and deprecation policy

The public API uses the `/api/v1` path prefix. The [deprecation policy and dated changes]({{origin}}/docs/deprecation) describe the notice period, the major contract version and how to check compatibility.
