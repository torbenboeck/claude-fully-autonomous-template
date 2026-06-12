#!/usr/bin/env bash
# codex-review.sh — adversarial Codex review DIRECTLY ON THE CODEBASE (no PR).
# Captures the change set (tracked diff + UNTRACKED new files, since git diff omits
# those) and hands it to your Codex review tool, enforcing a deterministic VERDICT.
#
# Usage:   bash scripts/codex-review.sh [--base <git-ref>]
# Output:  docs/reviews/<timestamp>.md ; prints the final VERDICT line. Exit 0=PASS, 1=FAIL.
# Configure: export CODEX_REVIEW_CMD='codex exec --sandbox read-only -'   (see docs/codex-review-setup.md)

set -uo pipefail
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

BASE=""
[ "${1:-}" = "--base" ] && BASE="${2:-}"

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
End your reply with EXACTLY ONE final line:
  "VERDICT: PASS"  if there are no blocking or major issues, otherwise
  "VERDICT: FAIL"  followed by a numbered list of the blocking items.
--- CHANGE UNDER REVIEW ---
PROMPT_EOF

if [ -z "${CODEX_REVIEW_CMD:-}" ]; then
  echo "ERROR: CODEX_REVIEW_CMD is not set. See docs/codex-review-setup.md." 1>&2
  echo "VERDICT: FAIL  (codex reviewer not configured)"
  exit 1
fi

REVIEW="$(printf '%s\n%s\n' "$PROMPT" "$DIFF" | eval "$CODEX_REVIEW_CMD" 2>&1)"
printf '# Codex adversarial review — %s\n\n%s\n' "$ts" "$REVIEW" > "$out"

VERDICT_LINE="$(printf '%s\n' "$REVIEW" | grep -E '^VERDICT:' | tail -n1)"
echo "Saved review to $out"
echo "$VERDICT_LINE"
case "$VERDICT_LINE" in
  "VERDICT: PASS"*) exit 0 ;;
  *) exit 1 ;;
esac
