#!/usr/bin/env bash
# _lib.sh — shared helpers for the fully-autonomous template's safety hooks.
#
# WHY THIS EXISTS (see docs/ralph-loop.md "safety" + docs/autonomous-best-practices.md):
# Ralph and /ship run `claude --dangerously-skip-permissions`. Under that flag the
# permission rules in .claude/settings.json (deny/ask/allow) are BYPASSED. PreToolUse
# *hooks* still fire — so these hooks are the ACTUAL safety net for unattended runs.
# They MUST fail-closed: if anything is uncertain, block.
#
# Hook contract (Claude Code PreToolUse): we read the tool-call JSON from stdin.
# To BLOCK, print a reason to stderr and `exit 2`. `exit 0` allows. ANY OTHER exit code
# is a "non-blocking error" to Claude Code — the tool call goes ahead. Fail-closed
# therefore means: every path out of a hook is 0 or 2, never 1/126/127. Three layers:
#   1. settings.json wires each hook as `bash <hook> || exit 2` (covers a missing bash
#      script, a syntax error, a missing _lib.sh);
#   2. the EXIT trap below turns any unexpected status inside the hook into 2;
#   3. an empty / unparseable payload is blocked rather than waved through.
#
# Hooks PARSE the payload, they do not grep it (docs/design-decisions.md D-021): payload.mjs,
# next to this file, decodes the JSON with node. That makes node a hard requirement of the
# hooks (bash + node); without it they block.

set -uo pipefail

block() { echo "BLOCKED by fully-autonomous-template safety hook: $1" 1>&2; exit 2; }
allow() { exit 0; }

# Any exit status other than 0 (allow) or 2 (block) becomes a block.
trap 'rc=$?; if [ "$rc" != 0 ] && [ "$rc" != 2 ]; then echo "BLOCKED by fully-autonomous-template safety hook: internal hook error (rc=$rc) — failing closed" 1>&2; exit 2; fi' EXIT

read_stdin() { cat -; }

project_root() { echo "${CLAUDE_PROJECT_DIR:-$PWD}"; }

# The harness protects itself: hooks, settings, git hooks, the review/scan gates and the
# review receipt are read-only to the agent. A human maintaining the harness starts Claude
# with HARNESS_EDIT=1 in the environment. The agent cannot set that for itself: hooks
# inherit Claude's environment, not the environment of the command being checked.
harness_edit_allowed() { [ "${HARNESS_EDIT:-0}" = "1" ]; }

# parse_payload <mode> [args]: run payload.mjs on $payload and set PARSED to what it prints.
#   file_path      the write target (tool_input.file_path or notebook_path), decoded
#   contain <root> blocks unless the target resolves inside <root> (links and junctions
#                  followed); prints the resolved path relative to <root>
#   command        the decoded command with its case kept, the same lower-cased, then per simple
#                  command one line as written (quotes removed) and its NORMALISED line(s)
# No node means no parse, so the hook blocks (fail closed); HOOK_NODE may name a node binary.
# Call it directly, never inside $(...): block must exit the hook, not a subshell.
parse_payload() { # mode [args]
  local node_bin="${HOOK_NODE:-node}" rc
  command -v "$node_bin" >/dev/null 2>&1 \
    || block "node not found ('$node_bin'): this hook parses the payload with node and blocks without it. Put node on PATH or set HOOK_NODE to a node binary"
  PARSED="$(printf '%s' "$payload" | "$node_bin" "$HOOK_DIR/payload.mjs" "$@")"; rc=$?
  [ "$rc" -eq 0 ] || block "${PARSED:-payload parse failed (node exit $rc)}"
}
