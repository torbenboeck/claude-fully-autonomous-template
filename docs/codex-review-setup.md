# Codex adversarial review — on the codebase, no PR

This template runs **Codex as an adversarial reviewer directly against the
codebase** (working tree / local diff), not against a GitHub pull request. The
review is the gate in `/ship`: a deterministic `VERDICT: PASS` is required before
any local commit.

## Why review the codebase instead of a PR

- No GitHub in this template (by design — local-only to start).
- The valuable property of PR review is an **independent reviewer in a fresh
  context** that sees only the change and the criteria. You get that from Codex
  reading the local diff just as well as from a PR — without the remote.

## The contract `/ship` relies on

The reviewer must end its reply with **exactly one** final line:

```
VERDICT: PASS
```

or

```
VERDICT: FAIL
1. <blocking item>
2. <blocking item>
```

Missing or ambiguous verdict ⇒ treated as **FAIL**. The reviewer runs **read-only**
— it reviews, it never edits.

## Wiring your Codex tool

`scripts/codex-review.sh` is a thin wrapper. It builds the prompt + captures the
diff, then pipes both on stdin to whatever you put in `CODEX_REVIEW_CMD`, and parses
the final `VERDICT:` line. Set it to however you invoke Codex, e.g.:

```bash
# OpenAI Codex CLI — read the prompt from stdin (the trailing `-`).
# `codex exec` is non-interactive and read-only by default; --sandbox is explicit.
export CODEX_REVIEW_CMD='codex exec --sandbox read-only -'
# If your codex version rejects --sandbox, the minimal form also works (read-only is default):
#   export CODEX_REVIEW_CMD='codex exec -'
# (Older docs showed --ask-for-approval never; some versions reject it on `exec`. Omit it.)
```
Quick check it works (should print a VERDICT line):
```bash
echo "Reply with exactly one line: VERDICT: PASS" | codex exec --sandbox read-only -
```
Prerequisite: `codex` installed and authenticated (`codex login`, or `OPENAI_API_KEY` set).
Check your version's exact flags with `codex exec --help`.

Then `/ship` step 4 just runs `bash scripts/codex-review.sh`. The review is saved to
`docs/reviews/<timestamp>.md` for auditability.

> If you instead have a global Claude Code slash command like
> `/codex:adversarial-review`, you can use that directly with the same
> deterministic-verdict instruction, pointed at the working tree. The wrapper exists
> so the flow works even without that global command.

## What to tell the reviewer to focus on

Point Codex at correctness hot-spots and the project's stated invariants
(`CLAUDE.md`, `spec/`). Ask it to take the **strictest reasonable reading** of any
ambiguous invariant, verify that **tests actually cover** the change, and look for
regressions, security holes, and edge cases. Prefer **positive** invariant
formulations in your spec so the strict reading and the intended reading coincide.

## Escalation rules (in `/ship`)

- Up to **5 fix+re-review cycles** per task before pausing for the human (matches the
  loop policy in `CLAUDE.md` / `run-supervised.sh`).
- CRITICAL findings (correctness, determinism, security, spec fidelity, data integrity)
  are always blocking — fix, never defer or waive.
- A **spec/design** question (not a bug) ⇒ follow the Clarification & escalation policy:
  prefer a logged `[PROVISIONAL]` decision; escalate only genuine product/values calls
  that are costly to reverse.
- A **user contradiction** across turns ⇒ surface and ask which supersedes.
- Summarise each round's findings + fixes in `docs/reviews/` so the trail is auditable.

## Fallback gates — when the review backend dies mid-run

Quota exhaustion and auth expiry are normal, not exceptional. The wrapper is
backend-agnostic (stdin in, `VERDICT:` line out), so any capable CLI can stand in:

```bash
# Fallback: Claude as reviewer (weaker independence, far better than no gate)
export CODEX_REVIEW_CMD='claude -p'           # or: claude -p --model opus
```

Hard-learned rules for running on a fallback (see also
`autonomous-best-practices.md` §10):

1. **Pin, don't default.** A soft `${CODEX_REVIEW_CMD:-fallback}` loses to a stale
   `export` in the user's shell profile — runs flap between backends. If the primary is
   known-dead until a date, hard-pin the fallback in the loop driver and ignore the
   inherited variable until then.
2. **Echo the active gate at startup** (`Review gate: …` as the first log line) so a
   wrong backend is visible immediately.
3. **Log the switch both ways** in `docs/decisions.md`: when you adopt the fallback
   (with the restore date) and when you restore the primary.
4. Never disable the gate because the preferred backend is down.
