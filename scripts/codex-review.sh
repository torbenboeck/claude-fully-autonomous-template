#!/usr/bin/env bash
# codex-review.sh — adversarial review DIRECTLY ON THE CODEBASE (no PR).
# Captures the change set (tracked diff + UNTRACKED new files, since git diff omits
# those) and hands it to a reviewer backend, enforcing a deterministic VERDICT.
#
# Usage:   bash scripts/codex-review.sh [--base <git-ref>]
#          bash scripts/codex-review.sh --assert-pass   (used by .githooks/pre-commit)
#          bash scripts/codex-review.sh --digest        (print the change-set digest)
# Output:  docs/reviews/<timestamp>.md (header + the reviewer's FINAL message only);
#          prints the final VERDICT line.
# Exit:    0 = VERDICT: PASS
#          1 = VERDICT: FAIL (the reviewer said no, answered in a form that cannot be trusted,
#              or the script itself could not do its job)
#          3 = VERDICT: NONE: no reviewer produced a verdict (an OUTAGE). Deliberately not 1:
#              "could not run" is a retry or an escalation, it is not a finding (D-011).
#
# THE PASS RECEIPT: on PASS this writes .claude/state/cache/review-pass, holding a digest
# of exactly the working tree that was reviewed (bookkeeping files excluded -- see
# BOOKKEEPING below). The pre-commit hook recomputes that digest and refuses a commit
# whose content does not match a PASS. Binding the receipt to CONTENT rather than to a
# timestamp is what makes this usable: the loop is *required* to edit tasks.md and
# docs/decisions.md after a PASS, so any freshness rule based on mtime would deadlock.
# The digest is a git TREE hash of the working tree, so it is identical whether a file is
# untracked, modified or already staged -- `git add` after a PASS does not invalidate it.
#
# BACKENDS (see docs/codex-review-setup.md)
#   CODEX_REVIEW_CMD      primary reviewer, e.g. 'codex exec --sandbox read-only -'
#   REVIEW_FALLBACK_CMD   used only when the primary produces NO verdict at all (default:
#                         'claude -p' with every mutating tool disallowed). '' disables it.
#   REVIEW_BACKEND        auto (default) | primary | fallback
#                         'fallback' hard-pins the stand-in — use it when the primary is
#                         known-dead, so the loop does not burn a doomed call per task.
#
# THE CRITICAL DISTINCTION (D-017): a reviewer that answers "VERDICT: FAIL" has done its job,
# and the fallback is NOT tried. Falling back on a FAIL would be gate-shopping — retrying a
# blocking finding against a weaker reviewer until someone says PASS. The fallback fires
# only on BACKEND failure: no verdict line at all (binary missing, auth expired, quota
# exhausted, network gone, a file-mode reviewer that wrote no final message). A gate that is
# down is replaced; a gate that said no is obeyed. A reviewer that did answer, but not with
# exactly one clean verdict (two verdicts, "PASS with ...", text after PASS, PASS from a
# process that then exited non-zero), counts as having said no.
#
# REVIEW OUTPUT IS DATA (D-021): only the reviewer's FINAL message is judged and saved, never
# its transcript, and everything is redacted for personal paths in the scratch dir BEFORE it
# is published to docs/reviews/ or printed.
# Env:     REVIEW_OUTPUT=file        treat a non-Codex reviewer as file mode (see step 3)
#          REVIEW_MAX_FILE_DIFF=<n>  per-file diff size (chars) above which a file is
#                                    summarised instead of sent (default 100000)
#          REVIEW_LOG_DIR=<dir>      overrides docs/reviews (tests/codex-review.test.mjs)
# Scratch: tmp/review/ (gitignored, inside the repo), removed on exit. Needs node (path
#          containment and redaction); --assert-pass and --digest need only git.

set -uo pipefail
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1

fail() { # fail <reason>: one place that prints the FAIL verdict and exits 1.
  echo "ERROR: $1" 1>&2
  echo "VERDICT: FAIL  ($1)"
  exit 1
}

