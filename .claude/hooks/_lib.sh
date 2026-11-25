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
# Dependency-light (bash + tr + sed) so it runs anywhere bash runs (Git Bash/WSL/macOS/Linux).

set -uo pipefail

block() { echo "BLOCKED by fully-autonomous-template safety hook: $1" 1>&2; exit 2; }
allow() { exit 0; }

# Any exit status other than 0 (allow) or 2 (block) becomes a block.
trap 'rc=$?; if [ "$rc" != 0 ] && [ "$rc" != 2 ]; then echo "BLOCKED by fully-autonomous-template safety hook: internal hook error (rc=$rc) — failing closed" 1>&2; exit 2; fi' EXIT

read_stdin() { cat -; }

# Lowercased, whitespace-collapsed copy for robust substring matching on raw JSON
# (so we don't depend on jq/python being installed).
normalize() { tr '[:upper:]' '[:lower:]' | tr -s '[:space:]' ' '; }

project_root() { echo "${CLAUDE_PROJECT_DIR:-$PWD}"; }

# The harness protects itself: hooks, settings, git hooks, the review/scan gates and the
# review receipt are read-only to the agent. A human maintaining the harness starts Claude
# with HARNESS_EDIT=1 in the environment. The agent cannot set that for itself: hooks
# inherit Claude's environment, not the environment of the command being checked.
harness_edit_allowed() { [ "${HARNESS_EDIT:-0}" = "1" ]; }
