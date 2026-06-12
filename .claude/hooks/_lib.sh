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
# To BLOCK, print a reason to stderr and `exit 2`. `exit 0` allows. Dependency-light
# (bash + grep) so it runs anywhere bash runs (Git Bash/WSL/macOS/Linux).

set -uo pipefail

read_stdin() { cat -; }

# Lowercased, whitespace-collapsed copy for robust substring matching on raw JSON
# (so we don't depend on jq/python being installed).
normalize() { tr '[:upper:]' '[:lower:]' | tr -s '[:space:]' ' '; }

block() { echo "BLOCKED by fully-autonomous-template safety hook: $1" 1>&2; exit 2; }
allow() { exit 0; }

project_root() { echo "${CLAUDE_PROJECT_DIR:-$PWD}"; }
