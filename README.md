# claude-fully-autonomous-template

A **test bench for running Claude Code fully autonomously**: a worker implements a spec task by
task, an independent model reviews every change adversarially before it can be committed, the
safety hooks fail closed even under `--dangerously-skip-permissions`, and a supervisor decides
what gets escalated to a human. You bring a sharp spec; the agent builds it overnight.

## What it is, and what it is not

- **It is** the harness I use on my own projects to find out what an unattended coding agent
  does when nobody is watching, and to write the rules down when the answer is wrong.
- **It is not** a product, and it has never run on a client's code. I use AI tools daily in
  production code at work. This harness is a separate thing, run only on projects I own, because
  that is where I can afford to let something run unattended overnight.
- **What it has built:** three published games, each a repo on its own with its escalations and
  decisions intact. [Bunny's Math Quest](https://github.com/torbenboeck/bunnys-math-quest),
  [Bunny's Word Quest](https://github.com/torbenboeck/bunnys-word-quest) and
  [Time Tiles](https://github.com/torbenboeck/time-tiles). The games are what the harness
  produced; their quality is a data point about the harness.

## Where to start reading

- **[`docs/design-decisions.md`](docs/design-decisions.md)**: every numbered decision, with what
  was chosen, why, and what it costs. The list grows, so this README does not state how many
  there are; `bash scripts/decisions-toc.sh` prints the current table of contents.
- **[`docs/failure-modes.md`](docs/failure-modes.md)**: three things that went wrong on real
  runs, what the harness did, and which decision came out of each. If you read one file, read
  this one.
- **[`docs/autonomous-best-practices.md`](docs/autonomous-best-practices.md)**: the playbook
  behind the decisions.

## Background

It supersedes and absorbs the earlier `claude-automation-template` (interview bootstrap,
GitHub opt-in) and `claude-fully-autonomous-template-for-games` (the game track) — see
"One template, three former templates" below. Few guardrails on *what* the agent may do
inside the repo, strong guarantees that it **cannot escape the repo or do damage**. You
bring a sharp spec; the agent builds it with little or no human-in-the-loop.

> Worked example: a small card game (*War / Krig*) was an early build on this harness — a
> complete, one-shottable `spec/`. The harness itself is **game-agnostic** (see below); that's
> just one illustration.

### The optional game track — any game, any engine

Pick `game` in the `/init-project` interview (or keep the game docs in a manual setup)
and the template becomes a **generic, genre-neutral game generator**: 2D or 3D, kids'
educational titles (e.g. *Bunny's Math Quest*) through to Steam/AAA-aspiring projects.
Nothing here is tied to a single look or engine. Three game-specific reads:

- **`docs/engine-selection.md`** — which engine shines for which game type, filtered by the
  one rule that matters for autonomy: *can a Ralph loop verify it headlessly?*
- **`docs/asset-pipeline.md`** — the 2D + 3D asset pipeline. Art direction lives in
  `art/style.md` (from your spec), the manifest in `art/assets.json`, generation is
  provider-pluggable (OpenAI Images default), and `scripts/validate-assets.mjs` is a hard
  PASS/FAIL gate.
- **`docs/worked-example.md`** — the whole spec → assets → engine → verify flow on one
  small game.

## The model in one picture

```
  ┌─ ONE-TIME, human-in-the-loop ──────────────────────────────┐
  │  interview → resolve every ambiguity → write the spec      │
  │  spec/  +  CLAUDE.md  +  plan.md  +  tasks.md  +  verification.md │
  └───────────────────────────┬────────────────────────────────┘
                              ▼
  ┌─ AUTONOMOUS, little/no human-in-the-loop ──────────────────┐
  │  run-supervised.sh  worker loops the tasks.md queue; Codex  │
  │      gates every task; a SUPERVISOR agent triages blockers  │
  │  watch-progress.sh  live read-only dashboard (2nd terminal) │
  │  policy: up to 5 review cycles · decide trivia (→decisions) │
  │      · defer non-critical (→backlog) · escalate only when   │
  │      genuinely stuck AND consequential                      │
  │  safety: in-repo PreToolUse hooks (fail-closed) + local git │
  └────────────────────────────────────────────────────────────┘
```

Low-interruption by design: the loop runs **up to 5 fix+re-review cycles** per task,
**decides** trivial/under-determined calls itself (logged to `docs/decisions.md`),
**defers** non-critical dead-ends to `docs/backlog.md` and keeps going, and only
**escalates** to you (`## NEEDS-HUMAN` in `docs/escalations.md`, with a terminal bell)
when it is genuinely blocked *and* the call is consequential/irreversible. Critical
correctness/safety is never deferred. See `docs/autonomous-best-practices.md` §8–9.

## Why "fully autonomous" needs more than permission rules

Autonomy means `claude --dangerously-skip-permissions`. Under that flag, the
`deny`/`ask` rules in `.claude/settings.json` are **bypassed** — only **PreToolUse
hooks** still fire. So this template ships its **own hooks** (`.claude/hooks/`) that
fail-closed and block destructive/exfiltrating/repo-escaping actions. They travel with
the repo (no global `~/.claude/` required). Prove they're live with
`bash scripts/smoke-perms.sh` before any unattended run. (See
`docs/autonomous-best-practices.md` and `docs/ralph-loop.md`.)

## Quick start

Two ways in:

- **A. Interview (recommended):** open the fresh copy in Claude Code and run
  `/init-project`. It asks ~10 questions (name, **app or game**, runtime, tests,
  **GitHub or local-only**, Ralph, forbidden patterns, goal) and renders
  `CLAUDE.md`/`plan.md`/`tasks.md`/`verification.md`/`README.md` deterministically via
  `scripts/render-init.ps1`, then cleans the scaffolding away.
- **B. Manual (copy-and-go):** fill the EDIT-ME blocks yourself, as below.

```bash
# 1. Copy this template into a new project folder (or start your spec here).
#    Fill in the project specifics from templates/:
#      CLAUDE.md  plan.md  tasks.md  verification.md  (+ your spec/ )

# 2. Initialise LOCAL git (rollback net; no remote — the hooks block pushes.
#    GitHub hosting is an explicit /init-project opt-in — see docs/github-setup.md).
git init && git add -A && git commit -m "chore: bootstrap from fully-autonomous-template"

# 3. Wire your Codex reviewer (see docs/codex-review-setup.md):
export CODEX_REVIEW_CMD='codex exec --sandbox read-only -'   # adjust to your Codex CLI

# 4. SAFETY GATE — confirm the hooks block dangerous calls:
bash scripts/smoke-perms.sh

# 5a. HANDS-OFF (recommended): run the supervised loop in one terminal …
bash scripts/run-supervised.sh
#     … and watch what it's doing in a SECOND terminal:
bash scripts/watch-progress.sh

# 5b. Or drive it interactively in Claude Code:
#      /plan        refine plan.md + tasks.md
#      /ship <task> implement → Codex review → local commit  (single task, gated)
#      /ralph       autonomous batch over tasks.md (run in a separate terminal)
#      /verify      run acceptance criteria; writes DONE when all green
#      /status      progress snapshot
#      /deploy minor  build a runnable deploy/latest/ folder
```

## Running it hands-off & watching progress

```bash
# Terminal 1 — the autonomous build (worker + review gate + supervisor):
export CODEX_REVIEW_CMD='codex exec --sandbox read-only -'   # primary reviewer
#   Optional knobs (defaults shown):
#     REVIEW_FALLBACK_CMD='claude -p'   stands in ONLY when the primary returns no verdict
#                                       at all (missing/auth/quota) — never on a FAIL
#     RALPH_MODEL=sonnet                worker: mechanical task execution
#     SUPERVISOR_MODEL=opus             arbiter: escalation triage, where depth pays
#     SECURITY_SCAN_STRICT=1            (default in the loop drivers) an unavailable scanner
#                                       fails instead of skipping; the loop will not start
#                                       without a secret scanner. 0 = knowingly unscanned
#     RALPH_CLAUDE_FLAGS='--strict-mcp-config'   keep profile-level MCP servers out of the run
#     CLAUDE_CONFIG_DIR                 unset = your default profile (~/.claude)
bash scripts/run-supervised.sh        # or `bash scripts/ralph.sh` for worker-only (no supervisor)

# Terminal 2 — live, read-only dashboard: tasks done/remaining, next task,
# DONE status, open escalations, recent commits, and the latest log tail:
bash scripts/watch-progress.sh        # refreshes every 5s; Ctrl-C to exit
```

Other ways to follow along (all read-only, safe while the loop runs):
`tail -f logs/*.log` · `git log --oneline` (one commit per task) · `/status` in Claude Code.
The supervised runner logs everything to `logs/`, so you can read/copy from there without touching the
run. **Pause** by pressing Ctrl-C at a task boundary (state lives in files+git, so resuming
with `run-supervised.sh` continues where it left off). Don't run `git`/edit tracked files
while an iteration is live — do that only when paused.

### The audit trail (review these at the end)
- `docs/decisions.md` — calls the agent made itself (trivia, tooling artifacts).
- `docs/backlog.md` — non-critical items it deliberately deferred to keep moving.
- `docs/escalations.md` — what it sent to you (`## NEEDS-HUMAN`). Open entries only.
- `docs/escalations-resolved.md` — every escalation that was raised and then closed. This is
  the one that shows how rarely the loop needed you.
- `docs/reviews/<timestamp>.md` — every Codex verdict, for traceability.

## What's in here

```
.claude/
  settings.json            # STRICT sandbox deny/ask + PreToolUse hook wiring
  hooks/                   # fail-closed safety net (fires under --dangerously-skip-permissions)
    _lib.sh                #   shared helpers
    pre_tool_bash.sh       #   blocks destructive/exfil/escape Bash
    pre_tool_write.sh      #   blocks secret/.git/out-of-repo writes
  commands/
    ship.md                # implement → Codex review on codebase → LOCAL commit
    deploy.md              # build → runnable deploy/<version>/ folder (no PR)
    ralph.md               # start the autonomous loop (with a safety gate)
    verify.md              # run acceptance table; write the DONE exit signal
    plan.md                # create/refine plan.md + tasks.md
    status.md              # progress snapshot (tasks + verification + git)
  commands/ (cont.)
    init-project.md        # interview → deterministic render (the recommended way in)
scripts/
  run-supervised.sh        # HANDS-OFF runner: worker loop + Codex gate + supervisor triage
  watch-progress.sh        # live read-only dashboard of what the loop is doing
  ralph.sh / ralph.ps1     # Ralph drivers (fresh context per iteration; resilient + escalation halt)
  codex-review.sh          # adversarial review wrapper (tracked diff + untracked files; auto-fallback)
  personal-paths.mjs       # redacts user-profile paths from a review log before it is published
  security-scan.sh         # secret / SAST / SCA gate (backend-agnostic, like codex-review.sh)
  smoke-perms.sh / .ps1    # prove the hooks fail-closed before unattended runs
  gen-image.mjs / .sh/.ps1 # generic asset generator: manifest-driven, provider-pluggable (2D+3D)
  validate-assets.mjs      # executable PASS/FAIL gate for generated assets
  render-init.ps1          # deterministic template renderer behind /init-project
  new-from-template.ps1    # stamp a fresh project folder from this template
  test-template.ps1        # self-test for the render pipeline
  setup-github.ps1         # OPT-IN GitHub wiring (gh repo create + push; no PAT, no MCP)
docs/
  autonomous-best-practices.md   # the playbook, with sources + field lessons (§10)
  spec-driven-development.md      # how to write a one-shottable spec
  engine-selection.md             # GAME TRACK: pick an engine a Ralph loop can verify headlessly
  asset-pipeline.md               # GAME TRACK: the generic 2D+3D art pipeline + validation gate
  worked-example.md               # GAME TRACK: end-to-end spec → assets → engine → verify
  codex-review-setup.md           # wiring + VERDICT contract + fallback-gate playbook
  github-setup.md                 # OPT-IN: GitHub wiring via gh (default is local-only)
  security-scanning.md            # secrets/SAST/SCA: what runs where, and how to wire it
  interview-questions.md          # canonical /init-project question list
  ship-deploy-workflow.md         # /ship + /deploy mechanics
  ralph-loop.md                   # the loop, and the safety story in detail
  design-decisions.md             # why this template is the way it is
  decisions.md / backlog.md / escalations.md / escalations-resolved.md
                                  # the run's audit trail (created during a run)
.githooks/
  pre-commit               # secret scan before anything enters git history (core.hooksPath)
templates/                 # starters: CLAUDE.md, README, plan, tasks, verification, runtimes/*, art/*
examples/blender/          # GAME TRACK: scripted-3D example (Blender → .glb, headless)
AGENTS.md                  # guidance the reviewer reads when reviewing this repo
BOOTSTRAP.md               # what Claude reads first on a fresh copy
CLAUDE.md                  # the operating contract (rendered by /init-project, or edit EDIT-ME)
```

## One template, three former templates

This repo is the **authoritative consolidation** of three earlier templates:

| Absorbed | What it contributed |
|---|---|
| `claude-automation-template` | the `/init-project` interview + deterministic renderer, GitHub setup (now **opt-in**, `gh`-only), CI scaffolding |
| `claude-fully-autonomous-template-for-games` | the game track: engine selection, 2D+3D asset pipeline, `validate-assets` gate, godot runtime, Blender example |
| (this repo's own core) | local-only Ralph + supervisor loop, in-repo fail-closed hooks, adversarial review on the codebase |

Defaults: **local-only git** (GitHub by interview opt-in), **app** kind (game track by
interview opt-in), review **on the codebase** with local commit on PASS.

## Reading order

1. `docs/autonomous-best-practices.md` — the philosophy + sources + field lessons.
2. `docs/spec-driven-development.md` — write a spec the agent can one-shot.
3. `CLAUDE.md` — the operating contract for the agent.
4. `docs/ralph-loop.md` + `docs/ship-deploy-workflow.md` + `docs/codex-review-setup.md`.
5. `docs/design-decisions.md` — the rationale.

## Requirements

- `claude` CLI on PATH; an Anthropic API key in the environment.
- An adversarial review tool reachable via `CODEX_REVIEW_CMD` (read-only); see
  `docs/codex-review-setup.md`. If it is down or out of credits the gate automatically
  stands in with `REVIEW_FALLBACK_CMD` (default `claude -p`) — it is never skipped.
- A secret scanner (`SECRET_SCAN_CMD`), or Docker Desktop for the built-in defaults — the
  loop drivers refuse to start without one unless you set `SECURITY_SCAN_STRICT=0`. SAST/SCA
  scanners are recommended; see `docs/security-scanning.md`.
- Once per clone: `bash scripts/security-scan.sh --install-hook`. It points git at
  `.githooks/` (secret scan + review receipt on every commit); `scripts/smoke-perms.sh`
  fails until it has been run.
- `node` on PATH: the safety hooks parse their payload with it and the review script uses it
  for path containment and log redaction. Both fail closed without it.
- `bash` available (Git Bash/WSL on Windows) for the hooks and scripts; `pwsh` for the
  interview renderer.
- (Recommended) run unsupervised loops inside a container/VM for full isolation.

## License

MIT, see [`LICENSE`](LICENSE).
