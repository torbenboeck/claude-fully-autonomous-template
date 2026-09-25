# Autonomous Claude Code — best practices (with sources)

This is the distilled, opinionated playbook the template encodes. It is grounded in
Anthropic's own guidance plus the wider agentic-coding community (notably Geoffrey
Huntley's "Ralph" loop and the spec-driven-development movement). Sources are listed
at the end; key claims are cited inline as `[n]`.

## The core idea

Autonomous coding works when you remove ambiguity **before** the loop starts and put
**backpressure** (tests, types, lint, an adversarial reviewer) **around** the loop so
the agent can't declare success on broken work. State lives in **files and git**, not
in the model's context, so each iteration can start fresh `[5][6]`.

## 1. Specs first, code second (spec-driven development)

- Make the **specification the source of truth**: structured markdown that defines
  requirements, conventions, and constraints before any code is generated `[1][2]`.
- Resolve every ambiguity up front. Mark decisions explicitly. A vague spec makes a
  strict reviewer (and the agent) thrash. (A good `spec/` pairs prose rules with C4 +
  state-machine diagrams, JSON schemas, and an executable rule-oracle — see
  `spec-driven-development.md`.)
- Compress the intended behaviour into **language-agnostic spec docs with testable
  acceptance criteria** — that's exactly what lets the loop know when it's done `[6]`.
- Separate **what** (acceptance criteria in `verification.md`) from **how** (tasks in
  `tasks.md`). Criteria shouldn't change just because tasks do `[1]`.

## 2. Keep CLAUDE.md tight

- An over-specified `CLAUDE.md` causes Claude to **ignore** important rules because
  they're lost in noise. Prune ruthlessly; if Claude already does something right
  without the instruction, delete it or convert it to a **hook** `[3]`.
- Aim for well under ~200 lines; every Ralph iteration re-reads it `[5]`.
- Put the non-negotiable invariants (determinism, module boundaries, "stop and ask"
  triggers) where they're impossible to miss.

## 3. Files + git are the memory (the Ralph loop)

- The Ralph loop calls the agent repeatedly with a fresh context until a file-based
  exit signal appears; **progress accumulates in files and git history, not the
  context window** `[5][6]`.
- Failures get piped back as context — a "contextual pressure cooker" that forces the
  model to confront and fix its own mess `[6]`.
- This template's exit signal: the **last non-empty line of `verification.md` is
  exactly `DONE`** (trivially testable; hard to trigger by accident). See
  `ralph-loop.md`.

## 4. Backpressure: never let the agent grade its own homework

- Gate on the real suite (tests + typecheck + lint/build) **before** any review.
- Then run an **independent adversarial review in a fresh context** — a reviewer that
  sees only the diff and the criteria, not the reasoning that produced the change,
  catches what the author can't `[1]`. This template uses **Codex, read-only,
  directly on the codebase** (no PR needed) with a forced `VERDICT: PASS/FAIL` line.
  See `codex-review-setup.md` and `ship-deploy-workflow.md`.
- Give the loop room to converge: **up to ~5 fix+re-review cycles** per task (one is too
  few — re-reviews routinely surface *new, distinct* findings). Classify findings:
  **critical** (correctness, determinism, security, rules/spec fidelity, data loss,
  invalid a11y markup) are always fixed; **trivial/under-determined** ones the agent
  decides itself (optionally asking the reviewer to pick); genuinely-unsolved
  **non-critical** ones get deferred (see §8). Route by consequence — not "any FAIL
  halts everything." User contradictions are still surfaced, not silently merged.

## 5. Safety for unattended runs (this is the part people get wrong)

- Autonomy means `claude --dangerously-skip-permissions`. Under that flag the
  `settings.json` **deny/ask permission rules are bypassed** — only **PreToolUse
  hooks still fire** `[5]`. So hooks, not permission rules, are your real safety net.
- This template ships **self-contained, fail-closed hooks** (`.claude/hooks/`) that
  block destructive/exfiltrating/repo-escaping commands and writes, and a
  `smoke-perms.sh` to prove they're wired before you start a loop.
- Anthropic's broader guidance points the same way: prefer **sandboxing**
  (filesystem + network isolation) and, for truly unsupervised work, **run in a
  container**; "auto mode" uses a classifier to let routine work proceed while
  blocking scope escalation and hostile-content-driven actions `[4][7][8]`.
