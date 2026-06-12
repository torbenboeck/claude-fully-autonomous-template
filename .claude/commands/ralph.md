---
description: Start an autonomous Ralph loop using the project's tasks.md and verification.md as state.
---

# /ralph — start the autonomous loop

Wrapper around `scripts/ralph.sh` (bash/WSL/macOS/Linux) or `scripts/ralph.ps1`
(PowerShell). Runs `claude --dangerously-skip-permissions -p "<loop-prompt>"` in a
loop until the **last non-empty line of `verification.md` is exactly `DONE`** — or
`MAX_ITERATIONS` is reached.

## Preconditions
1. `tasks.md` and `verification.md` exist in the project root.
2. At least one task is unchecked (`- [ ]`). If all `[x]` and verification ends with
   DONE — nothing to do.
3. **SAFETY GATE — run `bash scripts/smoke-perms.sh` first.** Under
   `--dangerously-skip-permissions` the settings.json deny/ask rules are bypassed;
   only the PreToolUse **hooks** protect the run. The smoke test confirms they're
   wired and fail-closed. If it fails, refuse to start the loop.

## Procedure
1. Pick the driver for the user's OS (`bash scripts/ralph.sh` or
   `pwsh scripts/ralph.ps1`).
2. Show the exact command + `MAX_ITERATIONS` (default 60), the loop prompt (read from
   the driver so it stays in sync), and the count of unchecked tasks. Ask to confirm.
3. On confirmation, **tell the user to run it in a separate terminal** — do NOT
   invoke the loop from within this Claude session. Ralph needs a fresh Claude
   context (a fresh CLI invocation) per iteration.
4. After it runs, the user types `/status` to see results.

## Constraints
- Do NOT invoke `claude` recursively from inside this session.
- Do NOT modify `tasks.md`/`verification.md` from this command — that's the loop's job.
- If `verification.md` already ends with `DONE`, refuse: the project is verified-complete.
