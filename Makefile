.DEFAULT_GOAL := help
.PHONY: help check check-style check-platform platform-precommit platform-test check-browser check-required-fixes check-cli check-siwa-latest check-contracts check-dependency-parity release live-check readiness
help:
	@echo "Run make check for every gate, side by side, each writing its output to platform/_build/check/<gate>.log; it prints every gate's log, the failed ones last, then one line per gate. Or run check-style, check-platform, check-browser, check-required-fixes, check-cli, check-siwa-latest or check-contracts for one component."
	@echo "Run make release to run every gate, then build the committed tree into an image and start it against a throwaway database."
	@echo "Run SIWA_AGENT_HOME=<the agent's key folder> SIWA_CLIENT=<its siwa_agent.py> make live-check to check chainagent.ai the way a paired agent does: the CLI, then WebMCP and every public page in headless Chromium."
	@echo "Run make readiness to start the local server and check what the agent-readiness scorer looks for."
# make check runs its gates side by side, each writing its output to
# $(CHECK_LOGS)/<gate>.log, then prints every gate's log, the failed ones last, and
# one line per gate, and fails when any gate failed. The gates of one quoted lane
# run in turn: check-style and mix precommit both compile _build/dev, and both run
# mix regent_ui.assets, which deletes assets/vendor/regent_ui and copies it again.
# mix test runs beside them: it compiles _build/test, and its script build
# (ScriptBuildTest) copies the scripts and the shared libraries' files into its own
# folder under _build/test and builds there, so it never reads assets/vendor; into
# the scripts the browser walk serves it puts one piece, whole, by a rename, under a
# name made of its content's hash. The other gates write nothing another reads.
CHECK_LANES := "check-style platform-precommit" platform-test check-required-fixes check-cli check-siwa-latest check-contracts
CHECK_GATES := $(subst ",,$(CHECK_LANES))
CHECK_LOGS := platform/_build/check
# Each gate's budget in seconds, about 40% over its usual time in make check on a
# 16-core Mac (Nov 2026), and 5 s for a gate that takes a second or two. A gate over
# its budget gets a SLOW line under its own at the end; it never fails the check.
CHECK_BUDGETS := check-style:6 platform-precommit:210 platform-test:170 \
  check-required-fixes:5 check-cli:5 check-siwa-latest:5 check-contracts:5
check:
	@mkdir -p $(CHECK_LOGS) && : > $(CHECK_LOGS)/results
	@echo "Running $(words $(CHECK_GATES)) gates side by side; each writes $(CHECK_LOGS)/<gate>.log."
	@for lane in $(CHECK_LANES); do \
	  for gate in $$lane; do \
	    start=$$(date +%s); \
	    $(MAKE) --no-print-directory $$gate > $(CHECK_LOGS)/$$gate.log 2>&1; \
	    code=$$?; echo "$$gate $$code $$(( $$(date +%s) - start ))" >> $(CHECK_LOGS)/results; \
	  done & \
	done; wait
	@failed=; \
	for gate in $(CHECK_GATES); do \
	  if grep -q "^$$gate 0 " $(CHECK_LOGS)/results; then \
	    echo; echo "== $$gate ($(CHECK_LOGS)/$$gate.log)"; cat $(CHECK_LOGS)/$$gate.log; \
	  else failed="$$failed $$gate"; fi; \
	done; \
	for gate in $$failed; do \
	  echo; echo "== $$gate FAILED ($(CHECK_LOGS)/$$gate.log)"; cat $(CHECK_LOGS)/$$gate.log; \
	done; \
	echo; \
	for gate in $(CHECK_GATES); do \
	  set -- $$(grep "^$$gate " $(CHECK_LOGS)/results); \
	  if [ "$$2" = 0 ]; then echo "$$gate: ok in $$3 s"; else echo "$$gate: FAILED after $$3 s"; fi; \
	  budget=$$(printf '%s\n' $(CHECK_BUDGETS) | sed -n "s/^$$gate://p"); \
	  if [ "$$3" -gt "$$budget" ]; then echo "SLOW: $$gate took $$3 s (budget $$budget s)"; fi; \
	done; \
	test -z "$$failed"
# The design system's style check (STYLE.md): every break of a style rule in the
# site's own CSS, scripts and templates, by file and line. An exception Sean approved
# carries its marker on the line. mix regent_ui.assets copies the script from the
# pinned design system. Needs ripgrep, awk and perl; without one it stops with exit 2
# and names it, never passing.
check-style:
	cd platform && mix regent_ui.assets && bash assets/vendor/regent_ui/style-check.sh
# mix precommit ends with the TypeScript typecheck, the script tests and the
# browser walk; mix test runs after it.
check-platform: platform-precommit platform-test
platform-precommit:
	cd platform && mix precommit
platform-test:
	cd platform && mix test
# The browser walk alone (platform/test/browser): every page at phone and desktop
# width, and the paths a person takes. It starts its own server on its own database,
# with Privy settings the server makes for itself, so it needs none of the site's.
check-browser:
	cd platform && npm run test:browser
# Every site runs the same check against ash-template's current main branch, so a
# newly published required fix reaches every site's next gate. Needs `gh auth login`.
TEMPLATE := repos/regents-ai/ash-template
check-required-fixes:
	cd platform && mkdir -p _build && rev=$$(gh api $(TEMPLATE)/commits/main --jq .sha) \
	&& gh api -H "Accept: application/vnd.github.raw" "$(TEMPLATE)/contents/platform/scripts/check_required_fixes.exs?ref=$$rev" > _build/check_required_fixes.exs \
	&& gh api -H "Accept: application/vnd.github.raw" "$(TEMPLATE)/contents/security/required-fixes.json?ref=$$rev" > _build/required-fixes.json \
	&& elixir _build/check_required_fixes.exs "ash-template $$rev" < _build/required-fixes.json
# Latest published regents-cli release tag commit (checked by check-siwa-latest).
REGENTS_CLI_REV := 65992d5cf8000d1155ab437772340f7d39632756
# regents-cli 2.x switched to live MCP discovery and retired check_commands; pin
# the last 1.x checker revision to keep validating cli/commands.json against OpenAPI.
REGENTS_CLI_CHECK_REV := 9d3bd2b93e8def68242b67847392b54ee63ca3ab
check-cli:
	uv run --no-project --with "regents-cli[check] @ git+https://github.com/regents-ai/regents-cli@$(REGENTS_CLI_CHECK_REV)" \
	  python -m regents_cli.check_commands cli/commands.json platform/priv/public/openapi.json platform/priv/public/api-contract.openapiv3.yaml
.PHONY: check-plugin
check-plugin:
	uvx --from check-jsonschema check-jsonschema --schemafile https://agent-plugins.org/schemas/1.0.0/plugin.schema.json plugins/chainagent/plugin.json
	uvx --from check-jsonschema check-jsonschema --schemafile https://agent-plugins.org/schemas/1.0.0/mcp.schema.json plugins/chainagent/mcp.json

# Every site is on the newest SIWA: the newest regents-cli release on PyPI (the pin
# above, the agent guide and the install lines) and the newest change to the SIWA
# library in elixir-utils. Needs `gh auth login`.
check-siwa-latest:
	scripts/check-siwa-latest.sh $(REGENTS_CLI_REV)
check-contracts:
	@echo "contracts/ is empty; add a Foundry project there and replace this target with its checks."
# Read-only comparison with explicitly selected local site checkouts.
# Example: make check-dependency-parity SITES="../regents ../patchbay"
check-dependency-parity:
	@test -n "$(SITES)" || { echo 'Set SITES to the site repository paths to compare.' >&2; exit 2; }
	python3 scripts/check-dependency-parity.py . $(SITES)
# The release checks and builds exactly the committed tree, so every change must
# be committed first. A failing gate stops it before anything is built.
release:
	@test -z "$$(git status --porcelain)" || { echo "Commit every change first: the release checks and builds the committed tree." >&2; exit 1; }
	$(MAKE) check
	scripts/release.sh
# The live site, checked the way an agent checks it (skills/regent-workflow, "Live
# checks"): the CLI as the paired agent whose key is in SIWA_AGENT_HOME, then WebMCP
# and every public page in headless Chromium (scripts/live-check.sh). It writes only
# the agent's own row on the site: when the agent was last seen.
live-check:
	scripts/live-check.sh
# Starts the local server on a free port, checks what the agent-readiness scorer
# looks for against it, and stops it. Needs the local development database.
readiness:
	scripts/readiness.sh