# 0) Arguments. Anything unknown is an error, not silently ignored.
MODE="review"
BASE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --assert-pass) MODE="assert"; shift ;;
    --digest)      MODE="digest"; shift ;;
    --base)
      [ $# -ge 2 ] && [ -n "$2" ] || fail "--base needs a git ref"
      BASE="$2"; shift 2 ;;
    *) fail "unknown argument: $1 (usage: codex-review.sh [--base <git-ref>] | --assert-pass | --digest)" ;;
  esac
done

PASS_MARKER=".claude/state/cache/review-pass"

# BOOKKEEPING: files the loop legitimately rewrites AFTER a review has passed (moving the
# task to ## Done, logging a decision, archiving an escalation, appending the review
# itself). They are excluded from the digest so normal loop bookkeeping does not
# invalidate a valid PASS.
# verification.md is excluded too: /verify writes its Status cells mechanically, and the
# command is forbidden from touching Criterion/Check. That is the one residual blind spot
# in this gate -- an acceptance criterion could be edited without re-review.
BOOKKEEPING=(
  ':(exclude)tasks.md'
  ':(exclude)verification.md'
  ':(exclude)docs/decisions.md'
  ':(exclude)docs/backlog.md'
  ':(exclude)docs/escalations.md'
  ':(exclude)docs/escalations-resolved.md'
  ':(exclude)docs/reviews'
  ':(exclude)logs'
  ':(exclude)deploy'
  ':(exclude).claude/state'
  ':(exclude)tmp/review'
)

# The digest: a git tree hash of (HEAD + every non-bookkeeping change in the working
# tree), built in a throwaway index so the real index is never touched. Properties:
#   - content-bound: any edit to a non-bookkeeping file changes it, binary or not;
#   - staging-independent: untracked / modified / staged all hash the same;
#   - bookkeeping paths stay pinned at their HEAD version, so editing them is free.
# git is already a hard requirement, so this needs no sha256sum/shasum portability dance.
change_digest() {
  local gd tmp tree e f forced have_head=0 paths=()
  gd="$(git rev-parse --git-dir 2>/dev/null)" || return 1
  tmp="$gd/review-index.$$"; forced="$gd/review-forced.$$"
  rm -f "$tmp" "$tmp.lock" "$forced"
  for e in "${BOOKKEEPING[@]}"; do paths+=("${e#:(exclude)}"); done
  git rev-parse --verify -q HEAD >/dev/null 2>&1 && have_head=1
  _digest_fail() { rm -f "$tmp" "$tmp.lock" "$forced"; return 1; }
  if [ "$have_head" -eq 1 ]; then
    GIT_INDEX_FILE="$tmp" git read-tree HEAD >/dev/null 2>&1 || { _digest_fail; return 1; }
  fi
  # 1. Everything that is not ignored.
  GIT_INDEX_FILE="$tmp" git add -A -- . >/dev/null 2>&1 || { _digest_fail; return 1; }
  # 2. A file that .gitignore matches but that IS in the index being committed (git add -f) is
  #    part of the commit, and step 1 skips it. Add those by name, read from the real index
  #    (inside pre-commit: the index being committed), so editing one after a PASS invalidates
  #    the receipt. One that is staged but gone from the working tree has nothing to add.
  : > "$forced"
  while IFS= read -r -d '' f; do
    [ -e "$f" ] && printf '%s\0' "$f" >> "$forced"
  done < <(git ls-files -z -c -i --exclude-standard 2>/dev/null)
  if [ -s "$forced" ]; then
    GIT_INDEX_FILE="$tmp" git --literal-pathspecs add -f --pathspec-from-file="$forced" --pathspec-file-nul >/dev/null 2>&1 \
      || { _digest_fail; return 1; }
  fi
  # 3. The bookkeeping paths go back to their HEAD version. (Passing them to `git add` as
  #    exclude pathspecs fails as soon as one of them is also gitignored and exists -- logs/,
  #    tmp/review -- and the digest could never be computed.)
  if [ "$have_head" -eq 1 ]; then
    GIT_INDEX_FILE="$tmp" git reset -q HEAD -- "${paths[@]}" >/dev/null 2>&1 || { _digest_fail; return 1; }
  else
    GIT_INDEX_FILE="$tmp" git rm -r -q --cached --ignore-unmatch -- "${paths[@]}" >/dev/null 2>&1 || { _digest_fail; return 1; }
  fi
  tree="$(GIT_INDEX_FILE="$tmp" git write-tree 2>/dev/null)"
  rm -f "$tmp" "$tmp.lock" "$forced"
  [ -n "$tree" ] || return 1
  printf '%s\n' "$tree"
}

