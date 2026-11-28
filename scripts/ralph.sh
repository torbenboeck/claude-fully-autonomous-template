#!/usr/bin/env bash
# Ralph loop driver -- bash / WSL / macOS / Git Bash.
# Runs claude headless (-p), one fresh context per iteration. State lives in
# tasks.md + verification.md, not in Claude's context.
# Done signal: last non-empty line of verification.md is exactly "DONE".
#
# Usage:   bash scripts/ralph.sh
# Tunable: MAX_ITERATIONS (default 60), LOOP_PROMPT (override),
#          MAX_CONSEC_FAILS (default 5), RALPH_SKIP_SMOKE=1 (skip the hook smoke test,
#          e.g. when a wrapper like run-supervised.sh already ran it),
#          RALPH_MODEL (default 'sonnet' -- see below),
#          RALPH_CLAUDE_FLAGS (default '--strict-mcp-config' -- see below),
#          SECURITY_SCAN_STRICT (default 1 here -- see below).
# Claude profile: the default one (~/.claude). Set CLAUDE_CONFIG_DIR yourself before
# calling this script if the loop should run under a different profile.
#
# MODEL: the worker's job is mechanical -- take the next task, implement it, run the
# suite, react to review findings. The spec is the source of truth and the review gate
# catches mistakes, so this does not need the most expensive model; running 60 iterations
# on one is the classic way to burn a budget for nothing. Hard judgement belongs to the
# supervisor in run-supervised.sh (SUPERVISOR_MODEL), not here. Override per run:
#   RALPH_MODEL=opus bash scripts/ralph.sh
#
# MCP: D-014 says no MCP server, because the PreToolUse hooks gate Bash/Write and nothing
# gates an MCP server. The repo ships no .mcp.json, but servers configured in your Claude
# PROFILE would still load -- so the loop passes --strict-mcp-config (use only servers
# given via --mcp-config, i.e. none). Override with RALPH_CLAUDE_FLAGS='' if you must.
#
# SCANNING: D-015 says an unattended run needs SECURITY_SCAN_STRICT=1, or the secret scan
# can silently do nothing. The drivers therefore default it to 1 and refuse to start
# without a scanner. Opt out, knowingly, with SECURITY_SCAN_STRICT=0.
# Requires: claude CLI on PATH (subscription login or ANTHROPIC_API_KEY).

set -uo pipefail   # NB: not -e — a single failing iteration must not kill the loop.

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

# The harness is read-only to the agent unless a human sets HARNESS_EDIT=1 for a maintenance
# session. A loop started with it would hand that override to every worker, so refuse here,
# before anything else and whether or not the smoke test runs.
if [ "${HARNESS_EDIT:-0}" = "1" ]; then
  echo "ERROR: HARNESS_EDIT=1 is set. That is the maintenance override that lets the agent edit hooks, settings and gate scripts; an unattended run must not inherit it. Unset it and start again." 1>&2
  exit 1
fi

MAX_ITERATIONS="${MAX_ITERATIONS:-60}"
MAX_CONSEC_FAILS="${MAX_CONSEC_FAILS:-5}"
RALPH_MODEL="${RALPH_MODEL:-sonnet}"
RALPH_CLAUDE_FLAGS="${RALPH_CLAUDE_FLAGS---strict-mcp-config}"
export SECURITY_SCAN_STRICT="${SECURITY_SCAN_STRICT:-1}"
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

# Safety gate: prove the fail-closed hooks are live AND wired (settings.json + git
# core.hooksPath) before running unattended.
# (--dangerously-skip-permissions bypasses settings.json rules; only PreToolUse hooks fire.)
if [ "${RALPH_SKIP_SMOKE:-0}" != "1" ] && [ -f scripts/smoke-perms.sh ]; then
  bash scripts/smoke-perms.sh || { echo "ERROR: smoke-perms failed — hooks are not wired. Do NOT run Ralph until fixed."; exit 1; }
fi

# Strict scanning with no scanner would block every commit and burn the whole run.
# Fail here instead, loudly.
if [ "$SECURITY_SCAN_STRICT" = "1" ] && ! bash scripts/security-scan.sh --check >/dev/null 2>&1; then
  echo "ERROR: SECURITY_SCAN_STRICT=1 but no secret scanner is available."
  echo "       Set SECRET_SCAN_CMD or start Docker (see docs/security-scanning.md),"
  echo "       or run with SECURITY_SCAN_STRICT=0 to knowingly commit UNSCANNED."
  exit 1
fi

echo "=== Ralph loop starting ==="
echo "Project:        $(basename "$PROJECT_DIR")"
echo "Max iterations: $MAX_ITERATIONS   (abort after $MAX_CONSEC_FAILS consecutive errors)"
echo "Model:          $RALPH_MODEL   (override with RALPH_MODEL=<model>)"
echo "Review gate:    ${CODEX_REVIEW_CMD:-<unset>}   fallback: ${REVIEW_FALLBACK_CMD-claude -p}"
echo "Security scan:  strict=$SECURITY_SCAN_STRICT   (0 = a missing scanner only warns)"
echo "Claude flags:   --dangerously-skip-permissions ${RALPH_CLAUDE_FLAGS:-<none>}"
echo "Claude profile: ${CLAUDE_CONFIG_DIR:-default (~/.claude)}"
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

  # shellcheck disable=SC2086  # RALPH_CLAUDE_FLAGS is a flag list: word-splitting is intended
  if claude --dangerously-skip-permissions $RALPH_CLAUDE_FLAGS --model "$RALPH_MODEL" -p "$LOOP_PROMPT"; then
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
