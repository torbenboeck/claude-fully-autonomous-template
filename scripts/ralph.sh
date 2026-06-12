#!/usr/bin/env bash
# Ralph loop driver -- bash / WSL / macOS / Git Bash.
# Runs claude headless (-p), one fresh context per iteration. State lives in
# tasks.md + verification.md, not in Claude's context.
# Done signal: last non-empty line of verification.md is exactly "DONE".
#
# Usage:   bash scripts/ralph.sh
# Tunable: MAX_ITERATIONS (default 60), LOOP_PROMPT (override), MAX_CONSEC_FAILS (default 5)
# Requires: claude CLI on PATH, ANTHROPIC_API_KEY in environment.

set -uo pipefail   # NB: not -e — a single failing iteration must not kill the loop.

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

MAX_ITERATIONS="${MAX_ITERATIONS:-60}"
MAX_CONSEC_FAILS="${MAX_CONSEC_FAILS:-5}"
DEFAULT_PROMPT='Read CLAUDE.md for project context. Read tasks.md and pick the first unchecked task. Complete it fully. Update tasks.md: apply the idempotency rule before marking done (search both ## Tasks and ## Done for the T-ID; if duplicate, dedupe instead of re-moving), then move the completed `- [x]` line to ## Done. If all tasks are done and the last non-empty line of verification.md is DONE, stop. State lives in files; do not rely on memory from previous turns.'
LOOP_PROMPT="${LOOP_PROMPT:-$DEFAULT_PROMPT}"

[ -f verification.md ] || { echo "verification.md not found. Create them from the source template repo's templates/ first (see README)."; exit 1; }
[ -f tasks.md ]        || { echo "tasks.md not found. Create them from the source template repo's templates/ first (see README)."; exit 1; }

echo "=== Ralph loop starting ==="
echo "Project:        $(basename "$PROJECT_DIR")"
echo "Max iterations: $MAX_ITERATIONS   (abort after $MAX_CONSEC_FAILS consecutive errors)"
echo ""

consec_fails=0
for i in $(seq 1 "$MAX_ITERATIONS"); do
  echo "=== Iteration $i / $MAX_ITERATIONS ==="

  # Open escalation = real human gate. The loop prompt writes docs/escalations.md
  # (with a "## ..." entry) when it cannot resolve a task. Halt until a human clears it.
  if [ -f docs/escalations.md ] && grep -qE '^## ' docs/escalations.md; then
    echo "HALT: open escalation in docs/escalations.md — a task needs your decision."
    echo "      Resolve it, remove the '## ...' entry (or delete the file), then re-run."
    exit 2
  fi

  # DONE signal must be the LAST non-empty line; a stale/mid-file DONE doesn't count.
  last_line="$(awk 'NF{line=$0} END{print line}' verification.md 2>/dev/null)"
  if [ "$last_line" = "DONE" ]; then
    echo "verification.md ends with DONE. Exiting."
    exit 0
  fi

  if claude --dangerously-skip-permissions -p "$LOOP_PROMPT"; then
    consec_fails=0
  else
    rc=$?
    consec_fails=$((consec_fails+1))
    echo "WARN: claude exited with code $rc on iteration $i (consecutive failures: $consec_fails/$MAX_CONSEC_FAILS)."
    if [ "$consec_fails" -ge "$MAX_CONSEC_FAILS" ]; then
      echo "ERROR: $MAX_CONSEC_FAILS consecutive failures — aborting. Run 'claude --debug -p \"reply OK\"' to see the real error, then re-run this script (state is preserved in files + git)."
      exit 1
    fi
    echo "Retrying after a short backoff..."
    sleep 5
  fi

  echo "--- Iteration $i complete ---"
  sleep 2
done

echo "Reached max iterations ($MAX_ITERATIONS) without DONE signal in verification.md."
exit 1
