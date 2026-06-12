#!/usr/bin/env node
// gen-image.mjs — generic, provider-pluggable game-asset generator.
//
// This is engine- and genre-agnostic. The visual style is NOT hardcoded here:
// it is read per-project from an art-direction file (default art/style.md), which is
// itself derived from the game's spec/. Swapping the game means swapping that file,
// not editing this script.
//
// Supports both 2D (images: sprites, sheets, UI, backgrounds, textures, icons,
// illustrations) and 3D (models) via a provider registry. 2D ships working out of the
// box (OpenAI Images). 3D ships with a safe "manual" provider that scaffolds a slot +
// TODO so the loop never breaks, plus a documented contract for plugging in a real
// text-to-3D backend (see docs/asset-pipeline.md).
//
// Node-only, zero dependencies.
//
// Usage:
//   OPENAI_API_KEY=sk-...  node scripts/gen-image.mjs --manifest art/assets.json
//   OPENAI_API_KEY=sk-...  node scripts/gen-image.mjs "<prompt>" path/out.png 1024x1024
//   node scripts/gen-image.mjs --manifest art/assets.json --dry-run   # plan only, no API calls
//
// Env:
//   OPENAI_API_KEY  required for the openai (2D) provider — a platform key from
//                   platform.openai.com (NOT the codex/ChatGPT login).
//   IMAGE_MODEL     default "gpt-image-1".
//   IMAGE_SIZE      default "1024x1024" — used when an entry/arg omits a size.
//   ART_STYLE_FILE  default "art/style.md" then "art/style.txt" — the shared style preamble.
//
// Manifest (art/assets.json) — either a plain JSON array of entries, or an object:
//   { "style": "<optional inline style override>", "assets": [ <entry>, ... ] }
//
// Entry shape:
//   {
//     "id":        "player-idle",        // optional, for logs
//     "file":      "art/player/idle.png",// required: output path
//     "prompt":    "a knight, idle pose",// required
//     "kind":      "2d" | "3d",          // default "2d"
//     "type":      "sprite",             // sprite|sheet|ui|background|texture|icon|illustration|model — informational + drives defaults
//     "size":      "1024x1024",          // 2D only; overrides IMAGE_SIZE
//     "background":"transparent"|"opaque",// 2D only; sprites/ui/icons default to transparent
//     "provider":  "openai",             // override the default provider for this kind
//     "style":     "<per-entry style>",  // overrides the global style for this entry
//     "raw":       false,                // true = use prompt verbatim, no style preamble
//     "params":    { }                   // provider-specific extra params (passed through)
//   }
//
// Idempotent: existing output files are skipped (delete to regenerate).

import { writeFile, mkdir, readFile, access, appendFile } from "node:fs/promises";
import { dirname, extname } from "node:path";

const MODEL = process.env.IMAGE_MODEL || "gpt-image-1";
const DEFAULT_SIZE = process.env.IMAGE_SIZE || "1024x1024";
const STYLE_FILES = [process.env.ART_STYLE_FILE, "art/style.md", "art/style.txt"].filter(Boolean);

const TRANSPARENT_TYPES = new Set(["sprite", "sheet", "ui", "icon"]);
const MODEL_3D_EXTS = new Set([".glb", ".gltf", ".obj", ".fbx", ".usdz"]);

function die(msg) { console.error("gen-image: " + msg); process.exit(1); }
const exists = (p) => access(p).then(() => true, () => false);

// ── style resolution ──────────────────────────────────────────────────────────
// The preamble is the project's art direction. It is intentionally external so this
// script stays genre-neutral. Markdown is read as-is (comments/headers are fine — the
// image model treats it as descriptive text).
async function loadGlobalStyle(inlineStyle) {
  if (typeof inlineStyle === "string" && inlineStyle.trim()) return inlineStyle.trim();
  for (const f of STYLE_FILES) {
    if (await exists(f)) return (await readFile(f, "utf8")).trim();
  }
  return ""; // no style file: prompts are used as-is (with a one-time warning)
}

function composePrompt(entry, globalStyle) {
  if (entry.raw) return entry.prompt;
  const preamble = (typeof entry.style === "string" && entry.style.trim())
    ? entry.style.trim()
    : globalStyle;
  return preamble ? `${preamble}\n\n${entry.prompt}` : entry.prompt;
}

// ── providers ───────────────────────────────────────────────────────────────────
// A provider is async (entry, ctx) => writes ctx.out. Register new ones here.

