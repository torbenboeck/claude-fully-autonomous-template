#!/usr/bin/env bash
# pre_tool_write.sh — PreToolUse hook for Write/Edit/MultiEdit/NotebookEdit. Fail-closed.
# Keeps writes inside the repo and away from secrets / VCS internals / the harness itself.
# IMPORTANT: secret/.git checks run against the extracted file path ONLY — never the
# file CONTENT — so ordinary source (e.g. `e.key`, `import.meta.env`) is not flagged.
HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 2
. "$HOOK_DIR/_lib.sh" || { echo "BLOCKED: safety hook library missing — failing closed" 1>&2; exit 2; }

payload="$(read_stdin)"
root="$(project_root)"
[ -n "$payload" ] || block "empty tool payload — cannot verify the write path"

# Extract just the path value (file_path, or notebook_path for NotebookEdit). The value
# pattern understands JSON escapes, so an escaped quote cannot truncate the match.
re='"(file_path|notebook_path)"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)"'
if [[ "$payload" =~ $re ]]; then fp="${BASH_REMATCH[2]}"; else fp=""; fi
[ -n "$fp" ] || block "no file path found in the tool payload — cannot verify the write target"

# Normalise for matching: the raw JSON payload carries Windows separators as JSON-escaped
# backslashes ('\\'); turn each into '/'. Any backslash LEFT after that is another JSON
# escape (\" \n \uXXXX ...) — a path we cannot read literally is refused, not guessed at.
fpu="${fp//\\\\//}"
case "$fpu" in
  *\\*) block "escape sequence in write path ($fp) — refusing a path that cannot be checked literally" ;;
esac
# A leading double separator is a UNC/network target, NOT an escaping artefact
# (drive paths start with a drive letter, POSIX paths with a single '/') — refuse
# it BEFORE squeezing, which would otherwise erase the distinction.
case "$fpu" in
  //*) block "UNC/network write path ($fp) — never in-repo" ;;
esac
fpn="$(printf '%s' "$fpu" | tr -s '/')"
# Rule matching is case-insensitive: on Windows/macOS '.ENV' and '.GIT/config' are the
# same files as '.env' and '.git/config'.
fpl="$(printf '%s' "$fpn" | tr '[:upper:]' '[:lower:]')"

# Secret files / VCS internals — matched on the PATH only.
case "$fpl" in
  *.env|*/.env|*.env.*|*.pem|*.key|*id_rsa*|*id_ed25519*) block "writing a secret file ($fp)" ;;
  */.git/*|.git/*)                                        block "writing inside .git internals ($fp)" ;;
  */.mcp.json|.mcp.json) block "writing .mcp.json ($fp) — this harness ships no MCP server (D-014)" ;;
esac

# The harness itself (see harness_edit_allowed in _lib.sh).
if ! harness_edit_allowed; then
  case "$fpl" in
    */.claude/hooks/*|.claude/hooks/*|*/.githooks/*|.githooks/*) \
      block "writing a safety/git hook ($fp) — the harness is read-only to the agent (human: HARNESS_EDIT=1)" ;;
    */.claude/settings.json|.claude/settings.json|*/.claude/settings.local.json|.claude/settings.local.json) \
      block "writing Claude settings ($fp) — the harness is read-only to the agent (human: HARNESS_EDIT=1)" ;;
    */.claude/state/cache/*|.claude/state/cache/*) \
      block "writing harness state ($fp) — the review receipt is written only by scripts/codex-review.sh" ;;
    */scripts/codex-review.sh|scripts/codex-review.sh|*/scripts/security-scan.sh|scripts/security-scan.sh|*/scripts/smoke-perms.sh|scripts/smoke-perms.sh|*/scripts/smoke-perms.ps1|scripts/smoke-perms.ps1) \
      block "writing a gate script ($fp) — the harness is read-only to the agent (human: HARNESS_EDIT=1)" ;;
  esac
fi

# '..' segments would defeat the prefix containment check below — refuse outright.
case "$fpn" in
  */../*|*/..|../*|..) block "path traversal ('..') in write path ($fp)" ;;
esac

# Containment: an absolute path must live inside the repo (or the cowork mounts).
# Matched on the normalised path so backslash-led (UNC) forms count as absolute too.
case "$fpn" in
  /*|[A-Za-z]:*)
    rootn="$(printf '%s' "$root" | tr '\\' '/' | tr -s '/')"
    case "$fpn" in
      "$rootn"/*|"$rootn") : ;;
      */sessions/*/mnt/*) : ;;
      *) block "write to '$fp' is outside the project root ($root)" ;;
    esac
    ;;
esac

allow
