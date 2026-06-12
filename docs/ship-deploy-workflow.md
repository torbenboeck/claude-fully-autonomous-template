# Ship / Deploy workflow (review on the codebase, no PR)

Two complementary slash commands drive autonomous change and runnable releases —
no PRs; local-only by default (GitHub-opt-in projects may push, never force-push).

## Quick reference

| Command | Purpose | Commits? | Codex gate? | When |
|---|---|---|---|---|
| `/ship <task>` | implement → self-verify green → **Codex review on the codebase** → **local commit** | yes (local, on PASS) | yes | normal feature/bugfix work |
| `/deploy <bump>` | bump version → rebuild → versioned **runnable folder** under `deploy/<version>/` | optional local | no | cutting a release after features land |

`/ship` is the autonomous reviewer-gated committer. `/deploy` is the mechanical
release-folder builder. Full mechanics live in `.claude/commands/ship.md` and
`.claude/commands/deploy.md`.

## How this differs from a GitHub flow

- **No PRs.** The adversarial review runs against the **working tree / local diff**
  (`scripts/codex-review.sh`), not a pull request. See `codex-review-setup.md` /
  `codex-review-setup.md`.
- **No PR.** PASS → a **local commit** on `main`. On local-only projects the safety
  hook blocks `git push` and adding a remote (GitHub-opt-in projects may push).
  Rollback is `git revert <sha>` or `git restore`.
- **Deploy = a folder, not a release PR.** `/deploy` produces `deploy/<version>/`
  and re-points `deploy/latest/` (prefer a plain copy over a junction/symlink). Open
  `deploy/latest/index.html` or serve it.

## Hard rules (apply to both)

1. **Suite must be green** before Codex review (`/ship`) or before building the
   deploy artifact (`/deploy`). Never bypass.
2. **Respect the hosting invariant in CLAUDE.md** — local-only projects never push or
   add a remote; GitHub-opt-in projects may push but never force-push or rewrite history.
3. **Codex is read-only** — it reviews, it never edits.
4. **Up to 5 fix+re-review cycles** per task; decide trivial/aesthetic calls (log `docs/decisions.md`), defer non-critical dead-ends (`docs/backlog.md`) and continue, escalate only when stuck AND consequential.
5. **Spec/design questions** raised during review → follow the Clarification & escalation
   policy in `CLAUDE.md`: prefer a logged `[PROVISIONAL]` decision and continue; pause for
   the human only on product/values calls that are costly to reverse.
6. **User-input contradictions** across turns → surface and ask which supersedes.
7. **Invariant formulation** → prefer positive ("a route exists with property P") over
   negative ("remove X → still solvable").
8. **Explicit paths only** if you commit `deploy/` — never `git add -A`.

## Lessons baked in (from the gated template this evolved from)

- **New-bug-resets-cycle:** a re-review that FAILs on a *different* issue is a fresh
  cycle, not another round on the same problem. The overall cap stays 5 cycles per task.
- **Spec/design conflicts:** if code and spec conflict, the spec wins — fix the code. If
  the spec is silent or ambiguous, make a logged provisional call (see `CLAUDE.md`) rather
  than burning cycles or halting.
- **User contradictions are the #1 long-loop failure mode:** surface "earlier you said
  X, now Y — which wins?" rather than silently merging.
- **Invariant formulation determines reviewer behaviour:** strict reviewers read the
  weakest negative form; write positive invariants.
- **Symlink hazard (deploy):** if `deploy/latest` is a junction/symlink, ensure it's not
  staged as mode `120000`. Prefer a plain copy to avoid the hazard entirely.

## How `/ship` composes with `/ralph`

Both are autonomous; they don't run together. `/ralph` batches a `tasks.md` queue
(one task per fresh-context iteration) — best for many small tasks. `/ship` takes a
single task through the full self-verify + Codex-review + commit cycle — best when you
want adversarial review on that change. Run `/ralph` for the bulk, `/ship` for
review-worthy integration points.

## Disabling

These are inert markdown until you type the slash command. Delete
`.claude/commands/ship.md` / `deploy.md` to remove them; no other cleanup needed.
