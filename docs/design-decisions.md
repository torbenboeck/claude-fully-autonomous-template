# Design decisions -- claude-automation-template

This file documents *why* the template is the way it is. It is **template-scoped**: `/init-project` deletes it from rendered projects (the rendered project's `docs/architecture/decision-log.md` is what survives). Update this when you change the template itself.

## D-001 -- `/init-project` is the entry point, not CLAUDE.md

**Considered alternatives:**
- A "first-run protocol" inside `CLAUDE.md` ("if `state.json` doesn't exist, run the interview").
- A `BOOTSTRAP.md` the user reads themselves.

**Chosen:** A slash command (`/init-project`) is the primary entry point. `BOOTSTRAP.md` exists as a passive sign-post that Claude reads and steers from. CLAUDE.md has a brief mention of the protocol as a safety net.

**Why:** CLAUDE.md is passive context -- Claude doesn't execute it. Relying on "Claude reads CLAUDE.md and follows the if-not-initialized branch" is disciplinarian, not mechanical. A slash command is a mechanical trigger. Slash commands also surface in `/help` so the user can find it.

## D-002 -- Template ships as a separate repo, not a slash command in `~/.claude/`

**Considered alternatives:**
- Put `/init-project` in `~/.claude/commands/` and have it create the new project files from inline templates.
- Use a `claude-project-init` npm package or similar.

**Chosen:** A real folder template that gets cloned via `new-from-template.ps1`.

**Why:**
- Easier to read and modify -- the templates are real files in a folder, not strings inside a markdown script.
- Each new project gets a clean fork point -- the template can evolve without breaking already-bootstrapped projects.
- `new-from-template.ps1` records the template's commit hash so you can later check "what version of the template did this project start from".

## D-003 -- Forwards-compatibility with global `~/.claude/`

**Chosen:** Template assumes a global harness exists (`pre_tool_bash.sh`, `pre_tool_write.sh`, `_lib.sh`, slash commands). Template's `.claude/` only contains project-scoped additions.

**Why:**
- DRY -- no duplication of cross-project rules.
- The global harness can evolve without breaking existing projects.
- Project-scoped `.claude/settings.json` only declares project-specific deny/ask (force-push, etc.).

**Cost:** Templates aren't portable to machines without the global harness. Mitigation: documented in `README.md`. If portability matters later, add a `--standalone` flag to `new-from-template.ps1`.

## D-004 -- `verification.md`'s last non-empty line is the literal `DONE`

**Chosen:** The Ralph exit signal is "the **last non-empty line** of `verification.md` is exactly `DONE`". No timestamp, no emoji, no "DONE!".

**Why:**
- Trivially testable in any shell (`awk 'NF{line=$0} END{print line}'` or PowerShell equivalent).
- Self-documenting -- when the file ends with DONE, the project is verified-complete.
- Hard to accidentally trigger -- Claude doesn't write "DONE" lightly because the convention is exclusively the verify-pass signal.

**Why "last non-empty line" and not just "anywhere in the file":** earlier `grep -q "^DONE$"` was too loose -- a stale DONE from an old run summary block would exit the loop prematurely. The last-line check matches the documented contract.

**Pitfall:** If `/verify` is buggy and writes `DONE` while criteria fail, Ralph exits prematurely. Mitigation: `/verify` removes any existing `DONE` line before re-evaluating; only writes a new one if all green.

## D-005 -- Idempotent injection in vanilla-html runtime

Borrowed from `i-a-number`. When a builder script regenerates parts of an HTML file:

- Use anchor comments (`<!-- @@ENGINE_START@@ -->` / `<!-- @@ENGINE_END@@ -->`).
- The injection function (`replaceRegion`) finds and replaces the whole region.
- One-shot placeholders (regex-once) are forbidden -- they break on re-run.

**Why:** Single-file HTML projects often need code-generation passes. Without idempotent injection, the second run silently leaves the file in a broken state.

## D-006 -- PAT env-var naming includes project prefix

**Chosen:** `<PROJECT_UPPER>_GITHUB_PAT` rather than `GITHUB_PAT`.

**Why:**
- Multiple vibe-projects coexist; each needs its own PAT scoped to its own repo.
- One PAT leak doesn't compromise others.
- `gh auth status` still works at the user level, so `gh` CLI is unaffected -- the env var is exclusively for the MCP server's `${...}` substitution.

## D-007 -- Multi-runtime via interview, not via flags

**Considered alternatives:**
- One template per runtime (`claude-automation-template-node`, `-dotnet`, etc.).
- `new-from-template.ps1 --runtime=node` flag.

**Chosen:** Single template, interview asks for runtime.

**Why:** Most of the harness is runtime-agnostic. The only runtime-specific parts are the `templates/runtimes/<name>.md` snippet and a few `.gitignore` lines. Splitting into N templates would mean N copies of the slash commands, scripts, docs -- high maintenance cost for low benefit.

**Cost:** Template is slightly larger and has dead snippets per project. Mitigation: post-init cleanup deletes `templates/` entirely.

## D-008 -- Free-text questions get a confirmation echo

The interview uses `AskUserQuestion` which is multiple-choice plus "Other". For Q2 (description), Q8 (forbidden patterns), Q9 (goal), the user picks "Other" and types. The slash command then paraphrases the input back before storing it.

**Why:** People mistype. The confirmation step catches it.

## D-009 -- `/init-project` deletes itself on completion

After successful rendering, `render-init.ps1` removes `/init-project`, `templates/`, `BOOTSTRAP.md`, `docs/interview-questions.md`, `docs/design-decisions.md`, `scripts/render-init.ps1`, `scripts/new-from-template.ps1` from the rendered project. They served their purpose.

**Why:** Rendered projects should look like *projects*, not like a half-rendered template. Leftover scaffolding is noise that confuses both humans and future Claude sessions reading the project.

**Cost:** Cannot easily re-run init on the same project. Mitigation: `new-from-template.ps1` is cheap -- start fresh if you need to.

## D-010 -- Opt-in MCP, not always-on

**Chosen:** Ask explicitly at interview (Q6b). Default depends on user -- no automatic.

**Why:** GitHub MCP requires Docker Desktop running. For a quick vibe-project you may not want that overhead. Letting the user opt in keeps the template lightweight while still making the upgrade path one-click later.

## D-011 -- Render is a deterministic PowerShell script, not a markdown instruction

**Considered alternatives:**
- `/init-project` does all rendering itself (the original v1 approach -- Claude reads templates, substitutes, writes files).
- Use a Python or Node script.

**Chosen:** `scripts/render-init.ps1` does the rendering. `/init-project` does the interview only and writes `.claude/state/init-answers.json`, then invokes the script.

**Why:**
- **Atomicity.** The script renders to a `.claude/state/init-stage/` directory, validates no leftover `{{...}}` placeholders and that JSON files parse, then atomically moves files into the project root. Claude's markdown instructions can't enforce "abort before partial write" reliably.
- **Reproducibility.** A script makes the same output for the same answers. Claude's freelance interpretation does not.
- **Testability.** `scripts/test-template.ps1` calls the renderer against synthetic answers -- regressions get caught automatically.
- **PowerShell over bash.** Primary user is on Windows; PowerShell Core runs cross-platform anyway.

**Cost:** One more file to maintain. Worth it.

## D-012 -- `PAT_ENV_REF` is a derived var, not a wrapped placeholder

The `.mcp.json` template needs to emit `"${MY_APP_GITHUB_PAT}"` for the MCP server's env-var substitution. The naive way is to write `"${{{PAT_ENV_VAR}}}"` in the template and let substitution produce the right thing. But `{{X}}`-style placeholder replacement on a string like `${{{X}}}` consumes one brace pair on each boundary, yielding `${VALUE}` -- which looks correct but breaks JSON when the value contains internal braces, and breaks the template author's mental model.

**Chosen:** The renderer derives a separate `PAT_ENV_REF` var equal to the full `${VALUE}` string. The template writes `"{{PAT_ENV_REF}}"` -- one placeholder, no nested braces, unambiguous.

**Why:** Caught by the smoke test before shipping. The fix is documented here so the next refactor doesn't reintroduce the brace-wrapping pattern.

## Open template-level questions

- **License file generation.** `public` repo visibility doesn't auto-create `LICENSE`.
- **Re-init flow.** No clean way to update an already-initialized project to a newer template version.
- **A `render-init.sh` companion.** Currently PowerShell-only.
