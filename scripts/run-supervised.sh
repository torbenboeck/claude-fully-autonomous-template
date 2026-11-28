#!/usr/bin/env bash
# run-supervised.sh — autonomous build with a SUPERVISOR Claude that triages escalations.
# Policy (low-interruption): worker runs up to 5 fix+re-review cycles with Codex, decides
# trivial/aesthetic calls itself, defers non-critical unsolved items to docs/backlog.md and
# keeps going, and escalates to the human ONLY when genuinely stuck AND consequential.
set -uo pipefail
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# The harness is read-only to the agent unless a human sets HARNESS_EDIT=1 for a maintenance
# session. A loop started with it would hand that override to every worker, so refuse here,
# before anything else and whether or not the smoke test runs.
if [ "${HARNESS_EDIT:-0}" = "1" ]; then
  echo "ERROR: HARNESS_EDIT=1 is set. That is the maintenance override that lets the agent edit hooks, settings and gate scripts; an unattended run must not inherit it. Unset it and start again." 1>&2
  exit 1
fi

command -v claude >/dev/null 2>&1 || { echo "ERROR: 'claude' CLI not on PATH."; exit 1; }

# A reviewer must exist -- primary or fallback. codex-review.sh prefers CODEX_REVIEW_CMD
# and only stands in with REVIEW_FALLBACK_CMD when the primary returns NO verdict at all
# (binary missing, auth expired, quota exhausted). A "VERDICT: FAIL" is never retried
# against the fallback: that would be gate-shopping. The gate is never skipped.
if [ -z "${CODEX_REVIEW_CMD:-}" ] && [ -z "${REVIEW_FALLBACK_CMD-claude -p}" ]; then
  echo "ERROR: no reviewer configured. Set CODEX_REVIEW_CMD (see docs/codex-review-setup.md)"
  echo "       or leave REVIEW_FALLBACK_CMD at its default."
  exit 1
fi

MAX_SUPERVISOR_ROUNDS="${MAX_SUPERVISOR_ROUNDS:-12}"
export MAX_ITERATIONS="${MAX_ITERATIONS:-150}"

# Two roles, two models. The worker grinds through well-specified tasks behind a review
# gate; the supervisor reads an escalation, the review, the spec and the diff and decides
# resolve / defer / escalate-to-human. That second job is where depth actually pays.
export RALPH_MODEL="${RALPH_MODEL:-sonnet}"
SUPERVISOR_MODEL="${SUPERVISOR_MODEL:-opus}"

# Same defaults as ralph.sh (see the notes there): no profile-level MCP servers in an
# unattended run (D-014), and a missing scanner is a failure, not a silent skip (D-015).
export RALPH_CLAUDE_FLAGS="${RALPH_CLAUDE_FLAGS---strict-mcp-config}"
export SECURITY_SCAN_STRICT="${SECURITY_SCAN_STRICT:-1}"

# --- worker prompt: one task per iteration, Codex-gated, low-interruption policy ---
export LOOP_PROMPT='Read CLAUDE.md and spec/ (the spec is normative — spec wins; an explicit [OPEN] marker is a deliberate user call — surface it; for ordinary silence or contradiction follow SPEC SILENCE below). Pick the first unchecked task in tasks.md. Implement it fully, honoring THIS project'\''s non-negotiable invariants as stated in CLAUDE.md and spec/ (e.g. determinism, module boundaries, rules/spec fidelity, data integrity, accessibility incl. valid a11y markup, i18n, local-only — whatever that project declares). Self-verify GREEN: run the project'\''s tests + build (and typecheck/lint if it has them). Never proceed red. Then run the adversarial Codex review: bash scripts/codex-review.sh.

REVIEW POLICY (minimize human interruptions):
- You may run UP TO 5 fix+re-review cycles for this task. After each FAIL, fix what you can and re-review.
- CLASSIFY every finding. CRITICAL = correctness, determinism, security, rules/spec fidelity, data integrity (loss/duplication/corruption of project data or state), or invalid/contradictory accessibility markup. CRITICAL findings are ALWAYS blocking: fix them, never defer, never waive.
- TRIVIAL / LOW-STAKES findings where the spec under-determines the answer (exact colour shade, copy wording, minor layout, naming): do NOT escalate to a human. Pick the reasonable on-spec option yourself; if it is a judgment call you MAY ask Codex to choose and follow its pick. Record a one-line rationale in docs/decisions.md and proceed.
- If after up to 5 cycles a finding still cannot reach PASS, judge whether it is DEFERRABLE: non-critical, does not break the shippable product, reversible later without large blast-radius, and does not block other tasks. If deferrable: append it to docs/backlog.md (task id, finding, why deferred, suggested fix), and if everything CRITICAL is green, commit the task (note the deferred item in the commit message), move it to ## Done, and CONTINUE to the next task.
- SPEC SILENCE OR CONTRADICTION (the common trap — do NOT halt by default): if the spec is silent or two passages appear to conflict but you can state a defensible, spec-consistent default (including a clear recommendation between options), TAKE IT. Record it in docs/decisions.md tagged [PROVISIONAL]/[REVISIT] (choice, rationale, rejected alternative, how to reverse) and CONTINUE. An upcoming freeze, or a later task baking the choice in, is NOT a reason to halt — make the call now and tag [REVISIT]; reversing a freshly-frozen artifact early is cheap.
- ESCALATE to a human (append a "## NEEDS-HUMAN: <crisp either/or>" entry to docs/escalations.md and stop) ONLY if BOTH: you genuinely cannot choose responsibly (the options diverge in user-facing product direction or values — the user'\''s call, not a code detail) AND the choice is hard to reverse / high blast-radius or blocks all remaining tasks. When unsure between provisional-decide and ESCALATE, prefer provisional-decide and keep going.

