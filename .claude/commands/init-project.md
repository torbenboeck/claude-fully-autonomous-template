---
description: Run the project-initialization interview, hand off to render-init.ps1 to materialize templates atomically, then commit and (if applicable) wire GitHub.
---

# /init-project — interview + deterministic render

You are about to convert a freshly-cloned `claude-fully-autonomous-template` into a real project. Your job is **the interview**. The actual template rendering is done by `scripts/render-init.ps1` — a deterministic PowerShell script that you invoke after the interview completes. This split exists because Claude is good at asking questions but bad at atomic file operations; the script gets the latter right by construction.

## Preconditions

1. **Check state.** If `.claude/state/initialized.json` already exists, tell the user the project is already initialized and ask whether to re-run (which will overwrite project files). Default: stop.
2. **Verify scaffolding.** Confirm these all exist: `templates/`, `templates/runtimes/`, `scripts/render-init.ps1`, `docs/interview-questions.md`. If any are missing, stop and report.
3. **Confirm working directory.** `pwd` should be the project root, not a subfolder.

## Interview — ask one question at a time via AskUserQuestion

Use `docs/interview-questions.md` as the canonical list. Summary:

| # | Question | JSON key | Notes |
|---|---|---|---|
| 1 | Project name (kebab-case) | `PROJECT_NAME` | Validates `^[a-z][a-z0-9-]{1,}[a-z0-9]$` |
| 2 | One-paragraph description | `PROJECT_DESCRIPTION` | 1-3 sentences, paraphrase back |
| 2b | App or game? | `PROJECT_KIND` | `app` (default) / `game` — game keeps the engine/asset track |
| 3 | Primary runtime | `RUNTIME` | `node` / `dotnet` / `python` / `vanilla-html` / `godot` / `other` |
| 4 | Test strategy | `TEST_STRATEGY` | `framework-with-CI` / `framework-no-CI` / `no-tests-vibe` |
| 5 | GitHub or local-only? | `GIT_HOST` | `github` / `local` |
| 6a | (if github) Repo visibility | `REPO_VISIBILITY` | `private` / `public` |
| 7 | Use Ralph loop autonomously? | `USE_RALPH` | `yes` / `no` |
| 8 | Forbidden patterns (free-text) | `FORBIDDEN_PATTERNS` | Multi-line; "none" acceptable |
| 9 | Goal in one sentence | `PROJECT_GOAL` | Paraphrase back |

**Hard rules:**
- One AskUserQuestion per question, 2–4 distinct options each.
- Free-text questions (Q2, Q8, Q9): present 2–3 spectrum options so the user has a nudge, then capture the typed input from "Other".
- Paraphrase back the typed text for Q2, Q8, Q9 before storing — catches mistypes.
- If `RUNTIME = other`, warn the user that bootstrap is on them and CI/runtime quickstart will be a TODO stub.
- If `GIT_HOST = local`, skip Q6a and Q6b entirely. Do not put their keys in the JSON.
- Q10 (ship/deploy mode) is retired -- `/ship` and `/deploy` are kept in every project; do not ask.

## After the interview — write the answers file

Write the collected answers to `.claude/state/init-answers.json` (create the folder if missing). Shape:

```json
{
  "PROJECT_NAME":        "...",
  "PROJECT_DESCRIPTION": "...",
  "PROJECT_KIND":        "app | game",
  "RUNTIME":             "node | dotnet | python | vanilla-html | godot | other",
  "TEST_STRATEGY":       "framework-with-CI | framework-no-CI | no-tests-vibe",
  "GIT_HOST":            "github | local",
  "REPO_VISIBILITY":     "private | public",
  "USE_RALPH":           "yes | no",
  "FORBIDDEN_PATTERNS":  "...",
  "PROJECT_GOAL":        "..."
}
```

`REPO_VISIBILITY` is only included when `GIT_HOST = github`.

Then **show the full JSON back to the user** and ask for explicit confirmation before invoking the script. If the user wants to change anything, edit the JSON and re-show. Do not invoke the script without confirmation.

## Invoke the renderer

```bash
pwsh ./scripts/render-init.ps1
```

The script handles:

