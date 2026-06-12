---
description: Render current project state — progress on tasks.md and verification.md, and recent local commits.
---

# /status — current project state

Show a concise snapshot of where the project is. Read-only.

## Procedure

1. Read `tasks.md` and count:
   - Total tasks (`^- \[[ x~]\]`), Completed (`- [x]`), Pending (`- [ ]`),
     In-progress (`- [~]`). Also count the `## Done` section.
2. Read `verification.md`:
   - Is the last non-empty line exactly `DONE`? → verification complete.
   - Else count rows by Status (✅ pass, ❌ fail, ⏸ skip, empty = unrun).
3. Local git (local-only by default; a remote exists only if the project opted into GitHub):
   - `git log --oneline -5` (recent commits), current branch, `git status --short`
     (dirty/clean).
4. Render:

```
# <project> — status

Branch: <branch> (local)  •  Working tree: <clean|dirty>

## tasks.md
- Total: <T>  •  Done: <D>  •  Pending: <P>  •  In-progress: <I>

## verification.md
- Acceptance criteria: <pass>/<total> passing
- Verification status: <DONE | IN PROGRESS>

## Recent commits
<git log --oneline -5>

## Next unchecked task
> <first `- [ ]` line from tasks.md, or "(none)">
```

## Constraints
- Read-only. Never modify any file.
- Honest counts — if a regex doesn't match, say "could not parse".
- No nag. Don't append "you should now…" unless asked.
