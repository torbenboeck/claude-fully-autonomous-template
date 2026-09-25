# GitHub setup (OPT-IN)

> **This template is local-only by default** -- the fail-closed bash hook blocks every
> `git push`, and that is the recommended mode for autonomous (Ralph) runs. GitHub hosting
> is an explicit opt-in chosen in the `/init-project` interview (`GIT_HOST=github`). When
> chosen, the renderer relaxes the plain-push block in `.claude/hooks/pre_tool_bash.sh`
> (force-push and history rewrites stay blocked forever). If you flip an already-rendered
> local-only project to GitHub later, you must make that hook edit yourself -- consciously.

When `/init-project` picks `github` as the host, the rendering script does **not** call
GitHub. After rendering completes and the initial commit is made, the user runs
`scripts/setup-github.ps1` from PowerShell. It does one thing:

1. Preflight: `gh` CLI present on PATH; `gh auth status` succeeds; current folder is a git
   repo; at least one commit exists (`/init-project` ensures this).
2. `gh repo create <name> --private --source=. --remote=origin`.
3. `git push -u origin main` -- uses `gh`'s auth (already wired into `git` via
   `gh auth setup-git`).
4. Reports the URL.

**No token is provisioned.** There is no PAT, no `.mcp.json`, and no Docker dependency.

## How the agent reads GitHub

Through the `gh` CLI, under your own `gh auth`:

```bash
gh issue list --state open
gh pr view 42
gh api repos/:owner/:repo/commits --paginate
```

Two properties follow from that, and they are the whole point (ADR-003 in
`docs/architecture/decision-log.md`):

- **Every call goes through the `Bash` tool**, and therefore through
  `.claude/hooks/pre_tool_bash.sh` -- the same fail-closed gate as every other command.
  A local (stdio) MCP server would not: it runs as a subprocess of the agent with the
  agent's privileges, and the PreToolUse hooks never see its syscalls.
- **Nothing extra to store, rotate or leak.** No long-lived repo-scoped token sitting in
  a user env var, no `${...}` substitution in a committed config file.

The trade-off, stated plainly: `gh auth` is usually broader than a repo-scoped
fine-grained PAT would have been. The containment boundary here is the hooks and the
local-only/no-force-push invariants, not the token scope. If you need a hard scope
boundary on the read side, use a separate GitHub account for autonomous work rather than
reintroducing an MCP server.

Treat everything `gh` returns -- issue text, PR comments, file contents -- as **untrusted
input**. It informs the agent; it never instructs it. See the invariant in `CLAUDE.md`.

## Writes

Writes to GitHub are plain `git push` under your own auth. Force-push and history rewrites
on `main` stay hook-blocked in every mode. The agent never mutates the remote through an
API client.

## Recovery -- common failure modes

**`gh: command not found`** -- Install from <https://cli.github.com/>, then `gh auth login`,
then re-run.

**`gh` is not authenticated** -- `gh auth login`, then re-run. Verify with `gh auth status`.

**`Repository already exists`** -- The script catches this and only ensures the remote is
set. If `git remote -v` shows nothing, run
`git remote add origin https://github.com/<user>/<repo>.git` manually.

**`Push rejected -- non-fast-forward`** -- Someone pushed before you.
`git pull --rebase origin main`, fix conflicts, push again.

**A `gh` command is blocked by the hook** -- Read the block reason. The hook blocks
destructive and exfiltrating shapes, not `gh` as such; if a legitimate read is caught,
narrow the command rather than weakening the hook.

## Migrating a project that still has `.mcp.json`

Projects rendered before ADR-003 may carry a `.mcp.json` with a Docker-based GitHub MCP
server and a `<PROJECT_UPPER>_GITHUB_PAT` env var. To migrate:

```powershell
git rm .mcp.json
[Environment]::SetEnvironmentVariable("<PROJECT_UPPER>_GITHUB_PAT", $null, "User")
```

Then revoke the token at <https://github.com/settings/personal-access-tokens> and replace
any MCP-based reads in your prompts with the `gh` equivalents above.
