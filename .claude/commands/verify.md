---
description: Run acceptance checks against verification.md's table schema, update statuses, and (if all green) write the DONE signal as the last line.
---

# /verify — acceptance pass

Walks `verification.md`'s **Acceptance criteria** table, runs each `Check` cell, updates the `Status` cell, and — if all green — writes the closing `DONE` line that Ralph reads as the exit signal.

## Schema (machine-readable)

`verification.md` must contain exactly one table with these columns:

```
| # | Criterion | Check | Status | Last output |
```

Cells:

- `Check`: either an **executable command** (any shell command — wrapped in backticks) or the literal token `manual`.
- `Status`: one of (empty) | `✅` | `❌` | `⏸` (skipped).
- `Last output`: short excerpt (max 80 chars). Truncate with `…` if longer.

If the file doesn't have a table matching this header, **refuse** and tell the user to fix the schema first. Do not guess.

## Procedure

1. Confirm `verification.md` exists in the project root. If not, refuse and tell the user to create it (re-run `/init-project`, or copy from the source template repo's `templates/`).
2. Read `verification.md`. Locate the table. If the header doesn't match the schema above, refuse.
3. For each row:
   - If `Check` is `manual`: ask the user via AskUserQuestion (pass / fail / skip). Default: skip.
   - Otherwise: extract the command from backticks. Run it (capture stdout/stderr + exit code). Pass iff exit code 0.
   - Mark `Status`: `✅` pass, `❌` fail, `⏸` skipped.
   - Mark `Last output`: first 80 chars of combined stdout/stderr, with leading/trailing whitespace stripped.
4. Update `verification.md` in place — preserve structure, change only `Status` and `Last output` cells (and the Run summary section below).
5. Append a **Run summary** block at the bottom, **above** any existing `DONE` line:

   ```markdown
   ## Run — YYYY-MM-DD HH:MM
   - Passing: N
   - Failing: M
   - Skipped: K
   - Failures:
     - {criterion} — {first 120 chars of Last output}
   ```

6. **DONE signal:**
   - If M = 0 (and the user is satisfied that any K skipped criteria are acceptable): ensure the **last non-empty line** of the file is exactly `DONE`. If a stale `DONE` exists elsewhere, remove it.
   - Otherwise: remove any `DONE` line in the file.
7. Tell the user the result, in one paragraph. If failures, point to the first one.

## Constraints

- **Never invent results.** If a check command fails to run (binary missing, timeout), mark `⏸` skipped with reason in `Last output` — never pass.
- **Never modify Criterion or Check cells** from this command — only Status, Last output, and the Run summary section. To change a criterion, the user edits `verification.md` directly.
- **The DONE line is sacred.** Literal `DONE`, last non-empty line, no trailing punctuation, no whitespace. Ralph reads it via the "last non-empty line equals DONE" check.
- **Idempotent.** Running /verify twice in a row on a passing project should leave `verification.md` in the same state apart from a new Run summary block.
- **Timeout per check:** 60 seconds default. If a check exceeds it, kill and mark `⏸` skipped with reason `timeout`.
