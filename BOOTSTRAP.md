# BOOTSTRAP — read this first

You are Claude Code in a project bootstrapped from **claude-fully-autonomous-template**.

This template runs **fully autonomously, local-only by default** (GitHub is an explicit
opt-in), gated by an adversarial **review on the codebase** and protected by **in-repo
fail-closed hooks**.

## Two ways to initialize a fresh copy

1. **Interview (recommended):** run `/init-project`. It interviews the user (name, kind:
   app/game, runtime, tests, hosting, Ralph, forbidden patterns, goal), then renders
   `CLAUDE.md`, `plan.md`, `tasks.md`, `verification.md`, `README.md` deterministically
   via `scripts/render-init.ps1` and cleans up the template scaffolding.
2. **Manual (quick path):** edit the EDIT-ME blocks in `CLAUDE.md` and fill
   `plan.md`/`tasks.md`/`verification.md` from `templates/`. Offer `/plan` to help.

If this looks like a fresh copy (EDIT-ME placeholders present and no
`.claude/state/initialized.json`), tell the user and offer path 1.

## Before any unattended run

Ensure the safety net is live: `bash scripts/smoke-perms.sh` must pass. Under
`--dangerously-skip-permissions` only the PreToolUse hooks protect the repo.

Enable the commit-time secret scan once per clone:
`bash scripts/security-scan.sh --install-hook` (see `docs/security-scanning.md`). Nothing
else in the harness looks for a credential pasted into a source file, and nobody reads the
diff during an unattended run.

## Building a game?

This template includes a **generic, any-game track** (2D or 3D, engine-agnostic). Two
reads before you start: `docs/engine-selection.md` (pick an engine a Ralph loop can verify
headlessly) and `docs/asset-pipeline.md` (style lives in `art/style.md`, assets in
`art/assets.json`, gated by `scripts/validate-assets.mjs`). `docs/worked-example.md` shows
the whole flow end to end.

## The loop

`/plan` → `/ship <task>` or `/ralph` → `/verify` → `/deploy`. State lives in files and
git, not in context. If the spec is unclear or silent: **make a logged provisional
decision and continue** (see the Clarification & escalation policy in `CLAUDE.md`);
escalate only genuine product/values calls that are costly to reverse. Explicit `[OPEN]`
markers are always the user's call.

## Safety reminders

- Local-only by default: never add a remote or push unless the project was initialized
  with `GIT_HOST=github` (then plain push is allowed; force-push never is).
- Stay in the repo: no out-of-repo writes, no secrets, no pipe-to-shell, no `sudo`.
- Never commit red or without an adversarial-review `VERDICT: PASS`. If the primary
  reviewer is unavailable the gate falls back to a stand-in reviewer — it is never skipped,
  and a `VERDICT: FAIL` is never retried against the fallback.
- Never waive or defer a secret-scan finding, and never weaken a scanner to pass.
