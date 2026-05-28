#!/usr/bin/env bash
# Ralph loop driver -- bash / WSL / macOS / Linux.
# Runs claude in headless mode (-p), one fresh context per iteration.
# State lives in tasks.md + verification.md, not in Claude's context.
# Done signal: last non-empty line of verification.md is exactly "DONE".
#
# Usage:   bash scripts/ralph.sh
# Tunable: MAX_ITERATIONS env var (default 60)
# Tunable: LOOP_PROMPT env var (override the default prompt)
# Requires: claude CLI on PATH, ANTHROPIC_API_KEY in environment.

set -e

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

MAX_ITERATIONS="${MAX_ITERATIONS:-60}"
DEFAULT_PROMPT='Read CLAUDE.md for project context. Read tasks.md and pick the first unchecked task. Complete it fully. Update tasks.md: apply the idempotency rule before marking done (search both ## Tasks and ## Done for the T-ID; if duplicate, dedupe instead of re-moving), then move the completed `- [x]` line to ## Done. If all tasks are done and the last non-empty line of verification.md is DONE, stop. State lives in files; do not rely on memory from previous turns.'
LOOP_PROMPT="${LOOP_PROMPT:-$DEFAULT_PROMPT}"

if [ ! -f "verification.md" ]; then
  echo "verification.md not found. Run /init-project first."
  exit 1
fi

if [ ! -f "tasks.md" ]; then
  echo "tasks.md not found. Run /init-project first."
  exit 1
fi

echo "=== Ralph loop starting ==="
echo "Project: $(basename "$PROJECT_DIR")"
echo "Max iterations: $MAX_ITERATIONS"
echo ""

for i in $(seq 1 "$MAX_ITERATIONS"); do
  echo "=== Iteration $i / $MAX_ITERATIONS ==="

  # DONE signal must be the last non-empty line; stale or mid-file DONE doesn't count.
  last_line="$(awk 'NF{line=$0} END{print line}' verification.md 2>/dev/null)"
  if [ "$last_line" = "DONE" ]; then
    echo "verification.md ends with DONE. Exiting."
    exit 0
  fi

  claude --dangerously-skip-permissions -p "$LOOP_PROMPT"

  echo "--- Iteration $i complete ---"
  sleep 2
done

echo "Reached max iterations ($MAX_ITERATIONS) without DONE signal in verification.md."
exit 1
