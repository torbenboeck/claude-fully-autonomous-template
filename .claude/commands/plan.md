---
description: Generate or refine plan.md from the project goal, with task breakdown.
---

# /plan — create or refine plan.md

Takes the project goal (from `plan.md` if it exists, otherwise asks) and produces a tight, Ralph-friendly plan.

## Procedure

1. Read `plan.md` if present. Note the existing goal and any sections.
2. If `plan.md` is empty or stub-only, ask the user (via AskUserQuestion):
   - What is the single most important outcome for this project? (free text)
   - What's the rough scope: small (1 day), medium (a week), large (multi-week)?
   - Are there hard constraints already known? (e.g. "single HTML file", "must run offline", "no DB")

3. Generate a `plan.md` with this structure:

   ```markdown
   # Plan — {{PROJECT_NAME}}

   ## Goal
   {one paragraph — what "done" means}

   ## Scope
   - In scope: ...
   - Out of scope: ...
   - Hard constraints: ...

   ## Phases
   1. **Phase 1 — {name}**: {1-line outcome}
   2. **Phase 2 — {name}**: {1-line outcome}
   3. ...

   ## First tasks (3-5)
   The first concrete tasks that unblock Phase 1. These get copied into `tasks.md`.

   - [ ] T-001 — {action verb + outcome}
   - [ ] T-002 — ...
   ```

4. **Sync to tasks.md.** Append the "First tasks" section as the next unchecked block in `tasks.md`. Do not overwrite existing task lines.

5. Show the user the diff of `plan.md` and `tasks.md`. Ask for confirmation before writing.

## Constraints

- **Tasks are imperative outcomes**, not "research X". A task should be testable: "Add X endpoint", "Make Y deterministic", "Write Z test".
- **Plan is short.** If you can't fit phases in 5-10 lines, the plan is wrong or the scope is too big — split first.
- **No commitments about timing.** Ralph runs until DONE; estimates are not the contract.
- **Refinement is incremental.** Re-running /plan should refine existing sections, not wipe them.
