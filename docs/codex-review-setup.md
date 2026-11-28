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


## The PASS receipt — making the trigger as strong as the verdict

The `VERDICT:` line is process-enforced: a script greps it, and the agent cannot argue it
away. The *trigger* used to be prompt-enforced — `/ship` and the loop prompt told the agent
to run the review, and nothing structurally stopped a commit without one. That was the last
load-bearing prompt dependency in the commit path.

On PASS, `codex-review.sh` now writes `.claude/state/cache/review-pass`:

```
<digest of the reviewed change set>
docs/reviews/<timestamp>.md
```

`.githooks/pre-commit` recomputes that digest and refuses a commit that does not match.
A FAIL deletes the receipt, so a stale PASS from an earlier round can never wave a later,
worse change through.

The digest is a **git tree hash of the working tree** (HEAD plus every non-bookkeeping
change, built in a throwaway index — the real index is never touched). That makes it
independent of staging: a new file hashes the same whether it is untracked, added or
committed-to-be, so the normal order *review → `git add -A` → commit* works. Binary and
large files are bound by content too, even though the reviewer only sees their names.

### Bound to content, not to time

An mtime rule ("the review must be newer than the last edit") would deadlock this harness:
the loop is *required* to move the task line in `tasks.md` and append to
`docs/decisions.md` **after** the review passes. So the digest simply excludes the files the
loop legitimately rewrites post-PASS:

```
tasks.md  verification.md  docs/decisions.md  docs/backlog.md  docs/escalations.md
docs/escalations-resolved.md  docs/reviews/  logs/  deploy/  .claude/state/
```

Anything else — actual code — invalidates the receipt and forces a re-review.

### What this does not cover

- **`verification.md` is on the exclusion list.** `/verify` writes its Status cells
  mechanically after a review, so including it would deadlock the acceptance pass. The
  consequence is that an acceptance *criterion* could be edited without re-review, bounded
  only by the `/verify` contract ("never modify Criterion or Check cells") — a prompt-level
  rule, not a hook. Know it; do not rely on it.
- **The first commit is allowed** (no `HEAD` to review against) so `/init-project` can
  bootstrap.
- **Partial commits are refused.** The digest covers the whole working tree, because that
  is what the reviewer saw — so the hook also checks that nothing reviewed is left out of
  the commit (unstaged edits, untracked files, `git commit <path>`). Stage everything, or
  `.gitignore` what does not belong in the repo.
- **The receipt is not a secret.** It guards against the loop *drifting* past the review,
  not against an agent determined to forge it. The safety hooks block the direct routes
  (writing the receipt, editing the gate scripts or hooks, overriding `core.hooksPath`),
  but a shell is a shell; hard guarantees need the container/VM from D-004.

### Escape hatches

```bash
REVIEW_ASSERT_PASS=0 git commit -m "docs: fix a typo"   # sanctioned, visible in the shell
bash scripts/codex-review.sh --digest                   # what the hook will compare
```

`git commit --no-verify` is **not** an escape hatch here: `.claude/hooks/pre_tool_bash.sh`
blocks it for the agent, precisely so the gate cannot be routed around when a finding is
inconvenient. The env var is the **human's** override: the same hook blocks the agent from
typing `REVIEW_ASSERT_PASS`, and `pre-commit` refuses it when the commit comes from inside
a Claude Code session (`CLAUDECODE` set). It leaves no trace in the commit because it is
not meant to be hidden from a reviewer — it is meant to be typed deliberately, by you.

## Fallback gates — when the review backend dies mid-run

Quota exhaustion and auth expiry are normal, not exceptional. `scripts/codex-review.sh`
handles them itself: the primary is tried first, and a stand-in takes over **only when the
primary produces no parseable verdict at all**.

```bash
export CODEX_REVIEW_CMD='codex exec --sandbox read-only -'   # primary
export REVIEW_FALLBACK_CMD='claude -p --disallowedTools "Write,Edit,NotebookEdit,Bash,Task"'   # default; '' disables it
export REVIEW_BACKEND=auto                                   # auto | primary | fallback
```

### The rule that makes this safe

