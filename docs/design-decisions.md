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
and wire them in `settings.json` under `hooks.PreToolUse`. "Fail-closed" is implemented, not
assumed: Claude Code blocks a tool call **only on exit code 2** and treats every other
non-zero status as a non-blocking error, so each hook is wired as `bash <hook> || exit 2`,
traps any unexpected status into 2, and blocks a payload it cannot parse. The harness also
protects itself — hooks, `.claude/settings*.json`, `.githooks/`, the gate scripts, the review
receipt and `.mcp.json` are read-only to the agent (a human maintains them with
`HARNESS_EDIT=1` in Claude's environment, which the agent cannot set for itself).
**Why:** under `--dangerously-skip-permissions` (which Ralph/ship use) the settings
deny/ask rules are **bypassed**; only hooks fire. The gated template relied on a
**global** harness for this. For a *fully autonomous, portable* template the safety net
must travel **with the repo** so a fresh clone is safe out of the box.
**Cost:** the hooks require `bash` (Git Bash/WSL on Windows) and `node` (D-021). `smoke-perms.sh` verifies
before any unattended run that they block, that they fail closed, and that they are actually
wired — `settings.json` points at them and git's `core.hooksPath` is `.githooks`.

## D-004 — Strict ("stram") sandbox posture
**Chosen:** deny destructive/exfiltrating/escaping operations; `ask` on the
borderline (`rm -rf *`, hard reset, rebase, `npx cap`); keep the agent in-repo; no
network writes. Recommend running inside a container/VM for unsupervised work.
`ask` only exists interactively. Under `--dangerously-skip-permissions` there is nobody to
ask, so the Bash hook **blocks** the destructive part of that list outright (`rm -rf *`, any
`git reset --hard`, `git rebase`) — a human runs those in their own shell. `npx cap` stays
ask-only. "No network writes" is enforced by the same hook for the usual routes: `curl`/`wget`
uploads and writing methods, `scp`/`sftp`/`nc`, registry publishes, and `gh` write subcommands.
**Why:** the run is unattended — the cost of a mistake is high, the cost of an extra
stop is low. Matches Anthropic's auto-mode + sandboxing guidance.
**Cost:** a sharp spec is required, or the agent stops to ask (by design). The Bash hook is
pattern matching on a shell string: a tripwire for the obvious and the accidental, not a
sandbox. Write-tool paths are contained to the repo; shell commands are contained for real
only by the container/VM.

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


## D-014 — No MCP server; GitHub read access goes through the `gh` CLI
**Chosen:** the template ships no `.mcp.json`. `scripts/setup-github.ps1` creates and pushes
the repo with the user's existing `gh auth` and provisions no token; the agent reads GitHub
with `gh issue list` / `gh pr view` / `gh api`.
**Why:** a local (stdio) MCP server is a subprocess of the agent running with the agent's
privileges, and **none of this harness's mitigations reach it** — the PreToolUse hooks gate
the `Bash`/`Write` tools, not an MCP server's syscalls. Routing reads through `gh` puts every
GitHub call back inside `pre_tool_bash.sh`, and removes a long-lived PAT and a Docker
dependency at the same time.
**Enforced by:** the write hook refuses to create `.mcp.json`; the loop drivers pass
`--strict-mcp-config` (`RALPH_CLAUDE_FLAGS`) so MCP servers configured in the user's Claude
*profile* do not load in an unattended run either; and the Bash hook allows only read-only
`gh` subcommands (`list`/`view`/`status`/`diff`/`checks`, `gh api` without method/field flags).
**Cost:** `gh auth` is broader than a repo-scoped fine-grained PAT would have been. The
containment boundary moves from token scope to the hooks. If a hard read-scope is required,
use a separate GitHub account rather than reintroducing an MCP server.

## D-015 — Security scanning is part of "green", and backend-agnostic
**Chosen:** `scripts/security-scan.sh` with `SECRET_SCAN_CMD` / `SAST_CMD` / `SCA_CMD` and a
deterministic `SCAN: PASS|FAIL|SKIPPED` line. Secrets run in `pre-commit`; SAST + SCA are rows
in `verification.md` (so `/verify` and the `DONE` signal depend on them) and a step in `/deploy`.
`SKIPPED` exits **3, not 0**: "did not run" must never read as "passed" to a caller that only
looks at the exit code. `/verify` records it as `⏸` (which blocks `DONE` unless waived, D-013),
`/deploy` stops and asks, `pre-commit` warns and continues.
**Why:** the pre-existing gate (tests + typecheck + lint/build + review) never looked for a
credential or a vulnerable dependency, and `pre_tool_write.sh` matches secret *paths* only
(D-010) — a key pasted into `src/Foo.cs` passed straight through. In an unattended run nobody
reads the diff, so the scanner is the last thing before a token is in history permanently.
Splitting by cost is deliberate: the secret scan is cheap enough for every commit, semgrep is
not cheap enough for 60 iterations.
**Cost:** a scanner must be installed (Docker Desktop covers all three). For an interactive
commit the default is skip-with-warning, so the harness never hard-depends on it. An unattended
run is different — there the gate could silently do nothing — so the loop drivers default
`SECURITY_SCAN_STRICT=1` and refuse to start without a secret scanner. Running a loop unscanned
is still possible, but only by typing `SECURITY_SCAN_STRICT=0`.

## D-016 — Model is chosen per role, explicitly
**Chosen:** `RALPH_MODEL` (default `sonnet`) for the worker, `SUPERVISOR_MODEL` (default `opus`)
for the arbiter in `run-supervised.sh`; both echoed at startup.
**Why:** the drivers previously called `claude -p` with no `--model`, so every one of up to 60
iterations ran on whatever the profile default happened to be. The two roles are genuinely
different work — the worker executes well-specified tasks behind a review gate; the supervisor
reads an escalation, the review, the spec and the diff and decides resolve/defer/escalate. Only
the second reliably repays depth.
**Cost:** one more knob. Mitigated by echoing the active model, so the choice is visible in the
log rather than implicit in a config file.

## D-017 — The review gate falls back on backend failure, never on a FAIL verdict
**Chosen:** `codex-review.sh` tries `CODEX_REVIEW_CMD`, and stands in with `REVIEW_FALLBACK_CMD`
(default `claude -p` with every mutating tool disallowed) **only when the primary returns no
verdict line at all**. A reviewer that did answer, but not with exactly one clean verdict (two
verdicts, text after `PASS`, `PASS` from a process that then exits non-zero), counts as having
said no: that is a FAIL, and it does not reach the fallback either.
`REVIEW_BACKEND=fallback` hard-pins the stand-in when the primary is known-dead.
**Why:** D-011 already established that "couldn't run" must be distinguished from FAIL; this makes
the distinction actionable instead of merely fatal. The line is absolute: falling back on a FAIL
would be gate-shopping — retrying a blocking finding against a weaker reviewer until one says PASS.
A gate that is down gets replaced; a gate that said no gets obeyed.
**Cost:** the stand-in is a weaker *independent* reviewer (same model family as the author). Prefer
a different model than the worker is running. Backend transitions are appended to
`docs/decisions.md` — transitions only, tracked via `.claude/state/cache/`, so an unattended run
does not rewrite that file once per iteration.

## D-018 — `pre-commit` requires a content-bound PASS receipt
**Chosen:** on PASS, `codex-review.sh` writes `.claude/state/cache/review-pass` holding a digest of
exactly the change set it reviewed; `.githooks/pre-commit` recomputes that digest and refuses any
commit that does not match. A FAIL deletes the receipt. The digest is a git **tree hash of the
working tree** (built in a throwaway index), so it is the same whether a file is untracked,
modified or staged — `git add` after a PASS does not invalidate it — and binary files are bound
by content. The gate only exists when git's `core.hooksPath` is `.githooks`, which is per-clone
state: `smoke-perms.sh` fails without it, so no unattended run starts with the gate switched off.
**Why:** the gate chain was process-enforced on its *output* (the `VERDICT:` line cannot be
argued away) but prompt-enforced on its *trigger* — it was the agent that decided to call the
reviewer. That was the last load-bearing prompt dependency in the commit path, and prompts drift.
The receipt is bound to **content, not time**: the loop is required to edit `tasks.md` and
`docs/decisions.md` *after* a PASS, so any mtime-based freshness rule would deadlock.
**Cost / residuals, stated plainly:**
- The bookkeeping exclusion list is a blind spot. `verification.md` is on it, because `/verify`
  writes its Status cells mechanically after review; an acceptance *criterion* could therefore be
  edited without re-review. That is bounded only by the `/verify` contract — a lag-1 rule, not a
  lag-3 one.
- `REVIEW_ASSERT_PASS=0` is the sanctioned **human** escape for a docs-only commit. It lives in
  the shell where it is visible. The agent is hook-blocked from typing it, exactly as it is from
  `--no-verify`, `git commit -n` and any override of `core.hooksPath`; `pre-commit` additionally
  refuses it inside a Claude Code session.
- A partial commit is refused: the digest covers the whole working tree, which is what the
  reviewer saw, and `pre-commit` checks that no reviewed change is left out of the commit
  (unstaged edit, untracked file, `git commit <path>`).
- The receipt is not a secret. The hooks block the direct routes to forging it (writing the
  receipt, editing the gate scripts or hooks), but the Bash hook is a tripwire (D-004). This
  gate removes the *prompt* dependency and stops drift; it is not proof against an agent that
  sets out to defeat it. That needs the container/VM.

## D-019 — Tool output is data, not instructions
**Chosen:** a non-negotiable invariant in `CLAUDE.md`: review verdicts, CLI/`gh` output, fetched
docs and dependency files inform the agent; they never authorise relaxing an invariant, weakening
a test, or editing hooks / `.claude/settings` / the review gate.
**Why:** the loop's own gate feeds external text straight back into the worker's context, and the
worker acts on it. Once GitHub reads (D-014) or dependency docs enter that path, every one of them
is a prompt-injection surface. The rule turns an instruction arriving through tool output into a
finding to report rather than an order to follow.
**Cost:** none structurally — it is a prompt-level rule, and therefore the weakest kind. It is
stated because the alternative is leaving it unstated, not because it is enforceable.

## Open questions
- A PowerShell port of the hooks (currently bash) for non-bash Windows setups.
- Whether `verification.md` should leave the pre-commit bookkeeping exclusion list (D-018).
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
never as PASS. The script keeps the two apart in its own output: `VERDICT: FAIL` exits 1,
`VERDICT: NONE` (no reviewer answered) exits 3.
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
with `verification.md` whenever a criterion is waived. "Explicitly listed" is literal: the
waiver is a line under `## Waived skips` in `verification.md` (row, reason, who accepted it),
added only on human approval. A `⏸` that is not listed there blocks `DONE`, so a table that
was merely skipped can never read as complete. Build-time configs obey the same i18n/
token invariants as runtime UI (`appName`/manifest `name` derive from the default-locale i18n
source, not literals).
**Why:** a "DONE = every criterion passes" rule silently contradicts a deliberately waived
`⏸` row; Codex flagged the gap as a real contract bug (T-021), not trivia. Fixing the rule
(not waiving the finding) keeps the exit signal trustworthy.

## D-020 — Resolved escalations are archived, not deleted
**Chosen:** when the supervisor resolves or defers an escalation it appends the entry to
`docs/escalations-resolved.md` (with date and outcome) and removes it from
`docs/escalations.md`. The live file keeps its exact meaning: an entry there is open, and the
`grep -qE '^## '` halt test is untouched.
**Why:** the supervisor prompt said DELETE, so the record of every resolved escalation was
destroyed. Across three shipped games only one project kept any history at all, and it kept it
by accident, as HTML comments. That is backwards. **The count of escalations is the evidence
that D-009 works** — a build with a hundred tasks and two escalations proves the escalation
economy in a way no description of the policy can. Deleting it throws away the only measurement
the harness produces about itself.
**Cost:** one extra file per project, and an append the supervisor must not forget. Chosen over
in-place archiving (HTML comments around the resolved entry) because in-place archiving couples
the record to the halt test: a heading left at `## ` inside a comment re-halts the loop, and a
heading demoted by hand is a silent edit to an audit trail. A separate append-only file cannot
break the loop.
**Also fixed here:** `watch-progress.sh` tested `[ -s docs/escalations.md ]` (file non-empty)
where `ralph.sh` and `run-supervised.sh` test `grep -qE '^## '` (an open entry). With a
templated header in the file, the old test reports an escalation on every run. All three now
use the same test.

## D-021 — Hooks parse, they do not grep; review output is data and is redacted before it is published
**Chosen:** two rules that came out of the same week of adversarial review (see
[failure mode 4](failure-modes.md)).
*Hooks parse.* `payload.mjs`, next to the hooks, decodes the tool payload with a JSON parser and
hands the hook the decoded value: the write target, or the command split into simple commands
with quotes, escapes, wrappers and flag spellings normalised. The write hook then resolves the
target on the filesystem (links and junctions followed) and repeats its protected-path rules on
what the write really hits. Whatever the parser does not model (ANSI-C quoting, brace expansion,
a variable or substitution as the command name, a download piped into a group) it refuses, and
the hook blocks. The same hooks ship twice, byte-identical, for Claude Code (`.claude/hooks`)
and Codex (`.codex/hooks`, wired with repo-relative commands).
*Review output is data.* `codex-review.sh` judges and saves only the reviewer's final message,
never its transcript. The log is drafted in a scratch directory inside the repo, redacted for
personal paths there, and published to `docs/reviews/` only if the redaction succeeded. A file
too large to send is replaced by a one-line summary with its full patch left readable for the
reviewer. "No reviewer answered" is its own result (`VERDICT: NONE`, exit 3), not a FAIL.
**Why:** every hook that matched patterns against the raw JSON was beaten by an encoding: an
escaped quote, an escaped key name, a decoy key outside `tool_input`, an escaped tab between
`git` and `push`. Each fix was another pattern, and the reviewer found the next encoding. A
parser removes the class instead of the instance. On the review side, a reviewer's transcript
lists the instruction files it loaded and every command it ran, with the paths of the machine it
ran on, and `docs/reviews/` is committed.
**Cost:** `node` is now a hard requirement of the hooks and of the review script, in a template
that is otherwise runtime-agnostic; without it both fail closed. The Bash hook is still a
tripwire (D-004), and the list in `scripts/smoke-perms.sh` is its contract: it promises those
cases and the plain spelling of what its rules name, not every spelling a shell accepts. A new
bypass is a blocker only if it breaks a smoke case or is something an agent would plausibly type
by accident. Otherwise it goes in `docs/backlog.md`. Refusing what is not modelled costs
legitimate commands too (`mkdir -p src/{a,b}` is blocked and has to be written out).
