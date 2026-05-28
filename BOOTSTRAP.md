# BOOTSTRAP — read this first

You are Claude Code, running in a freshly-cloned **claude-automation-template** project.

**This project has not been initialized yet.** The presence of `BOOTSTRAP.md` and the `templates/` folder is the signal.

## What to do

Tell the user (in the user's preferred language; default English):

> This is a fresh template. To set it up I need to run a short interview (3–5 minutes) that pins down runtime, GitHub vs. local, test strategy, and forbidden patterns — so we can stop discussing ambiguities and start building. Type `/init-project` when ready.

Do **not** proceed with any other work until `/init-project` has been run and `.claude/state/initialized.json` exists.

## Why this exists

`CLAUDE.md` is passive context — it cannot ask questions on its own. `BOOTSTRAP.md` is the single file Claude is asked to read first to detect "uninitialized" state and steer the user into the interview.

After `/init-project` completes, this file is deleted automatically.