- Validating the answers JSON.
- Rendering all templates into a `.claude/state/init-stage/` directory.
- Validating no leftover `{{...}}` placeholders and that any rendered JSON parses.
- Atomically moving the staged files into the project root.
- Conditional renders: `docs/architecture/decision-log.md` if `GIT_HOST=github`; `.github/workflows/ci.yml` if `TEST_STRATEGY=framework-with-CI` AND `GIT_HOST=github`; `art/style.md` + `art/assets.json` if `PROJECT_KIND=game`.
- Game/app track: `PROJECT_KIND=app` removes the game-only files (`docs/engine-selection.md`, `docs/asset-pipeline.md`, `docs/worked-example.md`, `scripts/gen-image.*`, `scripts/validate-assets.mjs`, `examples/`) and strips the GAME-SECTION from `CLAUDE.md`.
- Hosting sections: exactly one of LOCALONLY-SECTION / GITHUB-SECTION survives in `CLAUDE.md`; for `GIT_HOST=github` the plain-`git push` block in `.claude/hooks/pre_tool_bash.sh` is relaxed (force-push stays blocked).
- Appending the runtime snippet to `CLAUDE.md`.
- Building a runtime-aware `.gitignore` (runtime snippet is the single source of truth — no commented blocks to uncomment).
- If `USE_RALPH=no`: removing `scripts/ralph.{sh,ps1}`, `.claude/commands/ralph.md`, and the RALPH section from `CLAUDE.md`.
- Cleanup: removing `BOOTSTRAP.md`, `templates/`, `docs/interview-questions.md`, `docs/design-decisions.md`, `.claude/commands/init-project.md`, `scripts/render-init.ps1`, `scripts/new-from-template.ps1`, `scripts/test-template.ps1`, and the answers JSON.
- Writing `.claude/state/initialized.json`.

**If the script exits non-zero, stop.** The script aborts before touching the project root if anything fails validation, so a non-zero exit means the project is still in template state. Report the script's stderr verbatim to the user.

## Git init (after render succeeds)

Run these in order:

```bash
git init -b main
bash scripts/security-scan.sh --install-hook
git add .
git commit -m "chore: initialize from claude-fully-autonomous-template"
```

`--install-hook` points git at the committed `.githooks/` directory, which is what turns on
the secret scan and the review receipt. Run it exactly as written: the safety hook blocks
any command that names the hooks-path setting directly. `scripts/smoke-perms.sh` fails
until this has been done, so an unattended run cannot start without the commit gates.

The hook install is per-clone, not per-repo-content, so it must run here -- and before the
first commit, so nothing can land unscanned. It degrades to a warning when no scanner is
configured (see `docs/security-scanning.md`); it never blocks initialization.

If git operations fail (e.g. user already has commits), report and ask before continuing — do not silently retry.

## GitHub setup (if `GIT_HOST = github`)

Tell the user verbatim:

> To finish GitHub setup, open a PowerShell window in this folder and run:
> ```
> .\scripts\setup-github.ps1 -ProjectName <PROJECT_NAME> -Visibility <REPO_VISIBILITY>
> ```
> The script creates the GitHub repo and pushes the first commit using your existing `gh` auth. No token is provisioned -- the agent reads GitHub through the `gh` CLI. When it finishes, come back here.

Then **wait** until the user confirms it's done.

## Final report

When everything is complete, show the user:

```
Initialized as <PROJECT_NAME>.

Next steps:
1. Read the rendered CLAUDE.md — confirm it reflects what you want.
2. Read plan.md and tasks.md — refine the first 3–5 tasks so Ralph has good first work.
3. (If Ralph) Type /ralph to start the autonomous loop.
4. (Always) Type /status anytime to see progress against verification.md.
```

## Constraints

- **Never run `pwsh render-init.ps1` without showing the answers JSON for confirmation.** The script is deterministic but acts on user input — confirm the input first.
- **Never edit rendered files in this command.** Anything that needs to land in a project file must come from the answers JSON or the templates. Bugs in templates get fixed in the template repo, not in the rendered project.
- **Never provision credentials.** GitHub setup is handled exclusively by `setup-github.ps1`, which uses the user's existing `gh auth` and creates no token. Do not add an MCP server, a PAT, or any other standing credential (ADR-003).
- **Never proceed past a failing step.** A failed render means the project is half-stub, half-rendered, which is the worst possible state to leave it in. The script defends against this by staging first, but if you somehow get there, restore from git or re-clone the template.
- **Free-text questions get a confirmation echo.** Paraphrase Q2, Q8, Q9 back before storing.
