### Other / unspecified runtime

You picked "other" at init time. The template made no runtime-specific scaffolding decisions.

> **Building a game?** Read `docs/engine-selection.md` first — it covers which engine
> shines for which game type and, crucially, whether a Ralph loop can verify it headlessly.
> For Godot specifically there's a ready snippet at `templates/runtimes/godot.md` (in the
> source template repo — pick `godot` at init time to get it automatically).
> Whatever engine you pick, the test command below MUST run without a display.

**Before doing significant work, fill out:**

- **Bootstrap command(s)** -- what's needed to go from clean clone to runnable code?
- **Test command** -- the single command Ralph runs to verify nothing broke. Must exit non-zero on failure.
- **Build command** (if applicable) -- what produces the deliverable artifact?
- **.gitignore additions** -- anything runtime-specific.

Add these to `CLAUDE.md` under `## Runtime` so they survive the template-scaffolding being deleted.

**If this becomes a recurring runtime**, contribute a new snippet at `templates/runtimes/<name>.md` in the source template repo so the next vibe-project gets it free.

**Bootstrap:**
```
# TODO: fill in
```

**Test command:** `# TODO: fill in`

**.gitignore additions:**
```
# TODO: fill in runtime-specific ignores
```