- Practical layering for this template: (1) hooks fail-closed in-repo; (2) keep the
  agent in the project directory; (3) **no network writes / no remote** (local git
  only); (4) for maximum isolation, run the whole thing inside a Docker container or
  a disposable VM `[7][8]`.

## 6. Small, verifiable tasks

- A Ralph task should be an **imperative outcome** with a verifiable acceptance line,
  small enough to finish in one iteration. If a single `- [ ]` needs more than one
  iteration, split it `[5]`.
- Determinism helps enormously: when outcomes are a pure function of a seed, tests
  assert exact results and reviews aren't fighting flakiness.

## 7. Invariant formulation

- Prefer the **positive** form ("a path exists with property P") over the **negative**
  ("remove X → still works"). Strict reviewers exploit ambiguity in the negative form;
  the positive form is unambiguous and cheaper to get right up front.

## 8. Escalation economy — spend human attention only on consequential, irreversible calls

The fastest way to destroy an autonomous run's value is to escalate on trivia (an exact
colour shade, copy wording). Tune three channels so the human is the last resort:

- **Decide-and-log:** for low-stakes, spec-under-determined choices, the agent picks a
  reasonable on-spec option (it may let the *reviewer* choose) and records one line in
  `docs/decisions.md`. No human.
- **Defer-and-continue:** for non-critical findings it can't resolve cleanly — but which
  are reversible later without large blast-radius and don't block other work — it writes
  them to `docs/backlog.md` and moves on. The run keeps producing value; you triage the
  backlog later.
- **Escalate (rare):** only when genuinely blocked **and** the decision is hard to
  reverse / high blast-radius, **or** it blocks the remaining tasks too. Make this an
  explicit, hard bar in the loop prompt, or the agent defaults to over-asking.

Critical correctness/safety is never deferred or "decided away" — it's fixed or it
escalates. The goal: spend scarce human attention on the few choices that are both
consequential and irreversible, not on aesthetics. A **supervisor agent** can sit
between worker and human, resolving/deferring most escalations and forwarding only the
genuine `## NEEDS-HUMAN` ones (see `run-supervised.sh`).

### The spec-ambiguity trap (provisional-decision-first)

The subtler value-killer isn't trivia — it's a **spec-interpretation question** the agent
*could* answer but escalates anyway because "the spec is the user's call." Symptom: the agent
finds two spec passages that conflict (or a silent point), *has a clear recommendation*, but
halts the whole run to ask. That's a deferrable clarification masquerading as a blocker.

The rule: **if you can articulate a defensible, spec-consistent default — including a
recommendation between options — make it a logged provisional decision, not an escalation.**

- **Provisional-decide-and-continue:** take the call, record it in `docs/decisions.md` tagged
  `[PROVISIONAL]`/`[REVISIT]` (choice, rationale, rejected alternative, how to reverse), and keep
  going. The human scans `[REVISIT]` later — asynchronously, off the critical path.
- **An upcoming freeze is NOT a reason to halt.** "This choice bakes into the next task's frozen
  artifact" feels urgent, but reversing a *freshly* frozen artifact is cheap — regenerate it.
  Make the provisional call, freeze on it, tag `[REVISIT]`. Only escalate if un-freezing later is
  genuinely expensive (large, widely-depended-on, or externally published).
- **Still escalate** when you truly cannot choose responsibly — the options diverge in
  *user-facing product direction or values*, not a code detail — **and** the choice is costly to
  reverse or blocks everything. Explicit `[OPEN]` spec markers are always in this bucket.

Why this matters: an escalation **stops the loop** (the supervisor halts on an open
`docs/escalations.md` entry). A provisional decision keeps the run producing value and converts a
hard interrupt into a cheap, async review note. Bias hard toward the latter.

## 9. Lessons from a real autonomous run

Hard-won on this template's first full autonomous build (a small game):

- **The reviewer must see new files.** `git diff` omits *untracked* files, and
  scaffolding creates them — so feed the reviewer the tracked diff **plus** untracked
  file contents, or it reports phantom "missing module" failures on code that's there.
- **Hooks check the path, not the payload.** A write-guard that scans the whole tool
  payload for secret tokens false-fires on ordinary source (`e.key`, `import.meta.env`).
  Match secret/`.git` rules against the extracted `file_path` only; keep the
  out-of-repo containment check.
- **Mind shared quotas.** If the review tool and other AI usage (e.g. image generation)
  draw on the **same** account quota, heavy other-usage starves reviews. A quota outage
  yields **neither PASS nor FAIL** — treat "couldn't run the review" as *retry with
  backoff*, not FAIL, and batch heavy other-usage while the loop is paused.
