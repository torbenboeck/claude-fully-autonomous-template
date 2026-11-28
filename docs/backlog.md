# Backlog — deferred, non-blocking items

Items the autonomous loop chose to DEFER rather than block on: non-critical, reversible
later without large blast-radius, and not blocking other tasks. Newest first. Each entry:
task id · the finding · why it was safe to defer · suggested fix. Review these with the
human at the end alongside docs/decisions.md.

(CRITICAL items — correctness, determinism, security, rules fidelity, invalid a11y
markup — are never deferred here; they are fixed or escalated.)

---

## Harness tooling

_(These entries are about the template's own hooks and review script, not about a project built
from it. Delete this section when you start a project from the template.)_

- **Shell spellings the Bash hook does not model.** The hook is a tripwire (D-004, D-021) and
  `scripts/smoke-perms.sh` is its contract. Stop rule: a newly found bypass is a blocker only if
  it breaks a smoke case or is a spelling an agent would plausibly type by accident. Anything
  else is logged here. Known: the upload rules for `curl` read the command with its case kept
  but its quotes in place, so `curl -""F` is not seen as `-F`.
- **The last independent review of the hook port ended in FAIL.** Three rounds on 28 November
  2026 found six defects, all fixed with tests. The fixes themselves have not been reviewed by
  the independent reviewer. Run one review as ordinary maintenance.
- **The PowerShell scripts are checked less than the bash ones.** `ralph.ps1`, `render-init.ps1`
  and `smoke-perms.ps1` have no automated test beyond text assertions.
- **Refused constructs cost legitimate commands.** Brace expansion (`mkdir -p src/{a,b}`),
  `$'...'` quoting, a variable as the command name and a download piped into a `( )` group are
  blocked outright. Write them out. A commit message that contains one of them has to come from
  a file (`git commit -F`).
- **Writes to a file with more than one hard link are blocked.** The other names of the file
  cannot be checked, so the write hook refuses. Safe, and occasionally in the way.
- **`node` is a hard requirement** of the hooks and the review script (D-021). A project on
  another runtime still needs it on PATH, or `HOOK_NODE` pointing at a binary.
- **Codex's hook contract is assumed, not verified.** `.codex/hooks.json` wires the hooks as
  `bash <hook> || exit 2`, the form Claude Code needs. Which exit codes make Codex block has not
  been checked against its documentation.
- **`scripts/smoke-perms.ps1` covers less than `smoke-perms.sh`.** It was not extended with the
  parser, link and Codex-side cases. Use the bash script as the gate; the loop drivers do.
- **Two reviews started in the same second share a log file name.** `docs/reviews/<timestamp>.md`
  has one-second resolution and the second run overwrites the first. One review at a time is the
  rule anyway (a parallel run also stops on the `tmp/review/summarised` lock).
- **The smoke suite is slow on Windows.** Every case starts bash and node. It takes about half a
  minute on Linux and a couple of minutes in Git Bash on Windows, and the loop drivers run it
  once at start-up.

---

_(no deferred items yet)_
