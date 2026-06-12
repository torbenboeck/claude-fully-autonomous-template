# Asset pipeline — generic, genre-neutral, 2D + 3D

The art track is a first-class, gated part of the loop — not an afterthought. It is
**genre-neutral by design**: nothing about the game's look is hardcoded in the scripts.
The style lives in your project's `art/style.md` (derived from `spec/`), so the same
pipeline produces a friendly kids' math game or a grim pixel roguelite — you change the
style file, not the code.

## The three moving parts

1. **`art/style.md`** — the project's art direction, prepended to every prompt for a
   consistent set. Rendered for you by `/init-project` when kind=game; otherwise copy
   `art/style.md.template` from the source template repo.
2. **`art/assets.json`** — the manifest: every asset to produce, what it is, where it goes.
   Rendered for you by `/init-project` when kind=game; otherwise copy
   `art/assets.json.template` from the source template repo.
3. **`scripts/gen-image.mjs`** (generate) + **`scripts/validate-assets.mjs`** (gate).

```
spec/ (art direction)  ─►  art/style.md  ─┐
                                          ├─►  gen-image.mjs  ─►  art/**  ─►  validate-assets.mjs  ─►  PASS/FAIL
art/assets.json (what to make) ───────────┘
```

## Generate

```
# plan without spending (no API calls):
node scripts/gen-image.mjs --manifest art/assets.json --dry-run
# real run (2D needs an OpenAI platform key):
OPENAI_API_KEY=sk-... node scripts/gen-image.mjs --manifest art/assets.json
```

Idempotent: existing files are skipped. Delete an asset to regenerate it. Each prompt is
auto-prefixed with `art/style.md` unless the entry sets `"raw": true`.

## Validate (the gate)

```
node scripts/validate-assets.mjs --manifest art/assets.json
```

Exits non-zero on any failure, so it drops straight into `verification.md` as a check:

| # | Criterion | Check |
|---|---|---|
| N | All declared assets exist and match the manifest | `node scripts/validate-assets.mjs` |

It verifies: file present, PNG dimensions match the declared `size`, sprites/UI/icons (or
`background:"transparent"`) actually carry an alpha channel, and 3D files use an allowed
model extension. Add `--strict` to also fail on `pending` 3D entries (use for release).

## Manifest entry reference

| Field | Meaning |
|---|---|
| `id` | label for logs (optional) |
| `file` | output path (required) |
| `prompt` | **content** only — keep style in `art/style.md` (required) |
| `kind` | `"2d"` (default) or `"3d"` |
| `type` | `sprite`/`sheet`/`ui`/`background`/`texture`/`icon`/`illustration`/`model` — drives defaults (e.g. sprites default to transparent) |
| `size` | 2D only, e.g. `"1024x1024"`; validated against the output |
| `background` | `"transparent"` or `"opaque"` (2D) |
| `provider` | override the default provider for this entry |
| `raw` | `true` = use prompt verbatim, skip the style preamble |
| `pending` | 3D awaiting a real asset; downgrades "missing" to a warning (non-`--strict`) |
| `params` | extra provider-specific params passed through |

## Providers

A provider is a small async function `(entry, ctx) => writes ctx.out`, registered in the
`PROVIDERS` map in `gen-image.mjs`. The default selection: `2d → openai`, `3d → manual`.

- **`openai`** (2D, ships working): OpenAI Images (`gpt-image-1`). Honours `size` and
  transparency. This is the out-of-the-box default; only an `OPENAI_API_KEY` is needed.
- **`manual`** (3D, ships working & safe): does **not** auto-generate a model. It records
  the slot to `art/3d-todo.md` and lets validation flag it `pending`. This keeps the loop
  unblocked while real 3D assets are produced by a human or an external tool.

### Why 3D auto-generation is opt-in

Text-to-3D is real but immature for production game assets (topology, UVs, rigging,
LODs are rarely game-ready). Rather than fake it, the pipeline treats 3D as a first-class
**asset kind with a gate** (extension whitelist, presence, pending-tracking) while leaving
*generation* pluggable. For a stylised low-poly project you may get usable results from a
text-to-3D service; for anything rigged/animated, plan on authored assets.

### Adding a real provider (e.g. text-to-3D, or a local 2D model)

1. Write an async function `async function myProvider(entry, ctx) { /* produce ctx.out */ }`
   (honour `ctx.dryRun` and `ctx.prompt`; create `dirname(ctx.out)` and write the file).
2. Register it: `const PROVIDERS = { openai, manual, mymodel: myProvider };`
3. Select it per entry (`"provider": "mymodel"`) or for a whole run (`--provider mymodel`).

Good candidates to wire in: a **local Stable Diffusion / ComfyUI** endpoint for tighter
pixel-art and palette control (2D), or a **text-to-3D API** (Meshy / Tripo / Rodin) behind
its own API-key env var (3D). Keep secrets out of the repo — read keys from the environment.

## What the loop can and cannot gate

- **Machine-gated (objective):** existence, dimensions, transparency, format, palette
  conformance (add a palette check as another provider/validator if you need it).
- **Human-gated (subjective):** does it *look right*, does it match the art direction,
  does it read at gameplay scale. Keep these as `manual` rows in `verification.md` — they
  are yours (and your mentor's) to sign off, and they must not auto-flip to `DONE`.
