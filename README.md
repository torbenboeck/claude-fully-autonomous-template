# claude-automation-template

A vibe-coding starting point for autonomous Claude Code projects. Optimized for **Ralph loops**, **fast ambiguity-killing**, and **portable across runtimes** (Node, .NET, Python, vanilla HTML, other).

Not a framework. Not a DDD scaffold. A harness -- the bare set of files that make autonomous execution actually work.

## Quick start

```bash
# 1. Copy the template into a new project folder
pwsh scripts/new-from-template.ps1 -Target D:\path\to\my-new-project

# 2. Open the new folder in Claude Code
cd D:\path\to\my-new-project
claude

# 3. In Claude, run:
/init-project
```

The interview takes 3-5 minutes. When it finishes you have:

- `CLAUDE.md` -- project-specific context, runtime noted, forbidden patterns listed
- `plan.md` -- what you're building and why
- `tasks.md` -- the unit of work for Ralph loops (`[ ]`/`[x]` checkboxes)
- `verification.md` -- acceptance criteria (table schema); ends with `DONE` when satisfied
- `.gitignore` -- runtime-appropriate (built from `templates/runtimes/<runtime>.md`)
- `scripts/ralph.sh` + `scripts/ralph.ps1` -- Ralph drivers (omitted if Ralph not chosen)
- `.claude/settings.json` -- project-scoped deny/ask (advisory; bypassed by `--dangerously-skip-permissions`)
- (optional) `.mcp.json` -- GitHub MCP server (read-only, Dockerized); ADR-001 + ADR-002 written to `docs/architecture/decision-log.md`
- (optional) `.github/workflows/ci.yml` -- minimal CI (only when GitHub + framework-with-CI)
- (optional) GitHub repo created via `gh`, fine-grained read-only PAT stored in `${PROJECT}_GITHUB_PAT`

## What this template assumes

- You have a **global `~/.claude/`** with `pre_tool_bash.sh`, `pre_tool_write.sh`, `_lib.sh` hooks and `/format`, `/lint`, `/test`, `/status` slash commands. This template does **not** duplicate them -- see `docs/design-decisions.md` for why.
- You have `claude` CLI on PATH, `ANTHROPIC_API_KEY` set, and (for GitHub paths) `gh` CLI installed and Docker Desktop running.
- You're on Windows with PowerShell 7+, but Ralph drivers are dual-shipped (`.sh` + `.ps1`) so WSL/macOS/Linux work too.

## How it works (one paragraph)

The template's only job is to **kill ambiguity fast**. `/init-project` runs a structured interview (`docs/interview-questions.md` is the canonical list), writes the answers to `.claude/state/init-answers.json`, then invokes `scripts/render-init.ps1` which deterministically renders the templates into the project root with placeholder validation and atomic move semantics. After that, the template's own scaffolding files (`BOOTSTRAP.md`, `templates/`, `.claude/commands/init-project.md`, `scripts/render-init.ps1`, `scripts/new-from-template.ps1`) are removed -- the new project keeps only what it needs. Ralph loops, if enabled, then pick up `tasks.md` and run.

## Folder map

```
.claude/                    # Claude Code config -- slash commands, settings
templates/                  # Files render-init.ps1 renders into the project root
scripts/                    # Ralph drivers, render-init, smoke tests, GitHub PAT setup, clone helper
docs/                       # Reference: interview questions, Ralph spec, GitHub flow, design decisions
```

## Reading order if you want to understand the template

1. `BOOTSTRAP.md` -- what Claude reads first on a fresh project
2. `.claude/commands/init-project.md` -- the interview script
3. `scripts/render-init.ps1` -- the deterministic renderer
4. `docs/interview-questions.md` -- the canonical question list
5. `docs/ralph-loop.md` -- Ralph mechanics
6. `docs/design-decisions.md` -- why things are the way they are

## License

Personal use -- no license declared. Adjust if you ever publish.
