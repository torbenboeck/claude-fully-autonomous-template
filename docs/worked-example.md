# Worked example — spec → assets → engine → verify

A small, concrete end-to-end pass for a fictional kids' educational game, **Bunny's Math
Quest**, to show how the generic pieces fit together. The same shape scales up to a pixel
roguelite or a 3D title — only the contents of each file change.

## 1. Spec excerpt (`spec/00-overview.md`)

> Bunny's Math Quest: a single-player web game where a bunny hops across a meadow by
> answering addition/subtraction problems. Ages 6–8.
>
> `[DECISION]` **Engine: Web/Canvas + TypeScript (Phaser).** Rationale: highest
> automatability (pure-TS logic unit-tests trivially), instant web distribution, Tauri
> wrap for a Steam build later. (See `docs/engine-selection.md`.)
>
> `[DECISION]` **Determinism:** problem generation is a pure function of `(seed, level)`.
> The test suite loads `spec/oracle/problems.json` so spec and tests cannot drift.

The logic core (`src/core/`) holds problem generation, answer checking, scoring, and the
difficulty curve — no engine types. Phaser (`src/game/`) is presentation only.

## 2. Art direction (`art/style.md`, from `templates/art/style.md.template`)

```
## Medium & rendering
Soft, friendly 2D vector-style illustration, clean and flat, readable at small sizes.

## Palette
Bright but gentle: meadow green, sky blue, sunny yellow, warm white. No neon, no dark/scary tones.

## Shapes, line & mood
Rounded shapes, consistent 3px outline, cheerful and encouraging. Big friendly eyes on the bunny.

## Consistency rules
Single top-left light source. Sprites centered on transparent background. Same line weight everywhere.

## Negative constraints
No text or numbers baked into images. No photorealism. Nothing frightening.
```

## 3. Asset manifest (`art/assets.json`, from the template)

```json
{
  "assets": [
    { "id": "bunny-idle",  "file": "art/bunny/idle.png",  "prompt": "a cute bunny standing, facing right",      "type": "sprite", "size": "1024x1024", "background": "transparent" },
    { "id": "bunny-hop",   "file": "art/bunny/hop.png",   "prompt": "the same bunny mid-hop, legs tucked",        "type": "sprite", "size": "1024x1024", "background": "transparent" },
    { "id": "bg-meadow",   "file": "art/bg/meadow.png",   "prompt": "a sunny meadow with rolling hills, no characters", "type": "background", "size": "1536x1024", "background": "opaque" },
    { "id": "ui-correct",  "file": "art/ui/correct.png",  "prompt": "a friendly green check-mark badge",          "type": "icon",   "size": "1024x1024", "background": "transparent" }
  ]
}
```

Generate and gate:

```bash
node scripts/gen-image.mjs --manifest art/assets.json --dry-run     # plan
OPENAI_API_KEY=sk-... node scripts/gen-image.mjs --manifest art/assets.json
node scripts/validate-assets.mjs --manifest art/assets.json         # PASS/FAIL
```

## 4. Acceptance criteria (`verification.md`)

| # | Criterion | Check |
|---|---|---|
| 1 | Logic core typechecks & builds | `npm run build` |
| 2 | Problem generation matches the oracle | `npm test -- core/problems` |
| 3 | Difficulty curve never produces negative answers at level 1 | `npm test -- core/curve` |
| 4 | All declared art assets exist, sized & transparent correctly | `node scripts/validate-assets.mjs` |
| 5 | Game boots headless and reaches the first question | `npm run smoke` |
| 6 | Art matches the art direction; reads at gameplay scale | `manual` |
| 7 | Feels fun / clear / age-appropriate | `manual` |

Rows 1–5 are objective and the loop drives them to green. Rows 6–7 are **yours** to sign
off — they never auto-flip to `DONE`.

## 5. How the loop runs it

`/plan` turns the spec into `tasks.md` (build the core, then the oracle tests, then the
Phaser scene, then wire assets). `/ralph` or `/ship` works the queue: each task implements,
self-verifies green, gets a Codex `VERDICT: PASS`, and commits locally. `/verify` runs the
table; when every executable check is green and you've signed off the manual rows, the last
line of `verification.md` becomes `DONE` and the loop exits.

## The takeaway

The autonomous portion is large (logic core, asset existence/format, headless boot) and the
un-automatable portion is small, explicit, and human-gated (look + feel). That ratio is the
whole game: maximise the objective gates, keep the subjective ones honest and few.