async function openaiImage(entry, ctx) {
  const key = process.env.OPENAI_API_KEY;
  if (!key) die("OPENAI_API_KEY is not set (platform key from platform.openai.com, not the codex/ChatGPT login).");

  const type = entry.type || "sprite";
  const wantTransparent = entry.background
    ? entry.background === "transparent"
    : TRANSPARENT_TYPES.has(type);

  const body = {
    model: MODEL,
    prompt: ctx.prompt,
    n: 1,
    size: entry.size || DEFAULT_SIZE,
    ...(wantTransparent ? { background: "transparent", output_format: "png" } : {}),
    ...(entry.params || {}),
  };

  if (ctx.dryRun) { console.log(`  [dry-run] openai ${body.size}${wantTransparent ? " transparent" : ""} -> ${ctx.out}`); return; }

  const res = await fetch("https://api.openai.com/v1/images/generations", {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}` },
    body: JSON.stringify(body),
  });
  if (!res.ok) die(`openai API ${res.status}: ${await res.text()}`);
  const json = await res.json();
  const b64 = json?.data?.[0]?.b64_json;
  if (!b64) die("openai: no image returned (unexpected response shape): " + JSON.stringify(json).slice(0, 300));
  await mkdir(dirname(ctx.out), { recursive: true });
  await writeFile(ctx.out, Buffer.from(b64, "base64"));
  console.log("  wrote " + ctx.out);
}

// Safe default for 3D: never break the loop. Scaffold the slot, record a TODO, and let
// validation flag it as missing until a real model is dropped in or a real provider is
// wired. See docs/asset-pipeline.md for plugging in Meshy / Tripo / Rodin / etc.
async function manualModel(entry, ctx) {
  const note = `- [ ] ${entry.id || ctx.out} — ${ctx.out}\n      prompt: ${entry.prompt}\n`;
  if (ctx.dryRun) { console.log(`  [dry-run] manual-3d TODO -> ${ctx.out}`); return; }
  await mkdir(dirname(ctx.out), { recursive: true });
  await appendFile("art/3d-todo.md", note).catch(() => {});
  console.log(`  3d slot recorded (manual provider): ${ctx.out} — see art/3d-todo.md`);
}

const PROVIDERS = {
  openai: openaiImage,   // 2D images
  manual: manualModel,   // 3D placeholder / human-or-external import
};

function defaultProviderFor(entry) {
  if (entry.provider) return entry.provider;
  return (entry.kind || "2d") === "3d" ? "manual" : "openai";
}

function validateEntry(entry) {
  if (!entry.file || !entry.prompt) die("each entry needs at least { file, prompt }");
  const kind = entry.kind || "2d";
  const ext = extname(entry.file).toLowerCase();
  if (kind === "3d" && !MODEL_3D_EXTS.has(ext)) {
    die(`3d entry "${entry.file}" must use a model extension (${[...MODEL_3D_EXTS].join(", ")})`);
  }
}

// ── runners ───────────────────────────────────────────────────────────────────
async function runManifest(path, opts) {
  const parsed = JSON.parse(await readFile(path, "utf8"));
  const items = Array.isArray(parsed) ? parsed : parsed.assets;
  const inlineStyle = Array.isArray(parsed) ? undefined : parsed.style;
  if (!Array.isArray(items)) die("manifest must be a JSON array, or an object with an 'assets' array");

  const globalStyle = await loadGlobalStyle(inlineStyle);
  if (!globalStyle) console.warn("  (note: no art style found — set art/style.md or pass an inline 'style'. Prompts used as-is.)");

  console.log(`gen-image: ${items.length} assets from ${path} (image model ${MODEL})${opts.dryRun ? " [DRY RUN]" : ""}`);
  for (const entry of items) {
    validateEntry(entry);
    if (await exists(entry.file)) { console.log("  skip (exists) " + entry.file); continue; }

    const providerName = opts.provider || defaultProviderFor(entry);
    const provider = PROVIDERS[providerName];
    if (!provider) die(`unknown provider "${providerName}" (have: ${Object.keys(PROVIDERS).join(", ")}). See docs/asset-pipeline.md to add one.`);

    console.log(`  gen ${entry.id || entry.file}  [${entry.kind || "2d"} via ${providerName}]`);
    await provider(entry, { out: entry.file, prompt: composePrompt(entry, globalStyle), dryRun: opts.dryRun });
    await new Promise((r) => setTimeout(r, 800)); // gentle pacing
  }
  console.log("gen-image: done.");
}

async function runAdhoc(prompt, out, size, opts) {
  const globalStyle = await loadGlobalStyle();
  const entry = { file: out, prompt, size, type: "illustration" };
  const providerName = opts.provider || defaultProviderFor(entry);
  const provider = PROVIDERS[providerName];
  if (!provider) die(`unknown provider "${providerName}"`);
  await provider(entry, { out, prompt: composePrompt(entry, globalStyle), dryRun: opts.dryRun });
}

// ── CLI ─────────────────────────────────────────────────────────────────────────
const argv = process.argv.slice(2);
const opts = { dryRun: false, provider: null };
const positional = [];
for (let i = 0; i < argv.length; i++) {
  if (argv[i] === "--dry-run") opts.dryRun = true;
  else if (argv[i] === "--provider") opts.provider = argv[++i];
  else if (argv[i] === "--manifest") opts.manifest = argv[++i];
  else positional.push(argv[i]);
}

if (opts.manifest) {
  await runManifest(opts.manifest, opts);
} else if (positional.length >= 2) {
  await runAdhoc(positional[0], positional[1], positional[2], opts);
} else {
  die('usage: --manifest <path.json> [--dry-run] [--provider <name>]  |  "<prompt>" out.png [WxH]');
}
