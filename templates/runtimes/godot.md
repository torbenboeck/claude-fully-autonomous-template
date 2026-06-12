### Godot 4 runtime (recommended for autonomous 2D / stylised 3D)

Godot is the default recommendation for Ralph-driven game work: text-based scenes
(`.tscn`/`.tres`) diff cleanly, and `godot --headless` runs scripts and tests with no
display. See `docs/engine-selection.md` for when another engine fits better.

**Prerequisite:** the Godot 4 binary on PATH (`godot` or `godot4`). Tests use a headless
test framework — **GdUnit4** or **GUT**.

**Bootstrap:**
```
# Godot project lives at project root (project.godot). Install a test addon, e.g. GdUnit4
# under addons/, then verify headless launch works:
godot --headless --version
```

**Test command:** `godot --headless -s addons/gdUnit4/bin/GdUnitCmdTool.gd -a test/ -c`
(must exit non-zero on failure — wire this into verification.md; variants below)
```
# GdUnit4 CLI runner:
godot --headless -s addons/gdUnit4/bin/GdUnitCmdTool.gd -a test/ -c
# or a custom headless sim that dumps state and diffs a golden:
godot --headless --path . res://test/run_sim.tscn -- --seed 42
```

**Build command (Steam-ready export):**
```
godot --headless --export-release "Windows Desktop" deploy/<version>/game.exe
```

**Keep gameplay testable:** put rules/state/RNG in plain GDScript (or C#) classes with no
node/scene dependencies, and unit-test those directly. The scene tree is the presentation
layer — smoke-test it, human-gate the feel. (See "The portable pattern" in
`docs/engine-selection.md`.)

**.gitignore additions:**
```
.godot/
export_presets.cfg.local
*.translation
```
