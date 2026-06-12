### Vanilla HTML (single-file)

**Bootstrap:**
```
# nothing to install — double-click index.html to run
```

**Recommended structure:**
- Everything inline: `<style>` + `<script>` + content in one HTML file.
- Optional: companion `.md` dictionary files if i18n applies.
- Optional: `tests/` folder with Node-based unit + Playwright e2e (the `bunnys-*-quest` projects are the reference pattern: DOM-free engine between `@@ENGINE_START@@`/`@@ENGINE_END@@` anchors, extracted by unit tests; e2e drives the built HTML).

**Test command:** `cd tests && node --test` (if tests exist; otherwise this runtime is verification-by-eye)

**Conventions:**
- **Idempotent injection.** If you generate parts of the HTML from a builder script, mark regions with anchor comments and use `replaceRegion` patterns — never one-shot placeholders:
  ```html
  <!-- @@ENGINE_START@@ -->
  ...generated code...
  <!-- @@ENGINE_END@@ -->
  ```
- No CDN, no fetch — single-file means single-file.
- `localStorage` is allowed for persistence; do not rely on it for state Ralph needs to see.

**Build / dev workflow:**
- Optional `_build.js` (Node) that assembles `index.html` from sources — kept out of the deliverable.
- If using a builder: declare the anchor-comment regions in `CLAUDE.md` and add an assertion that they exist on startup.

**.gitignore additions:**
```
node_modules/
.playwright-cache/
test-results/
playwright-report/
```
