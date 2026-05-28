# CLAUDE.md — claude-automation-template (uninitialized)

This file is a stub. The project hasn't been initialized yet.

## First-run protocol

If `.claude/state/initialized.json` does **not** exist:

1. Read `BOOTSTRAP.md`.
2. Tell the user to run `/init-project`.
3. Do not perform any other work until initialized.

If `.claude/state/initialized.json` **does** exist: this file should already have been replaced by the project-specific `CLAUDE.md` rendered from `templates/CLAUDE.md.template`. If you see this stub *and* the state file exists, something went wrong during init — stop and ask the user.

## Global harness assumption

This template assumes a global `~/.claude/` is set up with:

- Hooks: `pre_tool_bash.sh`, `pre_tool_write.sh`, `_lib.sh`
- Slash commands: `/format`, `/lint`, `/test`, `/status`, `/explain`
- Skills: `generate-adr` and personal skills

Do **not** redefine these at the project scope. The `.claude/settings.json` here only adds project-relevant deny/ask rules.

## Why this file is so short

The whole point of this template is to defer all project-specific context to the interview. Until you know runtime, scope, and constraints, there's nothing useful to put in `CLAUDE.md` — and bloating it pre-interview just trains bad reflexes.