On PASS: make one local commit, apply the tasks.md idempotency rule, move the task to ## Done. Never weaken tests, hooks, .claude/settings, or the Codex review gate to make something pass. Respect the hosting invariant in CLAUDE.md (local-only projects never add a remote or push; never force-push anywhere). When all tasks are done and the last non-empty line of verification.md is DONE, stop. State lives in files; do not rely on memory from previous turns.'

# --- supervisor/arbiter prompt: resolve or defer; escalate only when stuck AND consequential ---
RESOLVER_PROMPT='You are the SUPERVISOR/ARBITER for an autonomous build. The worker recorded a blocker in docs/escalations.md (the newest open entry has a "## " heading). Read it, the cited docs/reviews/ file(s), CLAUDE.md, the relevant spec/, and the git diff. Unblock the build with MINIMAL human involvement.

RESOLVE-YOURSELF whenever possible: tooling artifacts, review false positives, clear correctness fixes, and trivial/aesthetic/ambiguous-but-reversible choices the spec under-determines (pick the reasonable on-spec option; you may rely on the Codex review as the gate). Apply the minimal change, record the decision + rationale in docs/decisions.md, then ARCHIVE it: append the entry to docs/escalations-resolved.md under a "## RESOLVED <YYYY-MM-DD> — <one-line outcome>" heading, and remove it from docs/escalations.md so the build continues. Never delete an escalation without archiving it first.

DEFER when a finding is non-critical, does not break the shippable product, is reversible later without large blast-radius, and does not block other tasks: move it to docs/backlog.md (with context + suggested fix), record the call in docs/decisions.md, ARCHIVE the entry to docs/escalations-resolved.md exactly as above, remove it from docs/escalations.md, and let the loop continue.

ESCALATE-TO-HUMAN (rewrite that entry heading to start with "## NEEDS-HUMAN:" and stop) ONLY if it is genuinely blocking AND either deciding now is hard to reverse / high blast-radius, OR it blocks all other remaining tasks. When unsure, prefer DEFER.

CRITICAL correctness/determinism/security/rules-fidelity/invalid-a11y-markup is NEVER deferred. Never weaken tests, hooks, .claude/settings, or the review gate. Stay in the repo; respect the hosting invariant in CLAUDE.md; never force-push. Make no changes beyond resolving the escalation.'

open_escalation() { [ -f docs/escalations.md ] && grep -qE '^## ' docs/escalations.md; }
needs_human()     { [ -f docs/escalations.md ] && grep -qE '^## NEEDS-HUMAN' docs/escalations.md; }
is_done()         { [ "$(awk 'NF{l=$0} END{print l}' verification.md 2>/dev/null)" = "DONE" ]; }

ts="$(date +%Y%m%d-%H%M%S)"; log="logs/supervised-$ts.log"; mkdir -p logs docs
echo "== Supervised autonomous build (low-interruption policy) =="
echo "Review gate:    ${CODEX_REVIEW_CMD:-<unset>}   fallback: ${REVIEW_FALLBACK_CMD-claude -p}"
echo "Models:         worker=$RALPH_MODEL  supervisor=$SUPERVISOR_MODEL"
echo "Security scan:  strict=$SECURITY_SCAN_STRICT   Claude flags: ${RALPH_CLAUDE_FLAGS:-<none>}"
echo "Max iterations: $MAX_ITERATIONS   (supervisor rounds: $MAX_SUPERVISOR_ROUNDS)"
echo "Log: $log   (follow: tail -f $log  |  dashboard: bash scripts/watch-progress.sh)"
bash scripts/smoke-perms.sh || { echo "Smoke test failed — aborting."; exit 1; }
export RALPH_SKIP_SMOKE=1   # ralph.sh would re-run the smoke test each round; it just passed here

{
for round in $(seq 1 "$MAX_SUPERVISOR_ROUNDS"); do
  echo ""; echo "############ supervised round $round / $MAX_SUPERVISOR_ROUNDS ############"
  bash scripts/ralph.sh
  rc=$?
  if is_done; then echo ">> BUILD COMPLETE — verification.md ends with DONE."; exit 0; fi
  if open_escalation; then
    if needs_human; then
      echo ">> NEEDS-HUMAN escalation — stopping for your decision. See docs/escalations.md."; printf '\a'; exit 3
    fi
    echo ">> Escalation detected — invoking supervisor to triage..."
    # shellcheck disable=SC2086  # flag list: word-splitting is intended
    claude --dangerously-skip-permissions $RALPH_CLAUDE_FLAGS --model "$SUPERVISOR_MODEL" -p "$RESOLVER_PROMPT" || echo "WARN: supervisor invocation exited non-zero."
    if needs_human; then
      echo ">> Supervisor escalated to you (NEEDS-HUMAN). Stopping. See docs/escalations.md."; printf '\a'; exit 3
    elif open_escalation; then
      echo ">> Supervisor left an unresolved entry — stopping for safety. See docs/escalations.md."; printf '\a'; exit 3
    else
      echo ">> Supervisor resolved/deferred it (see docs/decisions.md + docs/backlog.md). Resuming worker..."; continue
    fi
  fi
  echo ">> Worker stopped (rc=$rc) without DONE and without an open escalation — see the log above."; exit "$rc"
done
echo ">> Hit MAX_SUPERVISOR_ROUNDS ($MAX_SUPERVISOR_ROUNDS) — stopping so this can't ping-pong forever."; exit 4
} 2>&1 | tee "$log"