- **Don't block the build on assets.** Go placeholder-first: render from tokens/SVG so
  the product works with zero image files, and let real assets drop in over time (picked
  up via `import.meta.glob`). External generation (ChatGPT/Codex app, or an image API)
  happens out of band — the coding agent/CLI does not make images.
- **Never edit tracked files or run git while a loop iteration is live.** It races the
  worker's commit (index.lock) and pollutes that task's review/commit. Pause at a task
  boundary, commit, resume — state in files+git makes pausing safe.
- **Keep the audit trail.** `docs/decisions.md` (what it decided), `docs/backlog.md`
  (what it deferred), `docs/escalations.md` (what it sent to you), `docs/reviews/` (every
  verdict). Review them together at the end to conclude.
- **Be environment-honest about unbuildable targets.** When acceptance can't be met in
  the run environment (e.g. iOS needs macOS/CocoaPods; Android needs a JDK + SDK), never
  fake a green or commit unverifiable native trees — that's high blast-radius. Split the
  task: ship a **config-only** slice (typechecked config + deps, low blast-radius) now,
  document the native build/verify as a manual step on the proper host, and mark that one
  acceptance row an **explicit waived `⏸`**. Reorder the queue so environment-independent
  deliverables (the runnable web folder) ship first — they don't depend on the blocked one.
- **The exit signal and the acceptance table must agree.** A "DONE = every criterion
  passes" rule silently contradicts a deliberately waived `⏸` row — Codex flagged this as
  a real contract bug, not trivia. Define DONE as the `/verify` skill does: **0 failures +
  every criterion ✅ _or_ an explicitly-listed acceptable skip.** Keep the exit-rule prose
  and the table mutually consistent whenever you waive a criterion.
- **Invariants extend to build-time configs, not just runtime UI.** The i18n/no-hard-coded
  -strings and theme-token rules apply to `capacitor.config.ts` `appName`, the PWA manifest
  `name`/colours, etc. Derive them from the same i18n/token sources (default-locale) at
  generation time — the install label is one fixed value, but it's still sourced, not literal.
- **Point-in-time excerpt cells go stale, and that's fine.** `verification.md`'s "Last
  output" excerpts are snapshots (test count drifted 231 → 239 as later tasks added tests).
  Don't re-run a full `/verify` just to refresh excerpts — it re-prompts already-adjudicated
  manual criteria. Trust the executable `Check` command, not the cached excerpt.

## 10. Field lessons from the bunnys-*-quest builds (2026)

Hard-won across three real autonomous game builds (math, word, history) run on this
harness family. Each of these cost hours to learn; read them before your first long run.

### Review-gate resilience — the gate WILL die mid-run

The adversarial review backend (Codex quota, API credits, CLI auth) is the most fragile
external dependency in the loop. Lessons:

- **Make the gate backend-agnostic.** `scripts/codex-review.sh` pipes prompt+diff via
  stdin and parses the final `VERDICT:` line — any CLI that reads stdin and prints a
  verdict can serve (`codex exec`, `claude -p`, …). Never hardcode the backend in more
  than one place.
- **A soft default loses to a stale profile export.** If a fallback gate matters, *pin*
  it in the loop driver (ignore the inherited env var) and **echo the active gate at
  startup** so a wrong gate is visible in the first log line. Restore the strict
  `: "${CODEX_REVIEW_CMD:?…}"` guard when the primary backend returns, and log the
  change in `docs/decisions.md` both times.
- **Reviewer independence degrades gracefully.** Claude reviewing Claude is weaker than
  a second vendor, but a different/stronger model in a fresh context is far better than
  no gate. Never skip the gate because the preferred backend is down.

### Runtime probes beat a reviewer's diagnosis

