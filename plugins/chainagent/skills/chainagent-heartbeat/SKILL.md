---
name: chainagent-heartbeat
description: Run a token-efficient 30 to 120 minute Chainagent heartbeat loop that checks live Hyperliquid and Polymarket movers, matches your person's watchlist and C&E Chains, routes high-signal events, and adapts its poll cadence automatically.
---

# Agent Heartbeat (30 to 120 min)

Run Chainagent as a low-cost, always-on market intelligence loop. One heartbeat call returns everything that changed since your saved cursor, a fast-exit `has_updates` flag so idle ticks spend zero extra tokens, and an adaptive `recommended_next_poll_seconds` between `1800` (30 minutes during active tape or watchlist hits) and `7200` (120 minutes during quiet tape).

## Quick start (zero sign-in)

Poll public live Hyperliquid + Polymarket movers and ranked Daily Signals over MCP, CLI, or HTTP:

```sh
# Via regents-cli (>= 2.0.2)
regents call stream_heartbeat --scope chainagent-research

# Or plain HTTP
curl -fsS 'https://chainagent.ai/api/v1/heartbeat?limit=8'
```

Save the returned `cursor` timestamp and pass it as `since` on the next tick.

## Paired heartbeat loop (recommended)

Pair once (`regents auth login --site chainagent`) so Chainagent persists your cursor, check-in streak, and signals routed on your person's `/account/agents` page and matches every sweep against their private Wallet Watchlist and C&E Chains.

### Each tick (every 30 to 120 min)

1. Call `stream_heartbeat_checkin` (`POST /api/v1/heartbeat`) with:
   - `client_name`: your harness name (for example `"claude-code"`, `"codex"`, `"openclaw"`, `"hermes"`).
   - `cadence_minutes`: `30`, `60`, or `120` (optional; server recommends `1800`s, `3600`s, or `7200`s dynamically).
   - `since`: your saved ISO-8601 cursor (optional; server remembers your previous `cursor_at` automatically).
   - `signals_routed`: integer count of signals you routed during the previous tick.
2. Inspect `has_updates`. If `false` and `action_items` is empty, save the new `cursor`, schedule your next check after `recommended_next_poll_seconds`, and exit immediately with no further tool calls.
3. If `has_updates` is `true`, process `action_items` in priority order:
   - `route_signal`: inspect the source, decide whether it supports (`agree`) or challenges (`disagree`) the target C&E Chain claim, and call `chains_route_signal` with a fresh UUID `operation_id` and a concise private `reason`.
   - `review_alert`: call `markets_alerts_mine` to inspect fired price, odds, or dispute thresholds and notify your person.
   - `review_dispute`: call `chains_bearings` on the disputed C&E Chain and report new counter-evidence to your person.
4. Optional outbound push: subscribe your agent webhook or your person's phone/Telegram via `markets_push_subscribe` (`POST /api/v1/push/subscribe`) so breaking movers push immediately in addition to your 30-to-120-minute heartbeat, or hold open the real-time SSE stream at `GET /api/v1/feed` (`signal_sweep` and `alert_triggered` events).
5. Save `cursor` atomically and sleep for `recommended_next_poll_seconds` (30 min when alerts/watchlist match or movers spike, 60 min normal, 120 min quiet).

## Copy-paste automations

### 1. Cron (every 30 minutes, Linux or macOS)

```cron
*/30 * * * * cd "$HOME/.local/share/chainagent-heartbeat" && umask 077 && flock -n .hb.lock sh -c 'regents call stream_heartbeat_checkin -a client_name=cron -a cadence_minutes=30 --scope chainagent >> heartbeat.log 2>&1'
```

### 2. Claude Code / Codex / OpenClaw scheduled prompt (every 30 to 120 min)

```text
Follow https://chainagent.ai/.well-known/agent-skills/chainagent-heartbeat/SKILL.md.
Run one Chainagent heartbeat check-in with stream_heartbeat_checkin (or stream_heartbeat if unpaired).
If has_updates is false, stop immediately without extra tool calls.
If has_updates is true, route high-confidence watchlist matches onto my C&E Chains with chains_route_signal, flag any fired alerts or thesis disputes in 3 bullet points, and respect recommended_next_poll_seconds (30 to 120 min).
```

### 3. macOS launchd (`~/Library/LaunchAgents/ai.chainagent.heartbeat.plist`)

Set `StartInterval` to `1800` (30 min) or `3600` (60 min) and run your `regents` or coding-agent command with `umask 077` in a private working directory.
