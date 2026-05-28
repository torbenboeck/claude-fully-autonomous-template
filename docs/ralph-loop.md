# Ralph loop -- what it is, when to use it

Ralph is the autonomous-execution pattern this template ships ready for. Named after the recursive Ralph Wiggum meme, the loop calls `claude -p "<prompt>"` repeatedly until a file-based exit signal appears. **State lives in files, not in Claude's context.** Each iteration starts fresh.

## Why this pattern

Claude Code's context is finite. Long tasks that require many steps blow it up. By:

1. Storing tasks in `tasks.md` (checklist format)
2. Storing acceptance in `verification.md` (last non-empty line is `DONE` when satisfied)
3. Re-launching Claude with a fresh context each iteration

you get unbounded execution time without context pressure. The trade-off: every iteration must re-read `CLAUDE.md` + `tasks.md` to know what's going on, so those files must be tight.

## The contract

The driver (`scripts/ralph.sh` or `scripts/ralph.ps1`) does exactly this in a loop:

```pseudo
for i in 1..MAX_ITERATIONS:
    if last_non_empty_line(verification.md) == "DONE":
        exit 0
    run: claude --dangerously-skip-permissions -p "<LOOP_PROMPT>"
    sleep 2
exit 1  # max iterations hit
```

The DONE check inspects only the **last non-empty line**. A stale `DONE` somewhere mid-file (e.g. from an earlier completed run summary) does not stop the loop.

The default `LOOP_PROMPT` is:

> Read CLAUDE.md for project context. Read tasks.md and pick the first unchecked task. Complete it fully. Update tasks.md: apply the idempotency rule before marking done (search both ## Tasks and ## Done for the T-ID; if duplicate, dedupe instead of re-moving), then move the completed `- [x]` line to ## Done. If all tasks are done and the last non-empty line of verification.md is DONE, stop. State lives in files; do not rely on memory from previous turns.

## What goes in `tasks.md`

- `- [ ]` lines are pending work
- `- [x]` lines are completed (Ralph moves them to `## Done` section)
- `- [~]` lines are in-progress (rare; Ralph normally completes in one iteration)
- Task IDs `T-NNN` are monotonic and never reused
- **Idempotency rule**: each T-ID appears exactly once across `## Tasks` + `## Done` combined (see `tasks.md` for the dedupe procedure)

A good task:
- Imperative ("Add X endpoint", not "Look into Y")
- Has a verifiable outcome ("the test for X passes")
- Fits in one iteration (if too big, split via `/plan`)

## What goes in `verification.md`

- Table with columns: `# | Criterion | Check | Status | Last output`
- Each `Check` cell is either an executable command (wrapped in backticks) or the literal token `manual`
- Status cells get updated by `/verify`, not by Ralph itself
- The literal `DONE` line as the last non-empty line is the exit signal

A good criterion:
- Has an executable check where possible
- Has manual fallback only when there's no other choice
- Doesn't change just because tasks change -- tasks are *how*, criteria are *what*

## When to use Ralph

**Good fit:**
- Generative or batch work -- generating levels, processing many files, running test sweeps
- Long iterative refinement -- "make this passing test pass, then this one, then this one"
- Anything where the unit of work is small but the count is large

**Bad fit:**
- Single-decision tasks ("design the API") -- just talk to Claude directly
- Interactive exploration ("help me debug why X fails") -- Ralph's lack of memory is a feature, not a bug
- Work that requires human approval on each step

## Common pitfalls

1. **Tasks too coarse.** If a single `- [ ]` takes more than one iteration to complete, Ralph either gives up or loops on the same task. Fix: split via `/plan`.

2. **`CLAUDE.md` too long.** Every iteration re-reads it. Aim for under ~200 lines.

3. **State not file-backed.** Anything Claude needs to remember across iterations must be written to a file. The classic mistake: marking a task done in memory but forgetting to update `tasks.md`.

4. **DONE signal noise.** The check inspects only the last non-empty line -- it must be exactly `DONE`, no punctuation, no whitespace. Stale DONE earlier in the file is ignored.

5. **No safety rails -- read this carefully.** Ralph invokes `claude --dangerously-skip-permissions`. This flag bypasses Claude Code's permission system (settings.json `deny` / `ask` / `allow` rules **do not fire**). Hooks defined under `hooks:` in settings (PreToolUse, PostToolUse, etc.) **still fire** -- they're a separate enforcement layer. So the actual safety story for Ralph is:

   - **What still protects you:** the global `~/.claude/hooks/pre_tool_bash.sh` and `pre_tool_write.sh` from this template's expected harness -- they block secrets reads, `.env` writes, dangerous resets, force-pushes via Bash patterns, etc. They fail-closed.
   - **What does not protect you:** every `deny` and `ask` entry in `.claude/settings.json`. They are inert under `--dangerously-skip-permissions`. Treat them as documentation, not enforcement.
   - **Verify before running Ralph autonomously on a destructive-prone project:** run `scripts/smoke-perms.ps1` to confirm a known-dangerous command is still blocked by hooks when the skip flag is on. If it isn't, the hooks aren't wired and Ralph is unsafe.

   If you don't want the permission-bypass, edit `scripts/ralph.{sh,ps1}` to drop `--dangerously-skip-permissions`. Trade-off: every tool call that would have triggered Ask interrupts the loop.

## Tuning

| Knob | Default | When to change |
|---|---|---|
| `MAX_ITERATIONS` | 60 | Increase for very large batches; decrease for tight feedback loops |
| `LOOP_PROMPT` | see above | Override to add domain-specific guidance |
| `sleep 2` | 2s between iterations | Increase if you're rate-limited |

## Running it

From a separate terminal (not from inside Claude Code itself):

```bash
bash scripts/ralph.sh                    # Linux/macOS/WSL
pwsh scripts/ralph.ps1                   # Windows
MAX_ITERATIONS=20 bash scripts/ralph.sh  # tighter loop
```

When it exits, type `/status` inside Claude Code to see what happened.