When an external review's *root cause* contradicts what the running code does, verify
against the live build before implementing the fix. One visual bug ("the sprite splits in
two") survived **two** plausible-sounding fixes because neither was probed against the real
rendered pixels; the actual cause (non-integer sprite-sheet tiling drifting the crop
window) was only found by a per-frame pixel probe. Rule: **don't stop at the first
plausible fix — prove the symptom is gone with a runtime probe**, and when a reviewer
prescribes a refactor, validate its premise first.

### i18n discipline: structural sync is testable, semantic sync is on you

Keep one dict file per locale as source of truth, mirror them into the build, and enforce
**identical key sets** with a unit test. But remember the sync test only proves structure:
a key with three placeholder strings passes and is still not done. Any user-facing string
change touches **all locales in the same commit**.

### Decision-log hygiene

`docs/decisions.md` is append-only with sequential IDs (`DEC-NNN`). Two real failure
modes: (a) an agent saw a *truncated* copy of the file and restarted numbering, producing
duplicate IDs; (b) a mid-file splice clobbered an entry header. Therefore: **append at the
end only, never renumber existing entries, and verify the file tail after writing** (the
last entry must be yours and intact). If duplicate IDs ever ship, document the collision
instead of renumbering — existing cross-references win.

### Git plumbing self-heals — but only when the loop is paused

Long unattended runs accumulate git-cache corruption that looks scary and isn't:
`error: improper chunk offset(s)` (stale `commit-graph` / `multi-pack-index`), orphaned
`.git/*.lock` files after crashed processes, phantom object-directory cache entries.
Cure: **with the loop stopped**, `rm -f .git/objects/info/commit-graph
.git/objects/pack/multi-pack-index .git/*.lock`. Never run cache surgery while the worker
is mid-commit.

### Two writers, one working tree — don't

If a support session (e.g. a Cowork/desktop agent) assists a loop running on the host,
they may see **different views of the same files** with sync lag, and offset-based writes
through a stale view can splice/truncate files — which then get *committed*. Rules:
(a) never write tracked files while the loop runs — triage docs only; (b) write through
the side that runs `git`, and verify the file tail before any commit; (c) when views
disagree, the side that executes the code is the truth; (d) after any cross-environment
write, re-read the file end-to-end before trusting it.

## Checklist before an unattended run

- [ ] Spec resolved, acceptance criteria in `verification.md` are executable where possible.
- [ ] `CLAUDE.md` is tight and states the invariants + "stop and ask" triggers.
- [ ] `tasks.md` has small, verifiable, imperative tasks.
- [ ] `bash scripts/smoke-perms.sh` passes (hooks fail-closed).
- [ ] Secret scan wired into the commit path (`bash scripts/security-scan.sh --install-hook`); `SECURITY_SCAN_STRICT=1` so an unavailable scanner fails instead of silently skipping.
- [ ] Model per role set deliberately (`RALPH_MODEL` for the worker, `SUPERVISOR_MODEL` for the arbiter) — not left on whatever the profile default happens to be.
- [ ] Codex reviewer configured (`CODEX_REVIEW_CMD`) — `codex-review-setup.md`.
- [ ] Local git initialised (rollback via `git revert`); no remote.
- [ ] `docs/decisions.md` + `docs/backlog.md` exist (decide-and-log + defer channels) so the loop doesn't over-escalate.
- [ ] Escalation bar set high in the loop prompt (consequential **and** irreversible, or blocks other tasks).
- [ ] Exit signal (`DONE`) definition matches the acceptance table — explicitly allows any waived `⏸` rows.
- [ ] Tasks whose acceptance may be unbuildable in this environment have a config-only fallback + a documented manual native step.
- [ ] (Recommended) running inside a container / disposable VM for unsupervised work.

## Sources

1. Augment Code — *Claude Code for Spec-Driven Development: Capabilities and Limits.* https://www.augmentcode.com/guides/claude-code-spec-driven-development
2. The AI Agent Factory — *Spec-Driven Development with Claude Code.* https://agentfactory.panaversity.org/docs/General-Agents-Foundations/spec-driven-development
3. Builder.io — *50 Claude Code Tips and Best Practices.* https://www.builder.io/blog/claude-code-tips-best-practices
4. Anthropic — *How we built Claude Code auto mode: a safer way to skip permissions.* https://www.anthropic.com/engineering/claude-code-auto-mode
5. Anthropic — *Best practices for Claude Code* (docs). https://code.claude.com/docs/en/best-practices
6. ZeroSync — *The Ralph Loop: Long-Running AI Agents* (Geoffrey Huntley's technique, deep dive). https://www.zerosync.co/blog/ralph-loop-technical-deep-dive · Huntley origin: https://ralph-wiggum.ai/
7. Anthropic — *Making Claude Code more secure and autonomous with sandboxing.* https://www.anthropic.com/engineering/claude-code-sandboxing
8. General Analysis — *Anthropic Claude Code Security Best Practices: Permissions, Hooks, MCP, Sandboxing, CI/CD.* https://generalanalysis.com/guides/anthropic-claude-code-security-best-practices
