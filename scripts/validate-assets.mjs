#!/usr/bin/env node
// validate-assets.mjs — executable PASS/FAIL gate for the asset pipeline.
//
// Checks generated assets against the manifest so the art track has a hard gate, not a
// "looks fine" eyeball. Designed to be a verification.md Check: it prints a summary and
// exits non-zero on any failure.
//
// What it verifies per manifest entry:
//   - the output file exists (missing => FAIL, unless the entry is "pending": true)
//   - 2D PNGs: dimensions match the declared "size" (when given)
//   - 2D sprites/ui/icons (or background:"transparent"): the PNG actually has alpha
//   - 3D: the file uses an allowed model extension
//
// Node-only, zero dependencies (PNG header parsed by hand).
//
// Usage:
//   node scripts/validate-assets.mjs [--manifest art/assets.json] [--strict]
//   --strict  => "pending" 3D entries are treated as failures too (release gate).

import { readFile, access } from "node:fs/promises";
import { extname } from "node:path";

const args = process.argv.slice(2);
let manifestPath = "art/assets.json";
let strict = false;
for (let i = 0; i < args.length; i++) {
  if (args[i] === "--manifest") manifestPath = args[++i];
  else if (args[i] === "--strict") strict = true;
}

const TRANSPARENT_TYPES = new Set(["sprite", "sheet", "ui", "icon"]);
const MODEL_3D_EXTS = new Set([".glb", ".gltf", ".obj", ".fbx", ".usdz"]);

const exists = (p) => access(p).then(() => true, () => false);
const fails = [];
const warns = [];

// Parse a PNG header without any dependency. Returns { width, height, hasAlpha }.
function readPng(buf) {
  const sig = "\x89PNG\r\n\x1a\n";
  if (buf.length < 26 || buf.toString("latin1", 0, 8) !== sig) return null;
  if (buf.toString("latin1", 12, 16) !== "IHDR") return null;
  const width = buf.readUInt32BE(16);
  const height = buf.readUInt32BE(20);
  const colorType = buf[25];
  // color type 4 (gray+alpha) and 6 (RGBA) carry alpha; type 3 (palette) needs a tRNS chunk.
  const hasAlpha = colorType === 4 || colorType === 6 ||
    (colorType === 3 && buf.includes(Buffer.from("tRNS", "latin1")));
  return { width, height, hasAlpha };
}

async function checkEntry(entry) {
  const id = entry.id || entry.file;
  if (!entry.file) { fails.push(`entry "${id}" has no file`); return; }
  const kind = entry.kind || "2d";
  const type = entry.type || (kind === "3d" ? "model" : "sprite");
  const present = await exists(entry.file);

  if (!present) {
    if (kind === "3d" && entry.pending && !strict) warns.push(`pending 3D asset not yet present: ${entry.file}`);
    else fails.push(`missing asset: ${entry.file}`);
    return;
  }

  const ext = extname(entry.file).toLowerCase();

  if (kind === "3d") {
    if (!MODEL_3D_EXTS.has(ext)) fails.push(`3D asset has unsupported extension: ${entry.file}`);
    return;
  }

  // 2D — SVG placeholders get a structural check (exists, parses as <svg>, has a viewBox)
  if (ext === ".svg") {
    const text = (await readFile(entry.file, "utf8")).trim();
    if (!/<svg[\s>]/i.test(text)) { fails.push(`not a valid SVG (no <svg> root): ${entry.file}`); return; }
    const vb = /viewBox\s*=\s*"([\d.\s+-]+)"/i.exec(text);
    if (!vb) { fails.push(`SVG missing viewBox (required for scale consistency): ${entry.file}`); return; }
    if (entry.size) {
      const m = /^(\d+)x(\d+)$/.exec(entry.size);
      const [, , , w, h] = [null, ...vb[1].trim().split(/\s+/).map(Number)];
      if (m && (w !== +m[1] || h !== +m[2])) {
        fails.push(`viewBox mismatch: ${entry.file} is ${w}x${h}, manifest says ${entry.size}`);
      }
    }
    return;
  }
  if (ext !== ".png") { warns.push(`non-PNG 2D asset not deep-checked: ${entry.file}`); return; }
  const png = readPng(await readFile(entry.file));
  if (!png) { fails.push(`not a valid PNG: ${entry.file}`); return; }

  if (entry.size) {
    const m = /^(\d+)x(\d+)$/.exec(entry.size);
    if (m && (png.width !== +m[1] || png.height !== +m[2])) {
      fails.push(`size mismatch: ${entry.file} is ${png.width}x${png.height}, manifest says ${entry.size}`);
    }
  }

  const wantTransparent = entry.background ? entry.background === "transparent" : TRANSPARENT_TYPES.has(type);
  if (wantTransparent && !png.hasAlpha) {
    fails.push(`expected transparency but PNG has no alpha: ${entry.file}`);
  }
}

async function main() {
  if (!(await exists(manifestPath))) {
    console.error(`validate-assets: manifest not found: ${manifestPath}`);
    process.exit(1);
  }
  const parsed = JSON.parse(await readFile(manifestPath, "utf8"));
  const items = Array.isArray(parsed) ? parsed : parsed.assets;
  if (!Array.isArray(items)) { console.error("validate-assets: manifest must be an array or have an 'assets' array"); process.exit(1); }

  for (const entry of items) await checkEntry(entry);

  for (const w of warns) console.warn("WARN  " + w);
  for (const f of fails) console.error("FAIL  " + f);

  console.log(`validate-assets: ${items.length} entries, ${fails.length} failures, ${warns.length} warnings.`);
  process.exit(fails.length ? 1 : 0);
}

main();
