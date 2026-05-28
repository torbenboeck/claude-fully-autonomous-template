---
description: Start an autonomous Ralph loop using the project's tasks.md and verification.md as state.
---

# /ralph — start the autonomous loop

Wrapper around `scripts/ralph.sh` (bash/WSL/macOS/Linux) or `scripts/ralph.ps1` (PowerShell). Runs `claude --dangerously-skip-permissions -p "<loop-prompt>"` in a loop until `verification.md` ends with a line containing only `DONE` — or `MAX_ITERATIONS` is reached.

## Preconditions

1. Confirm `.claude/state/initialized.json` exists. If not, tell the user to run `/init-project` first.
2. Confirm `tasks.md` and `verification.md` exist in the project root.
3. Confirm at least one task in `tasks.md` is unchecked (`[ ]`). If everything is `[x]` and verification.md ends with DONE — there's nothing to do.

## Procedure

1. Ask the user which driver to use:
   - `bash scripts/ralph.sh` (Linux/macOS/WSL)
   - `pwsh scripts/ralph.ps1` (Windows PowerShell)
   - Default to the OS the user is on. Detect via `uname` or `$env:OS`.

2. Show the user the exact command and ask for confirmation. Display:
   - `MAX_ITERATIONS` (default 60 — adjustable via env var)
   - Current loop prompt (read from `scripts/ralph.{sh,ps1}` so it stays in sync)
   - Current number of unchecked tasks

3. On confirmation, **do not execute the loop from within Claude Code itself.** Tell the user to run the command in a separate terminal. This is intentional — Ralph needs a fresh Claude context per iteration, which means a fresh CLI invocation.

4. After the loop runs, the user comes back and types `/status` to see results.

## Constraints

- **Do not** invoke `claude` recursively from inside this Claude session. The driver is meant to be run from a parent shell.
- **Do not** modify `tasks.md` or `verification.md` from this command — that's the loop's job.
- If `verification.md` already ends with `DONE` before the loop starts, refuse and tell the user the project is verified-complete.
