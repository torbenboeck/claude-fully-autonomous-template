---
description: Build the project and ship it as a versioned, runnable artifact under deploy/<version>/ and deploy/latest/. No PR — just a folder you can run from.
argument-hint: <patch | minor | major | X.Y.Z>
---

# /deploy — versioned, runnable folder (no PR)

Mechanical only: version bump + rebuild + copy artifacts into `deploy/<version>/`
and re-point `deploy/latest/`. No new code changes, no PR. The output is a
self-contained folder the user can open/serve directly.

If `$ARGUMENTS` is empty, ask which bump (patch / minor / major / specific X.Y.Z).
Recommend minor if a feature shipped, patch if only bug fixes.

VERSION: $ARGUMENTS

## 1. Preflight — verify conventions
- Working tree must be clean. If not, stop and ask.
- Confirm the project's deploy convention exists:
  - A version source-of-truth (`package.json` / `pyproject.toml` / `Directory.Build.props`).
  - A build command whose `prebuild`/pretask runs the **test suite** as a gate.
  - A build output dir (e.g. `dist/`).
  - A `deploy/` folder where versioned artifacts live as `deploy/<version>/`.
- If any are missing, **stop and ask** how this repo deploys. Read `CLAUDE.md` for
  deploy-specific conventions (asset paths, custom steps).

## 2. Decide target version
- `patch`/`minor`/`major` → compute next from the version source-of-truth.
- `X.Y.Z` → use literally. Empty → ask, with semver guidance.

## 3. Bump version
- Edit the single version source-of-truth. Never edit a version baked into a built
  artifact directly.

## 4. Build (tests + security scans are the gate)
- Run the build. Its pretest/prebuild step runs the suite — a red suite blocks the
  deploy entirely. Never bypass.
- Run `bash scripts/security-scan.sh --code --deps` (SAST + SCA). Exit 1 (`SCAN: FAIL`)
  blocks the deploy. Exit 3 (`SCAN: SKIPPED` — no scanner available) is **not** a pass:
  stop and ask the user whether to ship unscanned, and say so in the report.
- If the project injects the version into the build, grep the built file to confirm
  the new version is present. If not reflected, stop and investigate.

## 5. Produce the artifact
- Copy the build output into `deploy/<version>/` (entry file, assets, configs).
- Write `deploy/<version>/version.txt` with the version string.
- Re-point `deploy/latest/` to the new version:
  - Prefer a **plain copy** (most portable, no symlink hazards).
  - If you use a junction/symlink on Windows, see the hazard check in step 6.

## 6. Verify the artifact
- `test -f deploy/<version>/<entry-file>` (e.g. `index.html`).
- `cat deploy/<version>/version.txt` matches target; `deploy/latest/version.txt` matches.
- Entry files byte-equal: `diff deploy/<version>/<entry-file> deploy/latest/<entry-file>` (empty).
- If `deploy/latest` is a junction/symlink and this repo uses local git, ensure it's
  not staged as a symlink: `git ls-files -s deploy/latest | awk '$1=="120000"'` must be
  empty. If it isn't, **stop** — replace the junction with a plain copy.

## 7. Commit locally (optional but recommended)
- Local-only projects have no remote; respect the hosting invariant in CLAUDE.md. If you track `deploy/` in git, stage **explicit paths
  only** (never `git add -A`): the version source-of-truth, `deploy/<version>/`,
  `deploy/latest/`. Verify `git status --short` matches the expected set, then commit
  `chore(release): v<version> — <one-line summary>`. Never force-push; local-only projects don't push at all.

## 8. Report
- Print how to run it: open `deploy/latest/index.html`, or `npx serve deploy/latest`
  (web). For native, point to the Capacitor build steps in `docs/DEPLOYMENT.md` if present.

## Hard rules
- Never bump version without a passing build (tests green) and a security scan that
  either passed or was explicitly accepted as skipped by the user.
- Never use `git add -A` — explicit paths only.
- Prefer a plain copy for `deploy/latest/`; if a symlink, verify it's not staged as one.
- Never rewrite history. Local-only projects never push or add a remote; GitHub-opt-in
  projects may push (plain push only).
- If conventions are missing, stop and ask — don't guess.

## Relationship with /ship
`/ship` lands features (implement → Codex review → local commit). `/deploy` cuts a
runnable release folder. Keep them separate; `/ship` never auto-triggers `/deploy` —
the version-bump decision is the user's call about what's accumulated on `main`.
