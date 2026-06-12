# Ralph loop — what it is, when to use it

Ralph is the autonomous-execution pattern this template ships ready for. The loop
calls `claude -p "<prompt>"` repeatedly until a file-based exit signal appears.
**State lives in files and git, not in Claude's context.** Each iteration starts fresh.

## Why this pattern

Claude Code's context is finite; long multi-step tasks blow it up. By storing tasks in
`tasks.md`, acceptance in `verification.md` (last non-empty line `DONE` when satisfied),
and re-launching Claude with a fresh context each iteration, you get unbounded execution
time without context pressure. The trade-off: every iteration re-reads `CLAUDE.md` +
`tasks.md`, so keep those tight.

## The contract

`scripts/ralph.sh` / `scripts/ralph.ps1`:

```pseudo
for i in 1..MAX_ITERATIONS:
    if last_non_empty_line(verification.md) == "DONE": exit 0
    run: claude --dangerously-skip-permissions -p "<LOOP_PROMPT>"
    sleep 2
exit 1
```

The DONE check inspects only the **last non-empty line** — a stale mid-file DONE does
not stop the loop.

## tasks.md / verification.md

- `tasks.md`: `- [ ]` pending, `- [x]` done (moved to `## Done`), `- [~]` in-progress;
  IDs `T-NNN` never reused; each ID appears exactly once across Tasks+Done (idempotency).
- `verification.md`: table `# | Criterion | Check | Status | Last output`; the literal
  `DONE` as the last non-empty line is the exit signal. `/verify` runs the checks.

## When to use Ralph

Good fit: generative/batch work, long iterative refinement, many small tasks. Bad fit:
single-decision design tasks, interactive debugging, anything needing per-step approval.

## SAFETY — read this carefully (it's the whole point of "fully autonomous")

Ralph invokes `claude --dangerously-skip-permissions`. That flag **bypasses** the
permission system, so the `deny`/`ask`/`allow` rules in `.claude/settings.json` **do
not fire**. What *does* still fire is **PreToolUse hooks**. This template therefore
ships its own **self-contained, fail-closed hooks**:

- `.claude/hooks/pre_tool_bash.sh` — blocks destructive `rm`, force-push always (plain
  `git push` too on local-only projects),
  pipe-to-shell RCE, `sudo`, disk-level ops, and secret reads.
- `.claude/hooks/pre_tool_write.sh` — blocks writes to secrets/keys/`.git` internals and
  writes outside the project root.

Unlike the gated template, these are **local to the repo** — you do **not** need a
global `~/.claude/` harness. They're wired in `settings.json` under `hooks.PreToolUse`.

**Before any unattended run: `bash scripts/smoke-perms.sh`.** It fires known-dangerous
payloads at the hooks and confirms they block (exit 2) and allow safe ones. If it fails,
the hooks aren't wired — do **not** run Ralph until fixed.

For maximum isolation on truly unsupervised runs, also run the whole loop inside a
Docker container or disposable VM (Anthropic's sandboxing guidance — see
`autonomous-best-practices.md`).

If you don't want the permission bypass, drop `--dangerously-skip-permissions` from the
driver — but then every Ask-triggering call interrupts the loop.

## Tuning

| Knob | Default | When to change |
|---|---|---|
| `MAX_ITERATIONS` | 60 | up for big batches, down for tight loops |
| `LOOP_PROMPT` | see driver | override for domain-specific guidance |
| `sleep 2` | 2s | up if rate-limited |

## Running it

From a separate terminal (not from inside Claude Code):

```bash
bash scripts/smoke-perms.sh        # safety gate FIRST
bash scripts/ralph.sh              # Linux/macOS/WSL/Git Bash
pwsh scripts/ralph.ps1             # Windows PowerShell
MAX_ITERATIONS=20 bash scripts/ralph.sh
```

When it exits, type `/status` inside Claude Code to see results.
