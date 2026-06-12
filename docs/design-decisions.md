# Design decisions — claude-fully-autonomous-template

Why this template is the way it is. In 2026 it absorbed the gated
`claude-automation-template` (interview bootstrap, GitHub opt-in) and the games variant
(game track). The north star is unchanged: **maximum autonomy, minimum blast radius —
local-only by default, GitHub by explicit opt-in.**

## D-001 — Local git only by default; GitHub as interview opt-in
**Chosen:** the default flow is local. Reviews run on the codebase, `/ship` commits
locally, `/deploy` writes a runnable folder. No remote, no PRs by default; `/init-project`
can opt a project into GitHub (plain push allowed, force-push never; CI scaffolded when
tests warrant it).
**Why:** the project owner wants to start without GitHub and let the agent work
freely but safely in one directory. Local git still gives the two things that matter
— a **diff for the reviewer** and **per-task commits for rollback** (`git revert`).
**Cost:** no cloud CI as a second gate; mitigated by the local suite + Codex gate.

## D-002 — Codex adversarial review on the codebase, not on PRs
**Chosen:** `scripts/codex-review.sh` captures the working-tree/local diff, sends it to
a read-only Codex reviewer, and enforces a deterministic `VERDICT: PASS/FAIL`. `/ship`
gates the local commit on PASS.
**Why:** the valuable part of PR review is an **independent reviewer in a fresh
context**; you get that from the local diff without a remote. Keeps the no-GitHub
constraint while preserving adversarial backpressure.
**Cost:** you must wire `CODEX_REVIEW_CMD` to your Codex tool (see
`codex-review-setup.md`).

## D-003 — Self-contained, fail-closed hooks (not a global ~/.claude harness)
**Chosen:** ship `.claude/hooks/{_lib,pre_tool_bash,pre_tool_write}.sh` inside the repo
and wire them in `settings.json` under `hooks.PreToolUse`.
**Why:** under `--dangerously-skip-permissions` (which Ralph/ship use) the settings
deny/ask rules are **bypassed**; only hooks fire. The gated template relied on a
**global** harness for this. For a *fully autonomous, portable* template the safety net
must travel **with the repo** so a fresh clone is safe out of the box.
**Cost:** the hooks require `bash` (Git Bash/WSL on Windows). `smoke-perms.sh` verifies
they're wired before any unattended run.

## D-004 — Strict ("stram") sandbox posture
**Chosen:** deny destructive/exfiltrating/escaping operations; `ask` on the
borderline (`rm -rf *`, hard reset, rebase, `npx cap`); keep the agent in-repo; no
network writes. Recommend running inside a container/VM for unsupervised work.
**Why:** the run is unattended — the cost of a mistake is high, the cost of an extra
stop is low. Matches Anthropic's auto-mode + sandboxing guidance.
**Cost:** a sharp spec is required, or the agent stops to ask (by design).

## D-005 — Copy-and-go AND interview-and-render (superseded 2026-06-12)
**Originally chosen:** copy-and-go only; the interview machinery was removed.
**Superseded by the consolidation:** `/init-project` + `render-init.ps1` are back as the
**recommended** path, with copy-and-go (EDIT-ME blocks) retained as the quick manual path.
The interview now renders the same provisional-decision-first operating contract used
everywhere in this template, and the renderer deletes the scaffolding from the rendered
project, so "scaffolding noise" no longer leaks into fresh agent sessions.
**Cost:** two onboarding paths to keep coherent; mitigated by `scripts/test-template.ps1`
(template self-test) and this decision log.

## D-006 — `/deploy` produces a runnable folder, not a release PR
**Chosen:** `/deploy <bump>` bumps the version, builds (tests gate the build), and
writes `deploy/<version>/` + `deploy/latest/` (prefer a plain copy). No PR.
**Why:** the owner's primary target is "a folder I can run from". A plain copy avoids
the Windows junction/symlink-staged-as-`120000` hazard entirely.
**Cost:** larger repo if `deploy/` is committed; stage explicit paths only.

## D-007 — `verification.md` last-line `DONE` is the loop exit signal (kept)
Unchanged from the gated template: trivially testable, self-documenting, hard to trip by
accident (`/verify` removes stale DONE before re-evaluating).

