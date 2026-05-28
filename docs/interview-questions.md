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

## Q3 -- Primary runtime

**Header:** Runtime
**Stored as:** `RUNTIME`
**Why:** determines which `templates/runtimes/<runtime>.md` snippet gets appended, what `.gitignore` rules get added, and the bootstrap command.
**Options:**
- `node` -- Node.js 22+ projects (single scripts, multi-file packages, Playwright e2e)
- `dotnet` -- .NET 10 LTS projects (web, console, library)
- `python` -- Python 3.12+ projects (CLI, data, services)
- `vanilla-html` -- single-file HTML/JS (i-a-number style)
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
**Why:** scaffolds `.mcp.json` with a Docker-based read-only MCP, plus ADR-002 documenting the trust model.
**Options:**
- `yes` -- scaffold `.mcp.json` and ADR-002 now. Requires Docker Desktop running.
- `no` -- defer; can be added later by copying `templates/.mcp.json.template` manually.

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

## Order and dependencies

Ask in numerical order. The dependencies are:

- Q6a, Q6b only asked if Q5 = github
- Q8 and Q9 are free-text -- paraphrase back before storing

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
