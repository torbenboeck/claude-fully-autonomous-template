# GitHub setup -- two-phase flow (OPT-IN)

> **This template is local-only by default** -- the fail-closed bash hook blocks every
> `git push`, and that is the recommended mode for autonomous (Ralph) runs. GitHub hosting
> is an explicit opt-in chosen in the `/init-project` interview (`GIT_HOST=github`). When
> chosen, the renderer relaxes the plain-push block in `.claude/hooks/pre_tool_bash.sh`
> (force-push and history rewrites stay blocked forever). If you flip an already-rendered
> local-only project to GitHub later, you must make that hook edit yourself -- consciously.

When `/init-project` picks `github` as the host, the rendering script does **not** call GitHub. Instead, after rendering completes and the initial commit is made, the user runs `scripts/setup-github.ps1` from PowerShell. That script has two phases:

| Phase | What it does | Auth used |
|---|---|---|
| **A** | `gh repo create` + `git push -u origin main` | `gh` CLI's existing OAuth/PAT |
| **B** | Walks user through creating a **read-only fine-grained PAT** scoped to the repo created in phase A, then persists it in `$env:<PROJECT_UPPER>_GITHUB_PAT` | none -- the PAT is generated in the browser |

Two distinct credentials, two distinct purposes. The PAT in phase B is **only** for the GitHub MCP server's read-only API calls. It is **never** used to push code.

## Why two phases (and not one PAT for everything)

A fine-grained PAT scoped to a single repo cannot exist until the repo exists. Earlier versions of this template instructed the user to create the PAT first, then create the repo -- which forced either a chicken-and-egg "All repositories" PAT (worse blast radius) or an awkward two-step. Splitting into phases means each phase uses the right credential and nothing gets over-scoped.

## What the script does, step by step

### Phase A -- repo creation + push

1. Preflight: `gh` CLI present on PATH; `gh auth status` succeeds; current folder is a git repo; at least one commit exists (`/init-project` ensures this).
2. `gh repo create <name> --private --source=. --remote=origin` -- creates the repo on GitHub, sets `origin` to the new URL.
3. `git push -u origin main` -- uses `gh`'s auth (which is already wired into `git` via `gh auth setup-git`).
4. Reports the URL.

### Phase B -- fine-grained PAT for MCP

5. Opens `https://github.com/settings/personal-access-tokens/new`. Tells the user to scope to the just-created repo, with read-only Contents / Issues / Pull requests / Metadata.
6. Reads the PAT as `SecureString` -- never appears in command history or logs.
7. `[Environment]::SetEnvironmentVariable("$envVarName", $pat, "User")` -- permanent across reboots.
8. Reports -- open a new terminal so the env var loads, restart Claude Code so `.mcp.json` re-parses.

Skip phase B with `-SkipPat` if you don't want MCP yet.

## Why fine-grained PATs (and not classic)

Classic PATs grant access to **every repo on the account**. Fine-grained PATs scope to specific repos and specific permissions.

**Blast radius if the PAT leaks**: an attacker can read issues, PRs, and contents of this single repo only. They cannot push, cannot delete, cannot access other repos, cannot exfiltrate other secrets.

## Why env-var instead of `.env` or config file

- `.env` files end up in commits. Even with `.gitignore`, accidents happen.
- The env var lives in the OS user profile -- never touches the project folder.
- `.mcp.json` uses `${<PROJECT_UPPER>_GITHUB_PAT}` substitution (via the `PAT_ENV_REF` derived var in the renderer), so the config file is committable.

## Variable naming convention

`<PROJECT_UPPER>_GITHUB_PAT` (e.g. `my-app` -> `MY_APP_GITHUB_PAT`).

Multiple vibe-projects coexist; each gets its own PAT under its own env var. One leaks, the others are still safe.

## When MCP is also wired

`.mcp.json` references the env var directly. After phase B completes:

1. Close and reopen your terminal so the env var loads.
2. Restart Claude Code so `.mcp.json` re-parses with the populated value.
3. Type `/status` in Claude -- if the GitHub MCP block shows counts, it's working.

## Recovery -- common failure modes

**`gh: command not found`** -- Install from <https://cli.github.com/>, then `gh auth login`, then re-run.

**`Repository already exists`** -- The script catches this and only ensures the remote is set. If `git remote -v` shows nothing, run `git remote add origin https://github.com/<user>/<repo>.git` manually.

**`Push rejected -- non-fast-forward`** -- Someone pushed before you. `git pull --rebase origin main`, fix conflicts, push again.

**Env var doesn't show in new terminal** -- PowerShell sometimes caches. Open a fresh terminal **window**, not just a new tab. Verify with `echo $env:<PROJECT_UPPER>_GITHUB_PAT`.

**MCP server starts but errors `401`** -- The PAT was rejected. Most common cause: token expired, or permissions missing Metadata (which is mandatory). Re-run `setup-github.ps1` to rotate.

**Docker isn't running** -- `.mcp.json`'s `command: docker` requires Docker Desktop. Start it, then restart Claude Code.

## Rotating the PAT

When the 90-day expiry hits:

```powershell
.\scripts\setup-github.ps1 -ProjectName <project-name>
```

The script re-runs both phases. Phase A is a no-op when the repo already exists; phase B overwrites the env var with the new PAT.

## When to revoke

Revoke immediately if:
- You accidentally pasted the PAT into chat / a commit / a log.
- A laptop with the env var set is lost or stolen.
- The token shows up in `gh auth status` of someone who shouldn't have it.

Revocation: <https://github.com/settings/personal-access-tokens> -> find the token -> Revoke. Then re-run `setup-github.ps1` to generate a fresh one.
