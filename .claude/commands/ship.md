---
description: Implement a task, get adversarial Codex reviews on the codebase, and commit locally — low-interruption: up to 5 review cycles, decide trivia itself, defer non-critical items, escalate only when stuck AND consequential.
argument-hint: <task description>
---

# /ship — implement → Codex-review-on-codebase → local commit

The review runs against the working tree / local diff; a PASS results in a
local commit. Obey CLAUDE.md and any spec/; if a rule there conflicts with this
procedure, stop and ask. If $ARGUMENTS is empty, ask for the task first.

TASK: $ARGUMENTS

## 1. Setup
- Clean working tree (`git status`); on local `main`. Re-read CLAUDE.md (+ spec/).

## 2. Implement
- Do the task in small steps. Add/extend tests for what you build.

## 3. Self-verify (gate before review — never review red code)
- Run the full suite: tests + typecheck + lint + build. Fix anything red first.
- If the task touched dependencies or added a network/crypto/auth surface, also run
  `bash scripts/security-scan.sh --deps --code`. The secret scan runs automatically at
  commit time via the `pre-commit` hook; a secret finding is never waived or deferred.

## 4. Adversarial Codex review on the codebase
- `bash scripts/codex-review.sh` (read-only; deterministic `VERDICT:` line; saved to
  docs/reviews/). Missing/ambiguous verdict ⇒ treat as FAIL.

## 5. Review policy (low-interruption)
- You may run **up to 5** fix+re-review cycles for this task.
- **CRITICAL** findings (correctness, determinism, security, rules/spec fidelity, data
  integrity (loss/duplication/corruption), invalid/contradictory a11y markup) are **always blocking** — fix them,
  never defer, never waive.
- **Trivial / low-stakes** findings the spec under-determines (exact colour, copy,
  minor layout, naming): **don't escalate** — pick the reasonable on-spec option
  yourself (you MAY ask Codex to choose), log one line in `docs/decisions.md`, proceed.
- If after 5 cycles a finding still can't reach PASS and it is **DEFERRABLE**
  (non-critical, reversible later without large blast-radius, not blocking other work):
  append it to `docs/backlog.md` and, if everything CRITICAL is green, commit (note the
  deferred item) and finish — do not block.
- **Escalate to the human** (`## NEEDS-HUMAN:` in docs/escalations.md, then stop)
  **only** if genuinely blocking AND (deciding now is hard to reverse / high
  blast-radius, OR it blocks the other remaining tasks). When unsure, prefer DEFER.

## 6. Commit on PASS
- One clean local commit (`feat:`/`fix:`). Confirm suite still green.

## Hard rules
- Never commit with failing tests/typecheck/lint/build.
- Never commit on an unresolved CRITICAL finding.
- Never weaken tests, hooks, .claude/settings, the security scanners, or the Codex gate
  to pass — no suppression comments, no severity downgrades, no ignore files added to
  clear a finding, no `--no-verify` (the hook blocks it).
- Respect the hosting invariant in CLAUDE.md: local-only projects never add a remote or
  push; GitHub-opt-in projects may push, never force-push. The reviewer is read-only.
- Spec/design ambiguity that is genuinely consequential → pause and ask. Trivial
  ambiguity → decide and log. Non-critical dead-ends → backlog and continue.

## User-contradiction handling
If a new instruction contradicts an earlier one in this session, surface the conflict
and ask which supersedes — don't silently merge.