case "$MODE" in
  digest)
    change_digest || { echo "ERROR: could not compute the change-set digest." 1>&2; exit 1; }
    exit 0
    ;;
  assert)
    # Bootstrap: the initialization commit has nothing to review against.
    if ! git rev-parse --verify -q HEAD >/dev/null 2>&1; then
      echo "review-gate: first commit (no HEAD yet) — nothing to review against, allowing."
      exit 0
    fi
    if [ ! -f "$PASS_MARKER" ]; then
      echo "COMMIT BLOCKED — no passing review on record." 1>&2
      echo "  Run: bash scripts/codex-review.sh   (needs VERDICT: PASS)" 1>&2
      echo "  Human escape hatch for a non-code commit: REVIEW_ASSERT_PASS=0 git commit ..." 1>&2
      exit 1
    fi
    want="$(head -n1 "$PASS_MARKER" 2>/dev/null)"
    have="$(change_digest)" || have=""
    if [ -z "$have" ] || [ "$want" != "$have" ]; then
      echo "COMMIT BLOCKED — the code changed since the last passing review." 1>&2
      echo "  reviewed: ${want:-<none>}" 1>&2
      echo "  now:      ${have:-<digest failed>}" 1>&2
      echo "  Re-run: bash scripts/codex-review.sh" 1>&2
      echo "  (Edits to tasks.md / decisions.md / backlog.md / escalations*.md / verification.md" 1>&2
      echo "   / docs/reviews / logs / deploy do NOT invalidate a PASS — this is real code.)" 1>&2
      echo "  Human escape hatch: REVIEW_ASSERT_PASS=0 git commit ..." 1>&2
      exit 1
    fi
    # Partial commits are refused: the reviewer saw the WHOLE working tree, so the commit
    # must carry all of it. (Inside pre-commit, git points GIT_INDEX_FILE at the index
    # being committed, so this also catches `git commit <path>`.)
    unstaged="$(git diff --name-only -- . "${BOOKKEEPING[@]}" 2>/dev/null | head -n 5)"
    untracked_left="$(git ls-files --others --exclude-standard -- . "${BOOKKEEPING[@]}" 2>/dev/null | head -n 5)"
    if [ -n "$unstaged$untracked_left" ]; then
      echo "COMMIT BLOCKED — partial commit. The review covered the whole working tree, but" 1>&2
      echo "  these reviewed changes are not in this commit:" 1>&2
      printf '%s\n' $unstaged $untracked_left | sed 's/^/    /' 1>&2
      echo "  Stage everything (git add -A), or .gitignore what does not belong in the repo." 1>&2
      exit 1
    fi
    echo "review-gate: PASS on record matches this change set ($(sed -n '2p' "$PASS_MARKER" 2>/dev/null))."
    exit 0
    ;;
esac

if [ -n "$BASE" ] && ! git rev-parse --verify --quiet "${BASE}^{commit}" >/dev/null; then
  fail "--base '$BASE' is not a valid commit"
fi
command -v node >/dev/null 2>&1 || fail "node not found: the review script needs it for path containment and log redaction"

PRIMARY_CMD="${CODEX_REVIEW_CMD:-}"
DEFAULT_FALLBACK_CMD='claude -p --disallowedTools "Write,Edit,NotebookEdit,Bash,Task"'
FALLBACK_CMD="${REVIEW_FALLBACK_CMD-$DEFAULT_FALLBACK_CMD}"
BACKEND_MODE="${REVIEW_BACKEND:-auto}"
case "$BACKEND_MODE" in auto|primary|fallback) ;; *) fail "REVIEW_BACKEND must be auto, primary or fallback (got '$BACKEND_MODE')" ;; esac