## D-008 — Determinism is a first-class spec requirement (encouraged)
**Chosen:** the template's docs push for pure, seed-driven cores wherever feasible.
**Why:** deterministic systems let acceptance criteria assert **exact** outcomes and
keep adversarial reviews free of flakiness (e.g. a seed-driven game engine verified by a BFS oracle).

## Inherited, unchanged
Ralph mechanics (`ralph-loop.md`), `/verify` schema, `/plan` and `/status`, the
"escalate on spec/design questions and user contradictions" rules, and positive
invariant formulation — all carried over from the gated template's hard-won lessons.

## Open questions
- A PowerShell port of the hooks (currently bash) for non-bash Windows setups.
- An optional one-command container runner for fully isolated unattended runs.

## D-009 — Escalation economy: 5 cycles, decide-and-log, defer-to-backlog, narrow escalation
**Chosen:** the worker runs up to ~5 fix+re-review cycles; decides trivial/under-determined
calls itself (logged to `docs/decisions.md`); defers non-critical dead-ends to
`docs/backlog.md` and continues; escalates to the human (`## NEEDS-HUMAN`) only when
genuinely blocked AND consequential/irreversible, or when it blocks other tasks.
**Why:** the first real run escalated on trivia (a colour shade) and stopped after a single
cycle — both destroy hands-off value. One cycle is too few (re-reviews surface new distinct
findings); aesthetic/under-determined choices are not the user's to adjudicate every time;
non-critical dead-ends shouldn't halt a long run. Critical correctness/safety is still never
deferred. Encoded in `run-supervised.sh` (worker + supervisor prompts), `/ship`, `CLAUDE.md`.

## D-010 — Safety hooks match the file_path, not the payload content
**Chosen:** `pre_tool_write.sh` extracts the `file_path` and matches secret/`.git` rules
against the path only (plus out-of-repo containment).
**Why:** scanning the whole tool payload (path + content) for secret tokens false-fired on
ordinary source — `e.key`, `import.meta.env` tripped the `.key`/`.env` patterns and blocked
legitimate writes mid-run. Path-only matching keeps the secret-file and repo-escape
protections while removing the content false positives.

## D-011 — Review must include untracked files; transient review outages are retried, not FAIL
**Chosen:** `codex-review.sh` sends the tracked diff **plus** the contents of untracked files;
a review that cannot return a verdict (e.g. shared-quota outage) is treated as retry/escalate,
never as PASS.
**Why:** `git diff` omits new files, so reviews of scaffolding falsely reported "missing
module." And the review tool can share an account quota with other AI usage (image
generation), so "couldn't run" must be distinguished from FAIL.

## D-012 — Unbuildable-in-environment targets: config-only slice + waived `⏸`, never faked green
**Chosen:** when a task's acceptance cannot be honestly verified in the run environment
(e.g. a mobile build where iOS needs macOS/Xcode/CocoaPods, Android needs a JDK + SDK, and the host was Windows
with none), split it — ship a typechecked **config-only** slice (deps + `capacitor.config.ts`)
now, document the native build/sync as a manual step on the proper host, mark that one
acceptance row an explicit waived `⏸`, and reorder the queue so environment-independent
deliverables (the runnable web folder, T-019/T-021) ship first.
**Why:** committing unbuilt/unverified `android/`+`ios/` native trees is high blast-radius and
violates "never proceed red / report outcomes faithfully." The config-only slice is reversible
and low-risk, and unblocks the primary v1 artifact without waiting on a native toolchain. This
was the one human escalation of the run (decision A+B).

## D-013 — The `DONE` exit rule must explicitly permit the table's waived skips
**Chosen:** define the loop exit signal as the `/verify` skill does — **0 failures + every
criterion ✅ _or_ an explicitly-listed acceptable skip (`⏸`)** — and keep that prose in sync
with `verification.md` whenever a criterion is waived. Build-time configs obey the same i18n/
token invariants as runtime UI (`appName`/manifest `name` derive from the default-locale i18n
source, not literals).
**Why:** a "DONE = every criterion passes" rule silently contradicts a deliberately waived
`⏸` row; Codex flagged the gap as a real contract bug (T-021), not trivia. Fixing the rule
(not waiving the finding) keeps the exit signal trustworthy.
