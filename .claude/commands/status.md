---
description: Render current project state — progress on tasks.md and verification.md.
---

# /status — current project state

Show the user a concise snapshot of where the project is.

## Procedure

1. Confirm `.claude/state/initialized.json` exists. If not, say "project not initialized — run /init-project" and stop.

2. Read `tasks.md` and count:
   - Total tasks (lines matching `^- \[[ x~]\]`)
   - Completed (`- [x]`)
   - Pending (`- [ ]`)
   - Currently in-progress (`- [~]`)
   - Also check `## Done` section for completed tasks moved there.

3. Read `verification.md` and detect:
   - Is the last non-empty line exactly `DONE`? → project verification complete.
   - Otherwise: count rows by Status cell (✅ pass, ❌ fail, ⏸ skip, empty = unrun).

4. Read `.claude/state/initialized.json` and report:
   - Project name, runtime, git-host.
   - Days since initialization (today − `initializedAt`).

5. **GitHub MCP block (only if `useGithubMcp: true` in initialized.json):**
   - Read the rendered `.mcp.json` to find the actual server name (it's `github_<PROJECT_NAME_SNAKE>`, but read it rather than guess).
   - List available tools from that server. The exact tool names depend on the MCP server version — discover them rather than hard-coding. Common names: `list_issues`, `list_pull_requests`, `get_repository`.
   - Call the listing tools with `state=open, perPage=20`. Report counts.
   - If the MCP server isn't loaded (Docker not running, env var missing), skip silently and add one line: "GitHub MCP not connected (see docs/github-setup.md)".

6. Render the report in this format:

```
# <PROJECT_NAME> — status

Initialized: <DATE> (<N> days ago)  •  Runtime: <RUNTIME>  •  Host: <GIT_HOST>

## tasks.md
- Total: <T>  •  Done: <D>  •  Pending: <P>  •  In-progress: <I>

## verification.md
- Acceptance criteria: <pass>/<total> passing
- Verification status: <DONE | IN PROGRESS>

## GitHub (if MCP wired)
- Open issues: <N>  •  Open PRs: <M>

## Next unchecked task
> <first `- [ ]` line from tasks.md, or "(none)">
```

## Constraints

- **Read-only.** Never modify any file.
- **Honest counts.** If a regex doesn't match, say "could not parse" rather than guessing.
- **No nag.** Don't append "you should now …" suggestions unless the user asks.
- **Discover MCP tools, don't hard-code.** Server name comes from `.mcp.json`; tool list comes from the server's tool advertisement.
