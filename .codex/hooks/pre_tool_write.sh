#!/usr/bin/env bash
# pre_tool_write.sh — PreToolUse hook for Write/Edit/MultiEdit/NotebookEdit. Fail-closed.
# Keeps writes inside the repo and away from secrets / VCS internals / the harness itself.
# IMPORTANT: secret/.git checks run against the write PATH ONLY — never the file CONTENT —
# so ordinary source (e.g. `e.key`, `import.meta.env`) is not flagged.
HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 2
. "$HOOK_DIR/_lib.sh" || { echo "BLOCKED: safety hook library missing — failing closed" 1>&2; exit 2; }

payload="$(read_stdin)"
root="$(project_root)"
[ -n "$payload" ] || block "empty tool payload — cannot verify the write path"

# Hooks PARSE the payload, they do not grep it (D-021). Pattern matching raw JSON kept missing
# encodings: a key spelled with a unicode escape, a decoy "file_path" outside tool_input, text
# that is not JSON at all. parse_payload (_lib.sh) runs payload.mjs, which requires
# tool_input.file_path (or notebook_path) as a non-empty string and prints it DECODED; every
# check below runs on that value. No node: blocked (fail closed).
parse_payload file_path
fp="$PARSED"

# Normalise for matching: map the decoded path's Windows backslash separators to '/' and
# squeeze runs of '/', so the containment comparison against the project root also works
# on Windows harnesses.
# A leading double separator is a UNC/network target, NOT an escaping artefact
# (drive paths start with a drive letter, POSIX paths with a single '/') — refuse
# it BEFORE squeezing, which would otherwise erase the distinction.
fpu="$(printf '%s' "$fp" | tr '\\' '/')"
case "$fpu" in
  //*) block "UNC/network write path ($fp) — never in-repo" ;;
esac
fpn="$(printf '%s' "$fpu" | tr -s '/')"

# NTFS alternate data streams: '.env::$DATA' and 'private.key::$DATA' write the file's own
# contents, and 'a.ts:x' a hidden stream, while their text ends in neither a secret suffix nor
# a .git segment. A colon is legal only as the drive letter (C:/...) at the very start; refuse
# any other, BEFORE the suffix tests.
fpd="$fpn"
case "$fpd" in [A-Za-z]:*) fpd="${fpd#??}" ;; esac
case "$fpd" in
  *:*) block "colon in write path ($fp): NTFS alternate data streams are refused" ;;
esac

# Windows strips trailing dots and spaces from every path segment, so '.git./config',
# '.git /config' and '.env ' resolve to the protected files while their text matches none
# of the patterns below. Refuse any segment that ends in a dot or a space, BEFORE the .git
# and secret checks. This also refuses '.' and '..'.
case "$fpn" in
  *./*|*' '/*|*.|*' ') block "path segment ending in a dot or a space ($fp): Windows would strip it" ;;
esac

# protected <lower-cased path> <label>: secret files, VCS internals, .mcp.json and the harness
# itself. Matched on the PATH only, CASE-INSENSITIVELY (Windows and macOS filesystems are
# case-insensitive), with .git matched as a whole path segment, including at the start of a
# relative path. Called twice: on the path as spelled, and on the path it RESOLVES to.
protected() {
  case "$1" in
    *.env|*.env.*|*.pem|*.key|*id_rsa*|*id_ed25519*) block "writing a secret file ($2)" ;;
    .git|.git/*|*/.git|*/.git/*)                     block "writing inside .git internals ($2)" ;;
    .mcp.json|*/.mcp.json) block "writing .mcp.json ($2) — this harness ships no MCP server (D-014)" ;;
  esac
  # The harness itself (see harness_edit_allowed in _lib.sh).
  harness_edit_allowed && return 0
  case "$1" in
    .claude/hooks|.claude/hooks/*|*/.claude/hooks|*/.claude/hooks/*|.codex/hooks|.codex/hooks/*|*/.codex/hooks|*/.codex/hooks/*|.codex/hooks.json|*/.codex/hooks.json|.githooks|.githooks/*|*/.githooks|*/.githooks/*) \
      block "writing a safety/git hook ($2) — the harness is read-only to the agent (human: HARNESS_EDIT=1)" ;;
    .claude/settings.json|*/.claude/settings.json|.claude/settings.local.json|*/.claude/settings.local.json) \
      block "writing Claude settings ($2) — the harness is read-only to the agent (human: HARNESS_EDIT=1)" ;;
    .claude/state/cache|.claude/state/cache/*|*/.claude/state/cache|*/.claude/state/cache/*) \
      block "writing harness state ($2) — the review receipt is written only by scripts/codex-review.sh" ;;
    scripts/codex-review.sh|*/scripts/codex-review.sh|scripts/security-scan.sh|*/scripts/security-scan.sh|scripts/smoke-perms.sh|*/scripts/smoke-perms.sh|scripts/smoke-perms.ps1|*/scripts/smoke-perms.ps1|scripts/personal-paths.mjs|*/scripts/personal-paths.mjs) \
      block "writing a gate script ($2) — the harness is read-only to the agent (human: HARNESS_EDIT=1)" ;;
  esac
  return 0
}
fpl="$(printf '%s' "$fpn" | tr '[:upper:]' '[:lower:]')"
protected "$fpl" "$fp"

# '..' segments would defeat the prefix containment check below — refuse outright.
case "$fpn" in
  */../*|*/..|../*|..) block "path traversal ('..') in write path ($fp)" ;;
esac

# Containment: an absolute path must live inside the repo. No other exceptions: a path that
# merely CONTAINS /sessions/ or /mnt/ (e.g. /outside/sessions/x) used to pass, which let any
# out-of-repo write through. Matched on the normalised path so backslash-led (UNC) forms
# count as absolute too.
case "$fpn" in
  /*|[A-Za-z]:*)
    rootn="$(printf '%s' "$root" | tr '\\' '/' | tr -s '/')"
    case "$fpn" in
      "$rootn"/*|"$rootn") : ;;
      *) block "write to '$fp' is outside the project root ($root)" ;;
    esac
    ;;
esac

# The checks above read the TEXT. A link or junction inside the repo can still point out of it,
# and a relative path is relative to the project root, not to the hook's working directory.
# payload.mjs resolves the target against the root, realpaths its nearest existing ancestor
# (links and junctions followed) and blocks unless the result is inside the realpathed root.
# Anything it cannot resolve blocks. It prints the resolved path relative to the root, and the
# protected-path rules run once more on that: a junction named 'notes' that points at
# .claude/hooks is still .claude/hooks.
parse_payload contain "$root"
[ -z "$PARSED" ] || protected "$PARSED" "$fp, which resolves to $PARSED"

allow
