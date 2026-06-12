# Interview questions -- canonical list

This is the single source of truth for what `/init-project` asks. The slash command itself summarizes; this file holds the full text, the rationale for each question, and the option set. **Keep this file authoritative** -- if you change a question, change it here first.

## Q1 -- Project name

**Header:** Project name
**Stored as:** `PROJECT_NAME`
**Why:** drives folder name, repo name, env-var prefix (`<PROJECT_UPPER>_GITHUB_PAT`), and MCP server name (`github_<PROJECT_NAME_SNAKE>`).
**Format:** kebab-case, lowercase, hyphens only. Validate with `^[a-z][a-z0-9-]{1,}[a-z0-9]$`. If invalid, re-ask.
**Options:** open text via "Other" -- no useful default to offer.

## Q2 -- One-paragraph description

**Header:** Description
**Stored as:** `PROJECT_DESCRIPTION`
**Why:** lands in `README.md` and `CLAUDE.md` top-of-file context. Sets the tone for every Ralph iteration that reads CLAUDE.md.
**Format:** 1-3 sentences, English. Confirmation step: paraphrase back before storing.
**Options:** open text via "Other".

## Q2b -- Project kind (app or game)

**Header:** Project kind
**Stored as:** `PROJECT_KIND`
**Why:** if `game`, the renderer stages `art/style.md` + `art/assets.json` from `templates/art/`, and the game-track docs (`docs/engine-selection.md`, `docs/asset-pipeline.md`, `docs/worked-example.md`) plus `scripts/gen-image.*` and `scripts/validate-assets.mjs` stay in the project. If `app`, those game-only files are removed and the GAME-SECTION is stripped from `CLAUDE.md`.
**Options:**
- `app` (default) -- service, CLI, library, site; no asset pipeline
- `game` -- keeps the engine-selection + asset-pipeline track (read `docs/engine-selection.md` before picking the runtime in Q3)

## Q3 -- Primary runtime

**Header:** Runtime
**Stored as:** `RUNTIME`
**Why:** determines which `templates/runtimes/<runtime>.md` snippet gets appended, what `.gitignore` rules get added, and the bootstrap command.
**Options:**
- `node` -- Node.js 22+ projects (single scripts, multi-file packages, Playwright e2e)
- `dotnet` -- .NET 10 LTS projects (web, console, library)
- `python` -- Python 3.12+ projects (CLI, data, services)
- `vanilla-html` -- single-file HTML/JS (the bunnys-*-quest pattern; strong fit for small 2D games)
- `godot` -- Godot 4 projects (headless-verifiable via `godot --headless`; see `docs/engine-selection.md`)
- `other` -- leave runtime undeclared; the user fills `## Runtime` in `CLAUDE.md` manually

## Q4 -- Test strategy

**Header:** Tests
**Stored as:** `TEST_STRATEGY`
**Why:** drives whether CI is scaffolded (only when GitHub + framework-with-CI), and what `verification.md` Acceptance row #1 looks like.
**Options:**
- `framework-with-CI` -- proper test framework + GitHub Actions workflow (auto-scaffolded if GitHub)
- `framework-no-CI` -- proper test framework, no CI yet (MVP mode)
- `no-tests-vibe` -- vibe mode; acceptance is "the thing works when I open it"

## Q5 -- GitHub or local-only?

**Header:** Hosting
**Stored as:** `GIT_HOST`
**Why:** if `github`, triggers PAT setup, opens the door to MCP, scaffolds CI.
**Options:**
- `github` -- repo on GitHub, PAT-backed automation possible
- `local` -- `.git` stays local, no remote, no PAT

## Q6a -- Repo visibility *(only if Q5 = github)*

**Header:** Visibility
**Stored as:** `REPO_VISIBILITY`
**Options:**
- `private` (default -- safer)
- `public`

## Q6b -- Wire GitHub MCP server? *(only if Q5 = github)*

**Header:** GitHub MCP
**Stored as:** `USE_GITHUB_MCP`
**Why:** scaffolds `.mcp.json` with a Docker-based read-only MCP, plus a decision log whose ADR-003 documents the trust model.
**Options:**
- `yes` -- scaffold `.mcp.json` and the decision log now (ADR-003 documents the read-only MCP trust model). Requires Docker Desktop running.
- `no` -- defer; can be added later by copying `.mcp.json.template` from the source template repo.

## Q7 -- Use Ralph loop autonomously?

**Header:** Ralph loop
**Stored as:** `USE_RALPH`
**Why:** if `no`, removes `scripts/ralph.{sh,ps1}` and the Ralph section in `CLAUDE.md`. Use case: short interactive sessions where autonomous loop is overkill.
**Options:**
- `yes` (recommended) -- keep Ralph drivers and `tasks.md`/`verification.md` flow
- `no` -- interactive-only project; remove Ralph scaffolding

## Q8 -- Forbidden patterns (project-specific)

**Header:** Forbidden patterns
**Stored as:** `FORBIDDEN_PATTERNS`
**Why:** lands in `CLAUDE.md` section Forbidden patterns alongside the cross-project rules. Project-specific rules win.
**Format:** multi-line text. Examples: "no DB", "single HTML file", "no third-party CDN", "no `Console.WriteLine` in production code".
**Options:**
- `Provide list` -- open text via "Other"
- `None beyond defaults`

## Q9 -- Project goal

**Header:** Goal
**Stored as:** `PROJECT_GOAL`
**Why:** populates `plan.md` section Goal and `CLAUDE.md` section Purpose. The single sentence that frames everything Ralph does.
**Format:** one sentence describing what "done" means. Confirmation step: paraphrase back.
**Options:** open text via "Other".


## Q10 -- RETIRED (ship/deploy workflow)

`/ship` and `/deploy` are core to this template's review-gated flow and are kept in
**every** rendered project: they are host-agnostic (adversarial review on the codebase;
local commit / folder artifact on PASS). The old Q10 (`SHIP_DEPLOY_MODE`) gated them on
GitHub+CI, which inverted their purpose. **Do not ask it.** The renderer still accepts the
key for backward compatibility and records it in `initialized.json`, but it no longer
removes any commands.

## Order and dependencies

Ask in numerical order (Q2b directly after Q2). The dependencies are:

- Q6a, Q6b only asked if Q5 = github
- Q10 is retired (see above) -- never asked
- Q8 and Q9 are free-text -- paraphrase back before storing
- If Q2b = game, mention `docs/engine-selection.md` before asking Q3 (runtime choice should
  be informed by headless-verifiability)

## Free-text handling with AskUserQuestion

`AskUserQuestion` requires 2-4 explicit options and auto-provides an "Other" escape. For free-text questions (Q1 name, Q2 description, Q8 forbidden patterns, Q9 goal), present 2-3 spectrum options so the user has a meaningful nudge, then capture the typed input from "Other".

Example for Q9 (goal):
- "Ship a small, specific thing (e.g. 'a working /metrics endpoint')"
- "Explore a broader space (e.g. 'understand how X works')"
- "Other -> type your own"

Always paraphrase the typed input back before storing. Mistypes catch in the confirmation step.

## Future questions (not in v1)

- **Default branch name** -- `main` is hardcoded; some workflows want `trunk`.
- **License** -- auto-`LICENSE` file if public repo.
- **CI provider** -- currently GitHub Actions is auto-scaffolded if `framework-with-CI`. Future: Azure DevOps, Bitbucket Pipelines.
- **Multi-runtime** -- projects that are e.g. Node frontend + .NET backend. Currently pick one and add the second manually.
