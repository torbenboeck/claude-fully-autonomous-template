### Node

**Requires:** Node 22 LTS or newer.

**Bootstrap:**
```
npm init -y
```

**Test command:** `node --test` (built-in, no dependency) — pick a framework only when built-in is insufficient.

**Recommended dev dependencies (install when needed, not preemptively):**
- `@playwright/test` — for e2e
- `vitest` — only if `node --test` proves inadequate
- `prettier` — formatting

**Conventions:**
- Single-file scripts use `.mjs` (ES modules).
- Multi-file projects use `package.json` with `"type": "module"`.
- Tests in `tests/` next to `package.json`, never alongside source.

**.gitignore additions:**
```
node_modules/
dist/
build/
.npm/
*.tsbuildinfo
```
