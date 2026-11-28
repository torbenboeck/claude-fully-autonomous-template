// scripts/personal-paths.mjs — the ONE definition of "personal path" for this repo.
// (Shared with bunnys-math-quest; keep the two copies identical below this header.)
//
// A user-profile path leaks the OS username into a public repo. It is a PATH SHAPE: a profile
// root followed by a username segment. Folder or product names on their own are not a leak and
// are not matched. Shapes, separators either way, JSON-escaped backslashes included:
//   - Windows drive-letter profile path      <drive>:\<profile-root>\<name>
//   - Git Bash / MSYS drive form             /<drive>/<profile-root>/<name>
//   - macOS / Linux home                     /<profile-root>/<name>, /<home-root>/<name>
//
// Used two ways, so detection and redaction can never drift apart:
//   - tests/android.test.mjs scans every tracked file with findPersonalPath();
//   - scripts/codex-review.sh runs this file as a CLI on every saved review log. Reviewer output
//     (Codex banners: `workdir:`, skill-load errors, exec lines) carries the real profile path.
//
// Fragment trick: the roots are assembled from pieces, so this file's own source contains no
// matchable path and the repo-wide scan needs no exemption for it.
//
// CLI: node scripts/personal-paths.mjs <file>...   (redacts in place; prints a count per file)

import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const PROFILE_ROOT = 'Us' + 'ers';
export const HOME_ROOT = 'ho' + 'me';
export const PLACEHOLDER = '<profile-dir>';

// A username segment: letters in ANY script (Søren), digits, `._-`, and single inner spaces
// (`John Smith`), so no trailing fragment survives redaction. A trailing word in prose after a
// path may be over-redacted, which is harmless. `<placeholder>` text never matches (no `<`),
// which makes redaction idempotent. Built-in Windows profiles are not personal.
const CH = '[\\p{L}\\p{N}._-]';
const SEG = `(?!(?:Public|Default|All Users)(?!${CH}))${CH}+(?: ${CH}+)*`;
const SEP = '[\\\\/]+'; // one or more of `\` or `/` (covers JSON-escaped `\\`)

// Each pattern captures (prefix)(segment), so redaction keeps the prefix and swaps the name.
const SOURCES = [
  `([A-Za-z]:${SEP}${PROFILE_ROOT}${SEP})(${SEG})`, // drive-letter profile path
  `((?:^|[^A-Za-z0-9._-])/[A-Za-z]/${PROFILE_ROOT}/)(${SEG})`, // MSYS /c/<profile-root>/<name>
  `((?:^|[\\s\`'"(=:,\\[])/(?:${HOME_ROOT}|${PROFILE_ROOT})/)(${SEG})`, // macOS / Linux
];
export const PERSONAL_PATH_PATTERNS = SOURCES.map((s) => new RegExp(s, 'iu'));

// Returns the first pattern that matches `text`, or null.
export function findPersonalPath(text) {
  return PERSONAL_PATH_PATTERNS.find((re) => re.test(text)) ?? null;
}

// Replaces every username segment with PLACEHOLDER; returns { text, count }.
export function redactPersonalPaths(text) {
  let count = 0;
  let out = text;
  for (const s of SOURCES) {
    out = out.replace(new RegExp(s, 'giu'), (_m, prefix) => {
      count += 1;
      return prefix + PLACEHOLDER;
    });
  }
  return { text: out, count };
}

function main(files) {
  for (const f of files) {
    const before = readFileSync(f, 'utf8');
    const { text, count } = redactPersonalPaths(before);
    if (count) writeFileSync(f, text);
    console.log(`personal-paths: ${f}: ${count} redacted`);
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2));
}
