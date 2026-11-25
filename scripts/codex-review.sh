#!/usr/bin/env bash
# codex-review.sh — adversarial review DIRECTLY ON THE CODEBASE (no PR).
# Captures the change set (tracked diff + UNTRACKED new files, since git diff omits
# those) and hands it to a reviewer backend, enforcing a deterministic VERDICT.
#
# Usage:   bash scripts/codex-review.sh [--base <git-ref>]
#          bash scripts/codex-review.sh --assert-pass   (used by .githooks/pre-commit)
#          bash scripts/codex-review.sh --digest        (print the change-set digest)
# Output:  docs/reviews/<timestamp>.md ; prints the final VERDICT line. Exit 0=PASS, 1=FAIL.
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
#   REVIEW_FALLBACK_CMD   used only when the primary produces NO verdict at all
#                         (default: 'claude -p'). Set to '' to disable the fallback.
#   REVIEW_BACKEND        auto (default) | primary | fallback
#                         'fallback' hard-pins the stand-in — use it when the primary is
#                         known-dead, so the loop does not burn a doomed call per task.
#
# THE CRITICAL DISTINCTION: a reviewer that answers "VERDICT: FAIL" has done its job, and
# the fallback is NOT tried. Falling back on a FAIL would be gate-shopping — retrying a
# blocking finding against a weaker reviewer until someone says PASS. The fallback fires
# only on BACKEND failure: no parseable verdict at all (binary missing, auth expired,
# quota exhausted, network gone). A gate that is down is replaced; a gate that said no
# is obeyed.

set -uo pipefail
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

MODE="review"
BASE=""
case "${1:-}" in
  --assert-pass) MODE="assert" ;;
  --digest)      MODE="digest" ;;
  --base)        BASE="${2:-}" ;;
esac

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
)