A reviewer that answers `VERDICT: FAIL` has done its job, and the fallback is **not**
tried. Falling back on a FAIL would be gate-shopping — retrying a blocking finding against
a weaker reviewer until one says PASS. The fallback fires only on *backend* failure: no
`VERDICT:` line at all, because the binary is missing, auth expired, the quota is gone or
the network is down.

| Primary returns | What happens |
|---|---|
| `VERDICT: PASS` | commit proceeds |
| `VERDICT: FAIL` | blocking — **no fallback**, fix and re-review |
| no verdict (dead/quota/auth) | fallback runs; its verdict is used, loudly logged |
| a verdict that cannot be trusted (two verdicts, text after `PASS`, `PASS` then a non-zero exit) | FAIL — **no fallback** |
| no verdict, fallback also dead | `VERDICT: NONE`, exit 3 — an outage, not a finding; the gate is never disabled, so it still blocks |

### Pinning, when the primary is known-dead

`REVIEW_BACKEND=fallback` skips the primary entirely. Use it when you already know Codex
is out of credits until tomorrow: otherwise every task in the run pays for one doomed call
before standing in.

This is the disciplined form of the older "pin, don't default" rule. That rule existed
because a soft `${CODEX_REVIEW_CMD:-fallback}` loses to a stale `export` in a shell
profile, and runs flap between backends without anyone noticing. The automatic fallback
here is not that: it is an explicit, one-directional, loudly-announced substitution.

### It stays visible

1. **The active gate is echoed at startup** (`Review gate: … fallback: …`) by both Ralph
   drivers and `run-supervised.sh`, so a wrong backend shows up immediately.
2. **Every saved review names its backend** in the `**Backend:** …` header of
   `docs/reviews/<timestamp>.md`.
3. **Backend transitions are appended to `docs/decisions.md`** — transitions only, tracked
   via `.claude/state/cache/review-backend`, so an unattended run does not rewrite that
   file once per iteration.
4. **The gate is never disabled** because the preferred backend is down. Both drivers
   refuse to start when neither a primary nor a fallback is configured.

### Choosing a fallback

`claude -p` is the obvious stand-in and much better than no gate, but note it is weaker
*independence*: the reviewer and the author are then the same model family. Prefer a
different model than the worker is running on (`claude -p --model opus` while the worker
is on sonnet) so the review is at least not a self-check at the same depth.

## What is saved, and what an outage looks like

The script judges and saves **only the reviewer's final message**. A reviewer's transcript
lists the instruction files it loaded and every command it ran, so it never reaches the log:
`codex exec` is run with `--output-last-message`, and any other reviewer can be put in the same
file mode with `REVIEW_OUTPUT=file` (it then writes its reply to `$REVIEW_LAST_MESSAGE_FILE`).
The log is drafted under the gitignored `tmp/review/` inside the repository, redacted for
personal paths there (`scripts/personal-paths.mjs`), and moved to `docs/reviews/` only if the
redaction succeeded. On a reviewer failure the last 20 lines of its stderr are printed on the
terminal, redacted, and not saved.

A file whose own diff is larger than `REVIEW_MAX_FILE_DIFF` characters (default 100000) is sent
as a one-line summary. Its full patch is left in `tmp/review/summarised/` for the duration of the
run, where a reviewer with read access can open it, and the log header lists every summarised
file.

Exit codes:

| Exit | Final line | Meaning |
|---|---|---|
| 0 | `VERDICT: PASS` | exactly one verdict line, it is `VERDICT: PASS`, it is the last line, and the reviewer exited 0 |
| 1 | `VERDICT: FAIL` | the reviewer said no, or answered in a form that cannot be trusted, or the script could not do its job (bad `--base`, redaction failed) |
| 3 | `VERDICT: NONE` | no reviewer produced a verdict: an outage. Nothing was judged, and an earlier receipt is left alone |

`--base`, the log directory and the scratch directory are all checked before a reviewer runs:
an invalid ref, or a directory that resolves outside the repository (through `..`, an absolute
path or a link), stops the run. The script needs `node` for those checks and for the redaction;
`--assert-pass` and `--digest` need only git.
