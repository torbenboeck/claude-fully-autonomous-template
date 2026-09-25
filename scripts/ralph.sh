#!/usr/bin/env bash
# Private Claude profile: keep Ralph/vibe sessions off the work gateway (work config
# lives in ~/.claude; private auth+settings in .claude-private). Respects an explicit
# pre-set CLAUDE_CONFIG_DIR. USERPROFILE wins on Git Bash so claude.exe gets a Windows path.
export CLAUDE_CONFIG_DIR="${CLAUDE_CONFIG_DIR:-${USERPROFILE:-$HOME}/.claude-private}"
# Ralph loop driver -- bash / WSL / macOS / Git Bash.
# Runs claude headless (-p), one fresh context per iteration. State lives in
# tasks.md + verification.md, not in Claude's context.
# Done signal: last non-empty line of verification.md is exactly "DONE".
#
# Usage:   bash scripts/ralph.sh
# Tunable: MAX_ITERATIONS (default 60), LOOP_PROMPT (override),
#          MAX_CONSEC_FAILS (default 5), RALPH_SKIP_SMOKE=1 (skip the hook smoke test,
#          e.g. when a wrapper like run-supervised.sh already ran it),
#          RALPH_MODEL (default 'sonnet' -- see below).
#
# MODEL: the worker's job is mechanical -- take the next task, implement it, run the
# suite, react to review findings. The spec is the source of truth and the review gate
# catches mistakes, so this does not need the most expensive model; running 60 iterations
# on one is the classic way to burn a budget for nothing. Hard judgement belongs to the
# supervisor in run-supervised.sh (SUPERVISOR_MODEL), not here. Override per run:
#   RALPH_MODEL=opus bash scripts/ralph.sh
# Requires: claude CLI on PATH (subscription login or ANTHROPIC_API_KEY).

set -uo pipefail   # NB: not -e — a single failing iteration must not kill the loop.

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

MAX_ITERATIONS="${MAX_ITERATIONS:-60}"
MAX_CONSEC_FAILS="${MAX_CONSEC_FAILS:-5}"
RALPH_MODEL="${RALPH_MODEL:-sonnet}"
DEFAULT_PROMPT='Read CLAUDE.md for project context (and spec/ if present — the spec is normative). Read tasks.md and pick the first unchecked task. Complete it fully, honoring the non-negotiable invariants in CLAUDE.md. Self-verify GREEN (tests + typecheck/lint/build as the project defines them) — never proceed red. Before any commit, run the adversarial review (bash scripts/codex-review.sh) and require VERDICT: PASS. If the spec is silent or blocked, follow the Clarification & escalation policy in CLAUDE.md: prefer a logged provisional decision in docs/decisions.md; escalate via docs/escalations.md only for genuine product/values calls that are costly to reverse. Update tasks.md: apply the idempotency rule before marking done (search both ## Tasks and ## Done for the T-ID; if duplicate, dedupe instead of re-moving), then move the completed `- [x]` line to ## Done. If all tasks are done and the last non-empty line of verification.md is DONE, stop. State lives in files; do not rely on memory from previous turns.'
LOOP_PROMPT="${LOOP_PROMPT:-$DEFAULT_PROMPT}"

[ -f verification.md ] || { echo "verification.md not found. Create them from the source template repo's templates/ first (see README)."; exit 1; }
[ -f tasks.md ]        || { echo "tasks.md not found. Create them from the source template repo's templates/ first (see README)."; exit 1; }
command -v claude >/dev/null 2>&1 || { echo "ERROR: 'claude' CLI not on PATH."; exit 1; }

# A reviewer must exist. Without one, scripts/codex-review.sh returns FAIL on every task
# and the loop can never commit -- it just burns iterations. Fail here instead, loudly.
if [ -z "${CODEX_REVIEW_CMD:-}" ] && [ -z "${REVIEW_FALLBACK_CMD-claude -p}" ]; then
  echo "ERROR: no reviewer configured. Set CODEX_REVIEW_CMD (see docs/codex-review-setup.md)"
  echo "       or leave REVIEW_FALLBACK_CMD at its default. The gate is never skipped."
  exit 1
fi

# Safety gate: prove the fail-closed hooks are live before running unattended.
# (--dangerously-skip-permissions bypasses settings.json rules; only PreToolUse hooks fire.)
if [ "${RALPH_SKIP_SMOKE:-0}" != "1" ] && [ -f scripts/smoke-perms.sh ]; then
  bash scripts/smoke-perms.sh || { echo "ERROR: smoke-perms failed — hooks are not wired. Do NOT run Ralph until fixed."; exit 1; }
fi

echo "=== Ralph loop starting ==="
echo "Project:        $(basename "$PROJECT_DIR")"
echo "Max iterations: $MAX_ITERATIONS   (abort after $MAX_CONSEC_FAILS consecutive errors)"
echo "Model:          $RALPH_MODEL   (override with RALPH_MODEL=<model>)"
echo "Review gate:    ${CODEX_REVIEW_CMD:-<unset>}   fallback: ${REVIEW_FALLBACK_CMD-claude -p}"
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

  # Empty queue + no DONE = only human-gated work (manual verification rows) remains.
  # Stop cleanly instead of burning iterations in no-op loops.
  if ! grep -qE '^- \[ \]' tasks.md; then
    echo "Queue empty (no unchecked tasks) and verification.md does not end with DONE."
    echo "Human gates remain: sign off the manual rows in verification.md (or add new tasks), then re-run."
    exit 3
  fi

  if claude --dangerously-skip-permissions --model "$RALPH_MODEL" -p "$LOOP_PROMPT"; then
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