# The digest: a git tree hash of (HEAD + every non-bookkeeping change in the working
# tree), built in a throwaway index so the real index is never touched. Properties:
#   - content-bound: any edit to a non-bookkeeping file changes it, binary or not;
#   - staging-independent: untracked / modified / staged all hash the same;
#   - bookkeeping paths stay pinned at their HEAD version, so editing them is free.
# git is already a hard requirement, so this needs no sha256sum/shasum portability dance.
change_digest() {
  local gd tmp tree
  gd="$(git rev-parse --git-dir 2>/dev/null)" || return 1
  tmp="$gd/review-index.$$"
  rm -f "$tmp" "$tmp.lock"
  if git rev-parse --verify -q HEAD >/dev/null 2>&1; then
    GIT_INDEX_FILE="$tmp" git read-tree HEAD >/dev/null 2>&1 || { rm -f "$tmp"; return 1; }
  fi
  GIT_INDEX_FILE="$tmp" git add -A -- . "${BOOKKEEPING[@]}" >/dev/null 2>&1 || { rm -f "$tmp"; return 1; }
  tree="$(GIT_INDEX_FILE="$tmp" git write-tree 2>/dev/null)"
  rm -f "$tmp" "$tmp.lock"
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

PRIMARY_CMD="${CODEX_REVIEW_CMD:-}"
FALLBACK_CMD="${REVIEW_FALLBACK_CMD-claude -p}"
BACKEND_MODE="${REVIEW_BACKEND:-auto}"

mkdir -p docs/reviews
ts="$(date +%Y%m%d-%H%M%S)"
out="docs/reviews/${ts}.md"

# 1) Tracked changes vs last commit (or everything if there is no commit yet).
if [ -n "$BASE" ]; then
  base_diff="$(git diff "$BASE" 2>/dev/null)"
elif git rev-parse HEAD >/dev/null 2>&1; then
  base_diff="$(git diff HEAD 2>/dev/null)"
else
  base_diff="$(git diff 2>/dev/null; git diff --cached 2>/dev/null)"
fi

# 2) Include UNTRACKED files — git diff omits them, but scaffolding creates new files,
#    and reviewing without them produces false "missing/incomplete" findings.
#    Skip review logs, run logs, lockfiles, and anything large/binary.
untracked=""
while IFS= read -r f; do
  [ -z "$f" ] && continue
  case "$f" in
    docs/reviews/*|logs/*|*.lock|*.log) continue ;;
  esac
  sz=$(wc -c < "$f" 2>/dev/null || echo 0)
  if [ "$sz" -gt 200000 ]; then
    untracked+=$'\n'"=== NEW FILE (skipped, ${sz} bytes): $f ==="
  elif LC_ALL=C grep -qI . "$f" 2>/dev/null; then
    untracked+=$'\n'"=== NEW FILE: $f ==="$'\n'"$(sed 's/^/+/' "$f")"
  else
    untracked+=$'\n'"=== NEW BINARY FILE (omitted): $f ==="
  fi
done < <(git ls-files --others --exclude-standard 2>/dev/null)

DIFF="${base_diff}${untracked}"
[ -z "$DIFF" ] && \
  DIFF="$(git status --porcelain; echo '(no diff captured; review the working tree files directly)')"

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
End your reply with EXACTLY ONE final line:
  "VERDICT: PASS"  if there are no blocking or major issues, otherwise
  "VERDICT: FAIL"  followed by a numbered list of the blocking items.
--- CHANGE UNDER REVIEW ---
PROMPT_EOF

REVIEW=""
VERDICT_LINE=""
try_backend() { # $1 = command string; returns 0 iff a VERDICT line came back
  REVIEW="$(printf '%s\n%s\n' "$PROMPT" "$DIFF" | eval "$1" 2>&1)"
  VERDICT_LINE="$(printf '%s\n' "$REVIEW" | grep -E '^VERDICT:' | tail -n1)"
  [ -n "$VERDICT_LINE" ]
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

ACTIVE=""
case "$BACKEND_MODE" in
  fallback)
    if [ -z "$FALLBACK_CMD" ]; then
      echo "ERROR: REVIEW_BACKEND=fallback but REVIEW_FALLBACK_CMD is empty." 1>&2
      echo "VERDICT: FAIL  (no reviewer configured)"; exit 1
    fi
    echo "Review gate: $FALLBACK_CMD   (pinned fallback)"
    try_backend "$FALLBACK_CMD" && ACTIVE="fallback: $FALLBACK_CMD"
    ;;
  *)
    if [ -n "$PRIMARY_CMD" ]; then
      echo "Review gate: $PRIMARY_CMD"
      try_backend "$PRIMARY_CMD" && ACTIVE="primary: $PRIMARY_CMD"
    else
      echo "WARN: CODEX_REVIEW_CMD is not set." 1>&2
    fi
    if [ -z "$ACTIVE" ] && [ "$BACKEND_MODE" != "primary" ] && [ -n "$FALLBACK_CMD" ]; then
      echo "WARN: primary reviewer returned no VERDICT line (unavailable / out of credits / auth)." 1>&2
      echo "WARN: falling back to: $FALLBACK_CMD" 1>&2
      try_backend "$FALLBACK_CMD" && ACTIVE="fallback: $FALLBACK_CMD"
    fi
    ;;
esac

if [ -z "$ACTIVE" ]; then
  printf '# Adversarial review — %s\n\n**No reviewer produced a verdict.**\n\nLast backend output:\n\n```\n%s\n```\n' \
    "$ts" "$REVIEW" > "$out"
  echo "Saved review to $out"
  echo "VERDICT: FAIL  (no reviewer available — the gate is never disabled, so this blocks the commit)"
  exit 1
fi

note_backend "${ACTIVE%%:*}"

printf '# Adversarial review — %s\n\n**Backend:** %s\n\n%s\n' "$ts" "$ACTIVE" "$REVIEW" > "$out"
echo "Saved review to $out"
echo "Backend used: $ACTIVE"
echo "$VERDICT_LINE"

# The receipt the pre-commit hook checks. Written only on PASS; REMOVED on FAIL, so a
# stale PASS from an earlier round can never wave a later, worse change through.
mkdir -p "$(dirname "$PASS_MARKER")" 2>/dev/null || true
case "$VERDICT_LINE" in
  "VERDICT: PASS"*)
    # The digest of the working tree as it is right now: that is what pre-commit compares.
    if digest="$(change_digest)"; then
      printf '%s\n%s\n' "$digest" "$out" > "$PASS_MARKER"
      exit 0
    fi
    rm -f "$PASS_MARKER"
    echo "ERROR: PASS, but the change-set digest could not be computed — no receipt written." 1>&2
    exit 1
    ;;
  *)
    rm -f "$PASS_MARKER"
    exit 1
    ;;
esac
