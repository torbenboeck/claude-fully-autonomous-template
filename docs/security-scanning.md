# Security scanning — secrets, SAST, SCA

The "never commit red" gate covers tests, typecheck, lint/build and an adversarial
review. None of those look for a hardcoded credential or a known-vulnerable dependency.
That matters more here than in ordinary development, for two reasons:

- **`pre_tool_write.sh` only blocks writes to secret *paths*** (`.env`, `*.pem`, `*.key`).
  An API key pasted into `src/Foo.cs` passes straight through.
- **Nobody reads the diff.** In an unattended run the loop implements, self-verifies,
  reviews and commits with no human in the turn. The scanner is the last thing between
  "the agent wrote a token into a source file" and "the token is in git history forever" —
  and local-only is no protection: history is permanent, and the moment a project opts
  into GitHub the leak becomes real.

## Where each scan runs, and why there

| Scan | Runs at | Rationale |
|---|---|---|
| **Secrets** | git `pre-commit` hook | Fast, and a leaked credential is the one finding that cannot be undone after the fact. A hook cannot be forgotten by a prompt. |
| **SAST** (your code) | `/verify`, `/deploy` | Semgrep takes tens of seconds. Running it on every one of 60 iterations taxes the loop for findings that are not usually iteration-local. |
| **SCA** (dependencies) | `/verify`, `/deploy` | Dependencies change rarely; models suggest outdated or wrong versions, so the check matters — just not per commit. |

## Wiring it up

`scripts/security-scan.sh` is backend-agnostic, exactly like `scripts/codex-review.sh`:
you supply the command, the script enforces the contract and prints a deterministic final
line (`SCAN: PASS` / `SCAN: FAIL` / `SCAN: SKIPPED`).

### Option A — Docker (one install, covers all three)

Start Docker Desktop and you are done: with `SECRET_SCAN_CMD` / `SAST_CMD` / `SCA_CMD`
unset, the script falls back to these, and only if the Docker daemon actually answers:

```bash
docker run --rm -v "$PWD:/src" ghcr.io/betterleaks/betterleaks:latest dir /src -v
docker run --rm -v "$PWD:/src" semgrep/semgrep semgrep scan --config=auto --error --quiet /src
docker run --rm -v "$PWD:/src" aquasec/trivy fs --severity HIGH,CRITICAL --exit-code 1 --quiet /src
```

Two details the copy-paste versions usually get wrong:

- **`--error` (semgrep) and `--exit-code 1` (trivy) are load-bearing.** Both tools exit 0
  on findings by default. Without those flags the gate reports success forever.
- **Git Bash mangles the bind mount.** MSYS rewrites both `$PWD` and the in-container
  `/src` argument, so the container silently scans the wrong directory. The script detects
  MINGW/MSYS/Cygwin, uses `pwd -W` for the host side and sets `MSYS_NO_PATHCONV=1`.

First run pulls a few hundred MB of images. One-off.

### Option B — native binaries

Set the env vars in your shell profile:

```bash
export SECRET_SCAN_CMD='betterleaks dir . -v'
export SAST_CMD='semgrep scan --config=auto --error --quiet .'
export SCA_CMD='trivy fs --severity HIGH,CRITICAL --exit-code 1 --quiet .'
```

On Windows, `trivy` installs cleanly (`winget install AquaSecurity.Trivy` or scoop).
Semgrep is effectively a Linux/macOS tool — run it through Docker or WSL rather than
fighting a native install.

### Enable the pre-commit hook

```bash
bash scripts/security-scan.sh --install-hook
```

That sets `git config core.hooksPath .githooks`, so the hook is **version-controlled and
travels with the repo** rather than sitting in an untracked `.git/hooks/`. Run it once per
clone. Verify with `git config core.hooksPath`.

`--no-verify`, `git commit -n` (in any flag cluster) and any attempt to override or change
`core.hooksPath` are blocked by `.claude/hooks/pre_tool_bash.sh`, so the agent cannot route
around the hook when a scan is inconvenient. `scripts/smoke-perms.sh` fails when
`core.hooksPath` is not `.githooks`, and the loop drivers run it first — a fresh clone
cannot start an unattended run with the commit gates switched off.

### Add the slow scans to `verification.md`

Two rows in the acceptance table, so `/verify` runs them and the `DONE` signal depends on
them:

```markdown
| 4 | No high/critical dependency vulnerabilities | `bash scripts/security-scan.sh --deps` |   |   |
| 5 | No SAST findings in own code | `bash scripts/security-scan.sh --code` |   |   |
```

## Strictness

Exit codes of `scripts/security-scan.sh`:

| Exit | Final line | Meaning |
|---|---|---|
| 0 | `SCAN: PASS` | every requested scan ran and found nothing |
| 1 | `SCAN: FAIL` | findings |
| 2 | `SCAN: FAIL` | `SECURITY_SCAN_STRICT=1` and a requested scanner was unavailable |
| 3 | `SCAN: SKIPPED` | a requested scanner was unavailable (non-strict) |

"Did not run" is deliberately **not** exit 0, so no caller can mistake it for a pass:
`/verify` records exit 3 as `⏸` (which blocks `DONE` unless explicitly waived), `/deploy`
stops and asks, and the `pre-commit` hook warns loudly and lets the commit through — the
harness never hard-depends on Docker being up for an interactive commit.

For an unattended run that is not good enough, so the loop drivers (`ralph.sh`,
`ralph.ps1`, `run-supervised.sh`) default to

```bash
export SECURITY_SCAN_STRICT=1
```

and refuse to start when no secret scanner is available (`security-scan.sh --check`). Now
an unavailable scanner is a failure (exit 2) rather than a silent no-op — a gate that
quietly did nothing is worse than no gate, because you believe it ran. To run a loop
unscanned anyway, say so explicitly: `SECURITY_SCAN_STRICT=0 bash scripts/ralph.sh`.

## .NET: lockfiles are a prerequisite for SCA

Trivy (like most SCA scanners) needs lockfiles to resolve .NET dependencies to exact
versions. Without them it finds nothing and reports clean. Add to `Directory.Build.props`:

```xml
<PropertyGroup>
  <RestorePackagesWithLockFile>true</RestorePackagesWithLockFile>
</PropertyGroup>
```

Commit the generated `packages.lock.json` files. This is already in
`templates/runtimes/dotnet.md`.

## What the loop may and may not do with findings

Stated as an invariant in `CLAUDE.md`, repeated here because it is the part that decays:

- A **secret finding is never waived and never deferred** — not to `docs/backlog.md`, not
  with a `[PROVISIONAL]` decision. Rotate the credential, remove it from the working tree,
  and if it already reached a commit, say so in the escalation rather than quietly
  rewriting history.
- The scanners join tests, hooks, `.claude/settings` and the review gate on the list of
  things the loop **must never weaken to make something pass** — no suppression comments,
  no `--severity` downgrades, no ignore files added mid-task to clear a finding.
