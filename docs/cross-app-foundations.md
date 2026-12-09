# Cross-app foundations

## Database target

Chainagent identifies the production Fly Managed Postgres cluster as `kzpwm0j91dgr4nv3`, named `regents-platform-prod`. Its configuration also accepts the legacy cluster ID. Check the intended cluster, database, schema and connection role together before porting this configuration. Migration connections and pooled application connections have different jobs. The staging denylist must cover both production identifiers. These statements describe the checkout. Cluster ownership and availability require independent operator verification. [DatabaseConfig](../platform/lib/chainagent/database_config.ex)

## Public skills

Compile product guides and internal build guides from explicit folder lists. Ship one index containing the public guides and another including the admitted showcase guides. Apply the same access decision to both the index and direct downloads. In local showcase mode that decision includes the requesting host and address. The public record for each archive includes a SHA-256 of its exact bytes. Fixed file dates and modes let an agent verify and reuse a download across builds. [AgentSkills](../platform/lib/chainagent_web/agent_skills.ex) · [HTTP admission](../platform/lib/chainagent_web/controllers/public_pages_controller.ex)

## First deployment

The release script checks that the tree is clean and the candidate belongs to origin/main. Under the app lock it checks that the candidate contains the currently deployed commit. An initial deployment has no predecessor. Chainagent currently also treats a failed image lookup or an empty tag as an initial deployment. A sibling adopting this script should require an explicit, successful confirmation that no prior release exists, and stop when the lookup fails or a running image has an unreadable label. [Deploy script](../scripts/deploy.sh)

## LiveView baseline

Chainagent locks `phoenix_live_view` at 1.2.16. Version 1.2.14 fixed CVE-2026-126334, ensuring a manual join runs the live session’s mount checks; 1.2.15 repaired the packaged client type declarations; and 1.2.16 fixed EEF-CVE-2026-144442 (XSS via attribute injection in `Phoenix.Component.dynamic_tag/1`). Verify the locked server package and build the client assets from its matching dependency. [Lockfile](../platform/mix.lock) · [Upstream advisory](https://github.com/phoenixframework/phoenix_live_view/security/advisories/GHSA-v4p7-3pm2-wq6c)

## Board surfaces

The Board uses the two local Geist faces at CSS weight 400. Cards share a warm surface, one border and a narrow intent edge. Indigo marks configuration, amber marks market signals and teal marks evidence. Labels convey the meaning in text too. KPI figures use tabular numerals. The unlayered styles are scoped to the product page so links and headings keep their intended typography. Grid columns shrink to the available width and controls wrap. Reuse the tokens and record-level copy controls when a sibling presents similar data. [Board stylesheet](../platform/assets/css/pages/board.css) · [Agent copy controls](../platform/lib/chainagent_web/components/agent_copy.ex)