LOG_DIR="${REVIEW_LOG_DIR:-docs/reviews}"
# in_repo DIR: exit 0 only if DIR resolves strictly INSIDE the repo ON THE FILESYSTEM. The
# nearest existing ancestor goes through realpath (links and junctions followed), the
# not-yet-existing tail is appended, and the repo root gets the same treatment. Text-only
# containment let a REVIEW_LOG_DIR or tmp/review under an in-repo junction publish outside the
# repo (Codex review 20261125-171754 #3). Anything unresolvable counts as outside.
in_repo() {
  node -e '
const fs = require("fs"), p = require("path");
const real = (abs) => {
  let a = abs; const tail = [];
  for (;;) {
    try { fs.lstatSync(a); break; } catch (e) {
      if (e.code !== "ENOENT" && e.code !== "ENOTDIR") process.exit(1);
      const up = p.dirname(a); if (up === a) process.exit(1);
      tail.unshift(p.basename(a)); a = up;
    }
  }
  try { return p.join(fs.realpathSync.native(a), ...tail); } catch { process.exit(1); }
};
const rel = p.relative(real(process.cwd()), real(p.resolve(process.argv[1])));
process.exit(rel !== "" && !rel.startsWith("..") && !p.isAbsolute(rel) ? 0 : 1);
' "$1"
}

# The log directory must resolve INSIDE the repo (CLAUDE.md: no out-of-repo writes), checked
# before anything is created and again once it exists. REVIEW_LOG_DIR exists for the tests; an
# absolute path elsewhere, a ../ escape or a path through a link out of the repo is refused.
in_repo "$LOG_DIR" || fail "REVIEW_LOG_DIR must be a directory inside the repository (got '$LOG_DIR')"
mkdir -p "$LOG_DIR" || fail "cannot create $LOG_DIR"
in_repo "$LOG_DIR" || fail "REVIEW_LOG_DIR must be a directory inside the repository (got '$LOG_DIR')"
ts="$(date +%Y%m%d-%H%M%S)"
out="${LOG_DIR}/${ts}.md"

# Scratch space stays INSIDE the repo (CLAUDE.md: no out-of-repo writes), under the gitignored
# tmp/review/. One mktemp dir per run, so concurrent runs never share files. On exit the run dir
# is removed, then tmp/review/ itself once it is empty. Paths are relative to the repo root
# (the cd above), which every reviewer and child process also runs from.
REVIEW_TMP_ROOT="tmp/review"
# Unredacted scratch output lands here, so it gets the same filesystem check (a junction at tmp/
# or tmp/review would send it out of the repo), before and after creating it.
in_repo "$REVIEW_TMP_ROOT" || fail "$REVIEW_TMP_ROOT must resolve inside the repository (a link or junction out of it?)"
mkdir -p "$REVIEW_TMP_ROOT" || fail "cannot create $REVIEW_TMP_ROOT"
in_repo "$REVIEW_TMP_ROOT" || fail "$REVIEW_TMP_ROOT must resolve inside the repository (a link or junction out of it?)"
tmpdir="$(mktemp -d "$REVIEW_TMP_ROOT/run.XXXXXX")" || fail "mktemp failed in $REVIEW_TMP_ROOT"
# Full patches of summarised files go to tmp/review/summarised/<path>.patch, so a reviewer with
# read access can open what the prompt leaves out (a deleted file cannot be read from the working
# tree, and claude -p has no Bash for git show). The path is fixed, so the directory doubles as a
# lock: if it already exists, another run is using it (or a killed run left it behind), and this
# run stops rather than mix or delete that run's patches. It is removed on exit, after publishing.
SUM_DIR="$REVIEW_TMP_ROOT/summarised"
sum_owned=0
trap '[ "$sum_owned" -eq 1 ] && rm -rf "$SUM_DIR"; rm -rf "$tmpdir"; rmdir "$REVIEW_TMP_ROOT" 2>/dev/null' EXIT
mkdir "$SUM_DIR" 2>/dev/null || fail "$SUM_DIR already exists: another review is running, or a killed run left it (remove it once no review is running)"
sum_owned=1

