// Fake reviewer for tests/codex-review.test.mjs, used as CODEX_REVIEW_CMD / REVIEW_FALLBACK_CMD.
// Env:
//   FAKE_REVIEW   the final message to emit (the reviewer's reply)
//   FAKE_EXIT     process exit code (default 0)
//   FAKE_MODE     "stdout" (default): print FAKE_REVIEW on stdout, like `claude -p`;
//                 "file": write it to $REVIEW_LAST_MESSAGE_FILE and print FAKE_NOISE on stdout,
//                 like `codex exec -o` (transcript on stdout, final message in the file);
//                 "nofile": delete $REVIEW_LAST_MESSAGE_FILE and print FAKE_NOISE on stdout,
//                 like a file-mode reviewer that crashed before writing its final message
//   FAKE_NOISE    transcript text for "file" mode
//   FAKE_MARKER   if set, a file touched to prove the reviewer actually ran
//   FAKE_PROMPT_FILE  if set, receives the full prompt + change set the reviewer was sent
//   FAKE_STDERR   text written to stderr (diagnostics the script must surface on failure)
//   FAKE_PATCH_DUMP  if set, receives the contents of every "full patch: <path>" file the
//                 prompt points to, read DURING the run (as a reviewer with read access would)
import { readFileSync, rmSync, writeFileSync } from 'node:fs';

const prompt = readFileSync(0); // drain the prompt + diff from stdin
// FAKE_PROMPT_FILE: save what the reviewer was shown, so tests can assert on the captured change set.
if (process.env.FAKE_PROMPT_FILE) writeFileSync(process.env.FAKE_PROMPT_FILE, prompt);
const review = process.env.FAKE_REVIEW ?? '';
if (process.env.FAKE_PATCH_DUMP) {
  const paths = [...String(prompt).matchAll(/; full patch: (.+?) ===$/gm)].map((m) => m[1]);
  writeFileSync(process.env.FAKE_PATCH_DUMP,
    paths.map((p) => `### ${p}\n${readFileSync(p, 'utf8')}`).join('\n'));
}
if (process.env.FAKE_MARKER) writeFileSync(process.env.FAKE_MARKER, 'ran');
if (process.env.FAKE_STDERR) process.stderr.write(process.env.FAKE_STDERR);
if (process.env.FAKE_MODE === 'nofile') {
  rmSync(process.env.REVIEW_LAST_MESSAGE_FILE, { force: true });
  process.stdout.write(process.env.FAKE_NOISE ?? '');
} else if (process.env.FAKE_MODE === 'file') {
  writeFileSync(process.env.REVIEW_LAST_MESSAGE_FILE, review);
  process.stdout.write(process.env.FAKE_NOISE ?? '');
} else {
  process.stdout.write(review);
}
process.exit(Number(process.env.FAKE_EXIT ?? 0));
