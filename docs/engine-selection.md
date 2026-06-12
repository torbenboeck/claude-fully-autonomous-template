# Engine selection — pick one that a Ralph loop can actually verify

This template is **engine-agnostic**. It does not assume Godot, Unity, or anything else.
But the autonomous loop only works if the engine you pick can be driven and checked
**without a human in front of a screen**. That is the one hard filter.

## The non-negotiable filter: headless verifiability

Ralph's contract is "run a command, read PASS/FAIL from files/exit code, repeat". So
whatever engine you choose **must** give you at least one of:

1. **Headless test execution** — run game logic / a simulated run from the CLI and assert
   on the result (e.g. `engine --headless run sim`). This is the gold standard.
2. **A logic core decoupled from the engine** — put rules, state, and math in plain code
   (the engine is just I/O) and unit-test that core with a normal test runner. Works with
   *any* engine and is the most robust pattern — see "The portable pattern" below.
3. **Deterministic, scriptable smoke run** — boot, run a scripted sequence, dump state to
   a file, diff against a golden. Acceptable when 1–2 are hard.

If an engine can only be verified by a person watching it run, it is a **bad fit for
autonomous building** — you can still use it, but the loop degrades to "build blindly,
human plays". Budget for that.

## What shines when

| Engine | Sweet spot | Ralph-friendliness | Notes |
|---|---|---|---|
| **Godot 4** (GDScript/C#) | 2D and stylised 3D indie, roguelites, puzzlers, educational games | **High** | Text scenes (`.tscn`/`.tres`) diff cleanly; `godot --headless` runs scripts/tests; GUT/GdUnit4 for unit tests. Free Steam export. The default recommendation for autonomous work. |
| **Web / Canvas** (TS + Phaser, PixiJS, or raw canvas) | Educational, casual, puzzle, 2D arcade (e.g. *Bunny's Math Quest*) | **Very high** | Pure JS/TS logic unit-tests trivially (Vitest/Jest); headless DOM via jsdom/Playwright. Ships to web instantly, wrap with Electron/Tauri for Steam. Best automatability of all. |
| **LÖVE / Defold** (Lua) | Lightweight 2D | **High** | Logic is plain Lua → busted unit tests; headless runs scriptable. Small, fast loops. |
| **Bevy** (Rust) | 2D/3D where you want ECS + a real test runner | **High** | It's just Rust: `cargo test` covers systems directly; deterministic-friendly. Steeper authoring. |
| **Unity** (C#) | Asset-rich 2D/3D, big ecosystem, mobile | **Medium** | EditMode/PlayMode tests + batchmode CLI exist, but scenes are binary/YAML with GUID `.meta` churn → noisy diffs, harder for the loop to reason about. Keep logic in plain C# assemblies and test those. |
| **Unreal** (C++/Blueprint) | High-end 3D / AAA fidelity | **Low** | Blueprints aren't diff-able; long builds; automation exists but heavy. Use only if fidelity demands it, and keep gameplay in C++ with Automation tests. |

## The portable pattern (works with every engine)

Decouple **simulation from presentation**:

- A pure **logic core** (no engine types): rules, state transitions, RNG-from-seed, scoring,
  AI decisions, economy. This is where determinism lives and where the spec's *executable
  oracle* (see `docs/spec-driven-development.md`) binds tests to the spec.
- A thin **engine layer**: rendering, input, audio, scene wiring — the part a human judges.

The loop hammers the core with fast, deterministic unit tests (objective PASS/FAIL). The
engine layer gets a light scripted smoke test plus **human gating for game feel**. This
keeps the autonomous portion large and the un-automatable portion small and explicit.

## Worked call: an educational 2D game (à la *Bunny's Math Quest*)

- **Engine:** Web/Canvas + TypeScript (Phaser or raw canvas). Highest automatability,
  trivial distribution, wrap with Tauri for a Steam build later.
- **Logic core:** problem generator, difficulty curve, answer validation, progress/score —
  all pure TS, unit-tested against an oracle of `(seed, level) -> expected problems`.
- **Assets:** 2D via this template's pipeline (`art/style.md` sets a friendly kid palette;
  `art/assets.json` lists bunny poses, number tiles, UI). No 3D needed.
- **Human gate:** "is it fun / clear / age-appropriate" — `manual` rows in `verification.md`.

## Recording the decision

Whatever you pick, write it as a `[DECISION]` in `spec/` with the rationale, and paste the
engine's build/test commands into `CLAUDE.md` → `## Runtime` and as executable checks in
`verification.md`. The loop reads those every iteration.