# 1) Tracked changes vs base (or vs HEAD, or everything if there is no commit yet).
#    A failed capture aborts: reviewing an empty diff would approve nothing at all.
#    Built PER FILE so a huge file cannot blow the reviewer's input limit (Codex: 1,048,576
#    characters). A file whose own diff exceeds REVIEW_MAX_FILE_DIFF characters is sent as a
#    one-line summary (path, +N/-M, reason) instead of its hunks; the log header lists every
#    summarised file. The size is the ONLY criterion: a small deletion (one removed check, a
#    small deleted file) is a reviewable change and stays visible (Codex review 20261123-131733).
#    --no-renames keeps one path per record; -z keeps non-ASCII names real (see step 2).
MAX_FILE_DIFF="${REVIEW_MAX_FILE_DIFF:-100000}"
case "$MAX_FILE_DIFF" in ''|*[!0-9]*) fail "REVIEW_MAX_FILE_DIFF must be a whole number of characters" ;; esac
summarised=""
if [ -n "$BASE" ] || git rev-parse --verify --quiet HEAD >/dev/null; then
  ref="${BASE:-HEAD}"
  git diff --no-renames --numstat -z "$ref" > "$tmpdir/numstat" || fail "git diff $ref failed"
  base_diff=""
  while IFS= read -r -d '' rec; do
    plus="${rec%%$'\t'*}"; rest="${rec#*$'\t'}"
    minus="${rest%%$'\t'*}"; f="${rest#*$'\t'}"
    file_diff="$(git diff --no-renames "$ref" -- ":(literal)$f")" || fail "git diff $ref -- $f failed"
    reason=""
    if [ "${#file_diff}" -gt "$MAX_FILE_DIFF" ]; then
      reason="diff ${#file_diff} chars > ${MAX_FILE_DIFF}"
    fi
    if [ -n "$reason" ]; then
      line="$f (+${plus}/-${minus}, ${reason})"
      patch="$SUM_DIR/$f.patch"
      mkdir -p "$(dirname "$patch")" || fail "cannot create the directory for $patch"
      printf '%s\n' "$file_diff" > "$patch" || fail "cannot write $patch"
      base_diff+=$'\n'"=== SUMMARISED: ${line}; full patch: ${patch} ==="
      summarised+="${summarised:+; }${line}"
    else
      base_diff+=$'\n'"${file_diff}"
    fi
  done < "$tmpdir/numstat"
else
  base_diff="$(git diff && git diff --cached)" || fail "git diff failed"
fi

# 2) Include UNTRACKED files — git diff omits them, but scaffolding creates new files,
#    and reviewing without them produces false "missing/incomplete" findings.
#    Skip review logs, run logs, lockfiles, and anything large/binary.
#    NUL-delimited (-z): without it git C-quotes non-ASCII names ("\303\246ndring.md"), the
#    quoted string isn't a real path, and the file would silently drop out of the review.
#    Any file that can't be read is a FAIL, never "omitted".
git ls-files -z --others --exclude-standard > "$tmpdir/untracked" || fail "git ls-files failed"
untracked=""
while IFS= read -r -d '' f; do
  case "$f" in
    docs/reviews/*|logs/*|tmp/review/*|*.lock|*.log) continue ;;
  esac
  [ -r "$f" ] || fail "cannot read untracked file: $f"
  sz=$(wc -c < "$f") || fail "cannot size untracked file: $f"
  sz="${sz//[[:space:]]/}"
  if [ "$sz" -eq 0 ]; then
    untracked+=$'\n'"=== NEW FILE (empty): $f ==="
  elif [ "$sz" -gt 200000 ]; then
    untracked+=$'\n'"=== NEW FILE (skipped, ${sz} bytes): $f ==="
  elif LC_ALL=C grep -qI . "$f"; then
    body="$(sed 's/^/+/' "$f")" || fail "cannot read untracked file: $f"
    untracked+=$'\n'"=== NEW FILE: $f ==="$'\n'"$body"
  else
    untracked+=$'\n'"=== NEW BINARY FILE (omitted): $f ==="
  fi
done < "$tmpdir/untracked"

DIFF="${base_diff}${untracked}"
[ -z "$DIFF" ] && DIFF="$(git status --porcelain; echo '(no diff captured; review the working tree files directly)')"

# 3) Adversarial review prompt (deterministic verdict required).
read -r -d '' PROMPT <<'PROMPT_EOF'
You are a strict, adversarial code reviewer. Review the change below against the
project's CLAUDE.md and any spec/ for MERGE-READINESS on the local main line.
Verify: correctness, that tests actually cover the change, no regressions, no
security or edge-case holes, and that project invariants (see CLAUDE.md) hold.
Prefer the strictest reasonable reading of any ambiguous invariant.
NOTE: the change set below includes both tracked diffs AND the full content of new
(untracked) files, shown under "=== NEW FILE: <path> ===". Treat those new files as
part of the change — do NOT flag them as missing.
A line "=== SUMMARISED: <path> (+N/-M, <reason>); full patch: <patch path> ===" stands for a
file whose diff was left out because it is too large to send. The file IS part of the change.
Its complete diff is in <patch path> (relative to the repository root): read it there,
including for deleted files, which are no longer in the working tree.
Your reply must contain EXACTLY ONE verdict line, and nothing may follow it except
the numbered list of a FAIL:
  "VERDICT: PASS"  as the very last line, if there are no blocking or major issues;
  "VERDICT: FAIL"  followed by a numbered list of the blocking items, otherwise.
--- CHANGE UNDER REVIEW ---
PROMPT_EOF

# Redact-then-publish: everything that leaves the scratch dir (the log published to
# docs/reviews/, the stderr tail printed on the terminal) is first redacted IN tmp/review/,
# and only published if that succeeded. On any failure the EXIT trap deletes the scratch dir,
# so no unredacted copy survives anywhere.
redact() { node scripts/personal-paths.mjs "$1" >/dev/null 2>&1; }

# Diagnosable failure: the reviewer's last 20 stderr lines, redacted, on the TERMINAL only
# (never in the log), so a usage-limit or auth error is visible instead of a bare FAIL.
show_stderr_tail() { # $1 = stderr file
  tail -n 20 "$1" > "$tmpdir/stderr-tail" 2>/dev/null || : > "$tmpdir/stderr-tail"
  if ! redact "$tmpdir/stderr-tail"; then
    echo "(reviewer stderr not shown: personal-path redaction failed)" 1>&2
    return 0
  fi
  { echo "--- reviewer stderr (last 20 lines, profile paths redacted) ---"
    cat "$tmpdir/stderr-tail"; echo "---"; } 1>&2
}

# The reviewer must stay read-only — for claude -p that is enforced by denying all mutating
# tools (Read/Grep stay available for context); for codex by `--sandbox read-only`.
#
# The reviewer's FINAL message is what gets judged and saved — never its transcript (Codex
# prints loaded skills, instruction files and every command it ran: private, and the repo may
# be public). Reviewers that can write it to a file get REVIEW_LAST_MESSAGE_FILE.
# FILE MODE: `codex exec` (wired to it via --output-last-message), or any reviewer run with
# REVIEW_OUTPUT=file. A file-mode reviewer's stdout IS its transcript, so it is never read:
# an empty or missing final-message file is "no verdict", whatever the exit code, and nothing
# of stdout reaches the log. Other reviewers (claude -p) print only the final message on
# stdout; for them stdout is used when the file stays empty.
#
# run_backend <label> <command>: runs one reviewer and judges its answer. Sets
#   OUTCOME  pass | fail | malformed | outage      REASON  one line for malformed / outage
#   REVIEW   the final message                      RC      the reviewer's exit code
attempt=0
attempts=""
run_backend() {
  local label="$1" cmd="$2" file_mode=0 no_final=0 verdicts n verdict last so se
  attempt=$((attempt + 1))
  so="$tmpdir/stdout.$attempt"; se="$tmpdir/stderr.$attempt"; STDERR_FILE="$se"
  REVIEW=""; RC=127; OUTCOME="outage"; REASON=""
  # The CLI is the first word that is not a VAR=value prefix.
  local cli="" w
  set -f; for w in $cmd; do case "$w" in [A-Za-z_]*=*) continue ;; esac; cli="$w"; break; done; set +f
  if [ -z "$cli" ] || ! command -v "$cli" >/dev/null 2>&1; then
    : > "$se"
    REASON="reviewer CLI '$cli' not found"
    REVIEW="(no final message: $REASON)"
  else
    export REVIEW_LAST_MESSAGE_FILE="$tmpdir/last-message.$attempt.md"
    : > "$REVIEW_LAST_MESSAGE_FILE"
    [ "${REVIEW_OUTPUT:-}" = "file" ] && file_mode=1
    local run="$cmd"
    case "$cmd" in
      "codex exec"|"codex exec "*)
        run="codex exec --output-last-message \"\$REVIEW_LAST_MESSAGE_FILE\"${cmd#codex exec}"
        file_mode=1 ;;
    esac
    printf '%s\n%s\n' "$PROMPT" "$DIFF" | eval "$run" > "$so" 2> "$se"
    RC=$?
    if [ -s "$REVIEW_LAST_MESSAGE_FILE" ]; then
      REVIEW="$(cat "$REVIEW_LAST_MESSAGE_FILE")"
    elif [ "$file_mode" -eq 1 ]; then
      no_final=1
      REVIEW="(no final message: the reviewer wrote no final-message file; its stdout transcript was discarded)"
    else
      REVIEW="$(cat "$so")"
    fi
    REVIEW="${REVIEW//$'\r'/}"
    # Verdict. PASS only if ALL hold: reviewer exited 0; exactly one line starts with
    # "VERDICT:"; it is exactly "VERDICT: PASS"; and it is the last non-empty line.
    verdicts="$(printf '%s\n' "$REVIEW" | grep -E '^[[:space:]]*VERDICT:' || true)"
    n=0; [ -n "$verdicts" ] && n="$(printf '%s\n' "$verdicts" | wc -l | tr -d ' ')"
    if [ "$no_final" -eq 1 ]; then
      REASON="file-mode reviewer wrote no final message (exit $RC); stdout discarded"
    elif [ "$n" -eq 0 ]; then
      REASON="no VERDICT line in the reviewer's reply (exit $RC)"
    elif [ "$n" -ne 1 ]; then
      OUTCOME="malformed"; REASON="expected exactly one VERDICT line, found $n"
    else
      verdict="$(printf '%s' "$verdicts" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
      last="$(printf '%s\n' "$REVIEW" | sed -E 's/[[:space:]]+$//' | grep -v '^$' | tail -n1)"
      case "$verdict" in
        "VERDICT: FAIL") OUTCOME="fail" ;;
        "VERDICT: PASS")
          if [ "$RC" -ne 0 ]; then OUTCOME="malformed"; REASON="reviewer exited $RC after printing PASS"
          elif [ "$last" != "VERDICT: PASS" ]; then OUTCOME="malformed"; REASON="text after VERDICT: PASS"
          else OUTCOME="pass"; fi ;;
        *) OUTCOME="malformed"; REASON="malformed verdict line: $verdict" ;;
      esac
    fi
  fi
  attempts+="${attempts:+; }$label \`$cmd\` (exit $RC): ${OUTCOME}${REASON:+ ($REASON)}"
  # A reviewer that produced no clean verdict gets its stderr tail shown, so a usage-limit or
  # auth error is visible instead of a bare result.
  case "$OUTCOME" in outage|malformed) show_stderr_tail "$se" ;; esac
  if [ "$OUTCOME" = "outage" ]; then
    outage_notes+="${outage_notes:+$'\n\n'}### $label: no verdict"$'\n\n'"$REVIEW"
  fi
}

# Record which backend actually produced the verdict, and log only the TRANSITIONS to
# docs/decisions.md — an unattended run must not rewrite that file once per iteration.
note_backend() { # $1 = backend label
  local marker=".claude/state/cache/review-backend" prev=""
  mkdir -p "$(dirname "$marker")" 2>/dev/null || return 0
  [ -f "$marker" ] && prev="$(cat "$marker" 2>/dev/null)"
  if [ "$prev" != "$1" ]; then
    printf '%s' "$1" > "$marker"
    [ -n "$prev" ] || return 0
    mkdir -p docs
    printf '\n- %s — review backend switched: `%s` -> `%s` (automatic; see scripts/codex-review.sh).\n' \
      "$(date +%Y-%m-%d\ %H:%M)" "$prev" "$1" >> docs/decisions.md
  fi
}

outage_notes=""
ACTIVE=""
case "$BACKEND_MODE" in
  fallback)
    [ -n "$FALLBACK_CMD" ] || fail "REVIEW_BACKEND=fallback but REVIEW_FALLBACK_CMD is empty (no reviewer configured)"
    echo "Review gate: $FALLBACK_CMD   (pinned fallback)"
    run_backend fallback "$FALLBACK_CMD"; ACTIVE="fallback"
    ;;
  *)
    if [ -n "$PRIMARY_CMD" ]; then
      echo "Review gate: $PRIMARY_CMD"
      run_backend primary "$PRIMARY_CMD"; ACTIVE="primary"
    else
      echo "WARN: CODEX_REVIEW_CMD is not set." 1>&2
      OUTCOME="outage"
    fi
    # Only an OUTAGE reaches the fallback. A FAIL, or an answer that cannot be trusted, stands.
    if [ "$OUTCOME" = "outage" ] && [ "$BACKEND_MODE" != "primary" ] && [ -n "$FALLBACK_CMD" ]; then
      [ -n "$PRIMARY_CMD" ] && echo "WARN: primary reviewer returned no verdict (unavailable / out of credits / auth)." 1>&2
      echo "WARN: falling back to: $FALLBACK_CMD" 1>&2
      run_backend fallback "$FALLBACK_CMD"; ACTIVE="fallback"
    fi
    ;;
esac
[ "$attempt" -gt 0 ] || fail "no reviewer configured: set CODEX_REVIEW_CMD or REVIEW_FALLBACK_CMD"

# A reviewer that said no (or answered in a form that cannot be trusted) invalidates any earlier
# PASS receipt RIGHT HERE, before the log is redacted and published: those steps can fail, and a
# failure there must not leave an old receipt usable for content that was just rejected.
case "$OUTCOME" in fail|malformed) rm -f "$PASS_MARKER" ;; esac

# 4) Draft header + final message in the scratch dir, redact it there, then publish it.
draft="$tmpdir/log.md"
{
  printf '# Adversarial review — %s\n\n' "$ts"
  printf -- '- base: `%s`\n' "${BASE:-HEAD (uncommitted changes)}"
  printf -- '- reviewers: %s\n' "$attempts"
  printf -- '- summarised (diff not sent): %s\n' "${summarised:-none}"
  printf -- '- saved: reviewer final message only\n\n'
  if [ "$OUTCOME" = "outage" ]; then
    printf '**No reviewer produced a verdict.** This is a reviewer outage, not a review failure.\n\n%s\n' "$outage_notes"
  else
    printf '%s\n' "$REVIEW"
  fi
} > "$draft" || fail "cannot write $draft"
redact "$draft" || fail "personal-path redaction failed; nothing published to $LOG_DIR"
mv "$draft" "$out" || fail "cannot write $out"
echo "Saved review to $out"

# 5) Result. The receipt the pre-commit hook checks is written only on PASS and REMOVED on
#    FAIL, so a stale PASS from an earlier round can never wave a later, worse change through.
#    An outage leaves it alone: nothing was judged.
mkdir -p "$(dirname "$PASS_MARKER")" 2>/dev/null || true
case "$OUTCOME" in
  pass)
    note_backend "$ACTIVE"
    echo "Backend used: $ACTIVE"
    if digest="$(change_digest)"; then
      printf '%s\n%s\n' "$digest" "$out" > "$PASS_MARKER"
      echo "VERDICT: PASS"
      exit 0
    fi
    rm -f "$PASS_MARKER"
    fail "PASS, but the change-set digest could not be computed — no receipt written"
    ;;
  fail)
    note_backend "$ACTIVE"
    rm -f "$PASS_MARKER"
    echo "Backend used: $ACTIVE"
    echo "VERDICT: FAIL"
    exit 1
    ;;
  malformed)
    rm -f "$PASS_MARKER"
    fail "$REASON"
    ;;
  *)
    echo "ERROR: no reviewer produced a verdict — ${REASON:-no reviewer available}" 1>&2
    echo "VERDICT: NONE  (reviewer outage, not a review failure; the gate is never disabled, so this still blocks the commit — retry, or escalate)"
    exit 3
    ;;
esac
