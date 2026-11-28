// scripts/codex-review.sh, driven with a fake reviewer (tests/fixtures/fake-reviewer.mjs) in a
// throwaway git repo under the gitignored tmp/. Three outcomes must stay apart (D-011, D-017):
//   PASS   exit 0, receipt written
//   FAIL   exit 1, receipt removed, the fallback is NOT tried (no gate-shopping)
//   NONE   exit 3, a reviewer outage: the fallback is tried; if it is out too, nothing was judged
// Run: node --test tests/*.test.mjs
import { after, test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { PROFILE_ROOT, PLACEHOLDER } from '../scripts/personal-paths.mjs';

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const GIT_BASH = 'C:\\Program Files\\Git\\bin\\bash.exe';
const BASH = process.platform === 'win32' && existsSync(GIT_BASH) ? GIT_BASH : 'bash';
const TMP = path.join(REPO, 'tmp');
const made = [];
after(() => { for (const d of made) rmSync(d, { recursive: true, force: true }); });

const FAKE = 'node tests/fixtures/fake-reviewer.mjs';
const PASS = 'Looks good.\n\nVERDICT: PASS\n';
const FAIL = 'Broken.\n\nVERDICT: FAIL\n1. thing\n2. other\n';
const RECEIPT = path.join('.claude', 'state', 'cache', 'review-pass');

// A fresh repo with one commit and one uncommitted change to review.
function sandbox() {
  mkdirSync(TMP, { recursive: true });
  const d = mkdtempSync(path.join(TMP, 'test-review-'));
  made.push(d);
  for (const f of ['scripts/codex-review.sh', 'scripts/personal-paths.mjs', 'tests/fixtures/fake-reviewer.mjs']) {
    mkdirSync(path.dirname(path.join(d, f)), { recursive: true });
    cpSync(path.join(REPO, f), path.join(d, f));
  }
  writeFileSync(path.join(d, '.gitignore'), 'tmp/\n.claude/state/\n');
  mkdirSync(path.join(d, 'src'));
  writeFileSync(path.join(d, 'src', 'a.txt'), 'one\n');
  const git = (...a) => execFileSync('git', ['-c', 'user.name=t', '-c', 'user.email=t@example.invalid', '-c', 'core.autocrlf=false', ...a], { cwd: d, encoding: 'utf8' });
  git('init', '-q', '-b', 'main');
  git('add', '-A');
  git('commit', '-q', '-m', 'base');
  writeFileSync(path.join(d, 'src', 'a.txt'), 'one\ntwo\n');
  return { d, git };
}

// primary / fallback: { review, exit, mode, noise, stderr } for the fake behind each backend.
function review(sb, { primary = null, fallback = null, args = [], env = {} } = {}) {
  const cmd = (tag, o) => {
    if (o === null) return '';
    if (typeof o === 'string') return o;
    return `FAKE_REVIEW="$${tag}_REVIEW" FAKE_EXIT=${o.exit ?? 0} FAKE_MODE=${o.mode ?? 'stdout'} FAKE_NOISE="$${tag}_NOISE" FAKE_STDERR="$${tag}_STDERR" FAKE_MARKER=tmp/${tag}.ran ${FAKE}`;
  };
  const vars = {};
  for (const [tag, o] of [['P', primary], ['F', fallback]]) {
    if (o && typeof o === 'object') { vars[`${tag}_REVIEW`] = o.review ?? ''; vars[`${tag}_NOISE`] = o.noise ?? ''; vars[`${tag}_STDERR`] = o.stderr ?? ''; }
    rmSync(path.join(sb.d, 'tmp', `${tag}.ran`), { force: true });
  }
  mkdirSync(path.join(sb.d, 'tmp'), { recursive: true });
  // One log per call: two runs in the same second would share a timestamped file name.
  rmSync(path.join(sb.d, 'docs', 'reviews'), { recursive: true, force: true });
  const r = spawnSync(BASH, ['scripts/codex-review.sh', ...args], {
    cwd: sb.d, encoding: 'utf8',
    env: { ...process.env, CODEX_REVIEW_CMD: cmd('P', primary), REVIEW_FALLBACK_CMD: cmd('F', fallback), REVIEW_BACKEND: 'auto', ...vars, ...env },
  });
  const logsDir = path.join(sb.d, 'docs', 'reviews');
  const logs = existsSync(logsDir) ? readdirSync(logsDir) : [];
  return {
    code: r.status, stdout: r.stdout, stderr: r.stderr,
    lastLine: r.stdout.trim().split(/\r?\n/).pop(),
    log: logs.length ? readFileSync(path.join(logsDir, logs[0]), 'utf8') : null,
    ran: (tag) => existsSync(path.join(sb.d, 'tmp', `${tag}.ran`)),
    receipt: () => existsSync(path.join(sb.d, RECEIPT)),
  };
}
const assertPass = (sb) => spawnSync(BASH, ['scripts/codex-review.sh', '--assert-pass'], { cwd: sb.d, encoding: 'utf8' });

test('PASS: exit 0, receipt written, and the receipt is bound to the content', () => {
  const sb = sandbox();
  const r = review(sb, { primary: { review: PASS }, fallback: { review: FAIL } });
  assert.equal(r.code, 0, r.stdout + r.stderr);
  assert.equal(r.lastLine, 'VERDICT: PASS');
  assert.ok(r.receipt(), 'receipt written on PASS');
  assert.ok(!r.ran('F'), 'the fallback is not consulted after a verdict');
  assert.match(r.log, /^# Adversarial review — \d{8}-\d{6}\n/);
  assert.match(r.log, /- reviewers: primary `.*fake-reviewer\.mjs` \(exit 0\): pass/);
  assert.ok(r.log.endsWith(PASS), r.log);
  sb.git('add', '-A');
  assert.equal(assertPass(sb).status, 0, 'staging after a PASS does not invalidate the receipt');
  writeFileSync(path.join(sb.d, 'src', 'a.txt'), 'one\ntwo\nthree\n');
  const stale = assertPass(sb);
  assert.equal(stale.status, 1, 'an edit after the review invalidates the receipt');
  assert.match(stale.stderr, /COMMIT BLOCKED/);
});

test('FAIL: exit 1, receipt removed, the fallback is NOT tried', () => {
  const sb = sandbox();
  assert.equal(review(sb, { primary: { review: PASS } }).code, 0);
  const r = review(sb, { primary: { review: FAIL }, fallback: { review: PASS } });
  assert.equal(r.code, 1);
  assert.equal(r.lastLine, 'VERDICT: FAIL');
  assert.ok(!r.ran('F'), 'a FAIL must never reach the fallback (D-017)');
  assert.ok(!r.receipt(), 'a FAIL deletes an earlier PASS receipt');
});

test('a FAIL verdict from a reviewer that then exits non-zero is still a FAIL, not an outage', () => {
  const sb = sandbox();
  const r = review(sb, { primary: { review: FAIL, exit: 1 }, fallback: { review: PASS } });
  assert.equal(r.code, 1);
  assert.equal(r.lastLine, 'VERDICT: FAIL');
  assert.ok(!r.ran('F'));
});

test('outage of the primary: the fallback stands in, and the log says so', () => {
  const sb = sandbox();
  const r = review(sb, { primary: { review: 'ERROR: usage limit reached\n', exit: 1, stderr: 'quota exhausted\n' }, fallback: { review: PASS } });
  assert.equal(r.code, 0, r.stdout + r.stderr);
  assert.ok(r.ran('P') && r.ran('F'));
  assert.match(r.stdout, /Backend used: fallback/);
  assert.match(r.log, /primary `.*` \(exit 1\): outage \(no VERDICT line.*\); fallback `.*` \(exit 0\): pass/);
  assert.match(r.stderr, /quota exhausted/, 'the reviewer stderr tail is shown on the terminal');
  assert.doesNotMatch(r.log, /quota exhausted/, 'and never saved in the log');
});

test('a missing reviewer CLI is an outage too', () => {
  const sb = sandbox();
  const r = review(sb, { primary: 'no-such-reviewer-cli --flag', fallback: { review: PASS } });
  assert.equal(r.code, 0, r.stdout + r.stderr);
  assert.match(r.log, /primary `no-such-reviewer-cli --flag` \(exit 127\): outage \(reviewer CLI 'no-such-reviewer-cli' not found\)/);
});

test('outage of every reviewer: exit 3, VERDICT: NONE, an earlier receipt is left alone', () => {
  const sb = sandbox();
  assert.equal(review(sb, { primary: { review: PASS } }).code, 0);
  const r = review(sb, { primary: { review: 'usage limit\n', exit: 1 }, fallback: { review: 'Failed to authenticate\n', exit: 1 } });
  assert.equal(r.code, 3);
  assert.match(r.lastLine, /^VERDICT: NONE {2}\(reviewer outage, not a review failure/);
  assert.match(r.log, /\*\*No reviewer produced a verdict\.\*\* This is a reviewer outage, not a review failure\./);
  assert.match(r.log, /### primary: no verdict\n\nusage limit/);
  assert.match(r.log, /### fallback: no verdict\n\nFailed to authenticate/);
  assert.ok(r.receipt(), 'nothing was judged, so the receipt is untouched');
});

test('REVIEW_BACKEND=primary never falls back; REVIEW_BACKEND=fallback never calls the primary', () => {
  const sb = sandbox();
  const a = review(sb, { primary: { review: 'down\n', exit: 1 }, fallback: { review: PASS }, env: { REVIEW_BACKEND: 'primary' } });
  assert.equal(a.code, 3);
  assert.ok(!a.ran('F'));
  const b = review(sb, { primary: { review: FAIL }, fallback: { review: PASS }, env: { REVIEW_BACKEND: 'fallback' } });
  assert.equal(b.code, 0);
  assert.ok(!b.ran('P'));
});

const untrusted = [
  ['conflicting FAIL then PASS', { review: 'VERDICT: FAIL\n1. x\nVERDICT: PASS\n' }, /exactly one VERDICT line, found 2/],
  ['"VERDICT: PASS with unresolved blockers"', { review: 'VERDICT: PASS with unresolved blockers\n' }, /malformed verdict/],
  ['text after VERDICT: PASS', { review: 'VERDICT: PASS\nbut also one blocker\n' }, /text after VERDICT: PASS/],
  ['PASS from a reviewer that exits non-zero', { review: PASS, exit: 7 }, /reviewer exited 7 after printing PASS/],
];
for (const [name, primary, reason] of untrusted) {
  test(`an answer that cannot be trusted is a FAIL, never an outage: ${name}`, () => {
    const sb = sandbox();
    const r = review(sb, { primary, fallback: { review: PASS } });
    assert.equal(r.code, 1);
    assert.match(r.lastLine, /^VERDICT: FAIL/);
    assert.match(r.stdout + r.stderr, reason);
    assert.ok(!r.ran('F'), 'no second opinion from the fallback');
    assert.ok(!r.receipt());
  });
}

test('file mode: only the final message is saved; the transcript on stdout never reaches the log', () => {
  const sb = sandbox();
  const r = review(sb, { primary: { review: PASS, mode: 'file', noise: 'TRANSCRIPT loaded skills and ran commands VERDICT: FAIL\n' }, env: { REVIEW_OUTPUT: 'file' } });
  assert.equal(r.code, 0, r.stdout + r.stderr);
  assert.doesNotMatch(r.log, /TRANSCRIPT/);
  const n = review(sb, { primary: { review: PASS, mode: 'nofile', noise: 'VERDICT: PASS\n' }, fallback: null, env: { REVIEW_OUTPUT: 'file' } });
  assert.equal(n.code, 3, 'a file-mode reviewer without a final message gave no verdict, whatever its stdout says');
  assert.match(n.log, /file-mode reviewer wrote no final message/);
});

test('personal paths in the reviewer reply are redacted before the log is published', () => {
  const sb = sandbox();
  const leak = `C:\\${PROFILE_ROOT}\\somebody\\repo\\src\\a.txt`;
  const r = review(sb, { primary: { review: `See ${leak}\n\nVERDICT: PASS\n` } });
  assert.equal(r.code, 0, r.stdout + r.stderr);
  assert.ok(!r.log.includes('somebody'), r.log);
  assert.ok(r.log.includes(PLACEHOLDER));
});

test('an oversized file diff is summarised, and its full patch stays readable during the run', () => {
  const sb = sandbox();
  writeFileSync(path.join(sb.d, 'src', 'big.txt'), 'x\n');
  sb.git('add', '-A'); sb.git('commit', '-q', '-m', 'big');
  writeFileSync(path.join(sb.d, 'src', 'big.txt'), Array.from({ length: 400 }, (_, i) => `line ${i}`).join('\n') + '\n');
  writeFileSync(path.join(sb.d, 'src', 'a.txt'), 'one\nsmall change\n');
  const r = review(sb, {
    primary: { review: PASS },
    env: { REVIEW_MAX_FILE_DIFF: '500', FAKE_PROMPT_FILE: 'tmp/prompt.txt', FAKE_PATCH_DUMP: 'tmp/patches.txt' },
  });
  assert.equal(r.code, 0, r.stdout + r.stderr);
  const prompt = readFileSync(path.join(sb.d, 'tmp', 'prompt.txt'), 'utf8');
  assert.match(prompt, /=== SUMMARISED: src\/big\.txt \(\+400\/-1, diff \d+ chars > 500\); full patch: tmp\/review\/summarised\/src\/big\.txt\.patch ===/);
  assert.match(prompt, /\+small change/, 'a small diff is still sent in full');
  assert.doesNotMatch(prompt, /\+line 399/);
  assert.match(readFileSync(path.join(sb.d, 'tmp', 'patches.txt'), 'utf8'), /\+line 399/);
  assert.match(r.log, /- summarised \(diff not sent\): src\/big\.txt/);
  assert.ok(!existsSync(path.join(sb.d, 'tmp', 'review')), 'scratch is removed on exit');
});

test('bad arguments stop before any reviewer runs', () => {
  const sb = sandbox();
  for (const args of [['--base', 'no-such-ref'], ['--base'], ['--frobnicate']]) {
    const r = review(sb, { primary: { review: PASS }, args });
    assert.equal(r.code, 1, args.join(' '));
    assert.match(r.lastLine, /^VERDICT: FAIL/);
    assert.ok(!r.ran('P'));
    assert.equal(r.log, null);
  }
});

test('REVIEW_LOG_DIR outside the repository is refused', () => {
  const sb = sandbox();
  const r = review(sb, { primary: { review: PASS }, env: { REVIEW_LOG_DIR: '../escaped-logs' } });
  assert.equal(r.code, 1);
  assert.match(r.stdout, /REVIEW_LOG_DIR must be a directory inside the repository/);
  assert.ok(!r.ran('P'));
});

test('a force-added file that .gitignore matches is bound by the receipt too', () => {
  // Codex review 20261128-112224 #3: `git add -A` skips ignored files, so a file staged with
  // `git add -f` was left out of the digest and could change after PASS without anyone noticing.
  const sb = sandbox();
  writeFileSync(path.join(sb.d, '.gitignore'), 'tmp/\n.claude/state/\ngen/\n');
  mkdirSync(path.join(sb.d, 'gen'));
  writeFileSync(path.join(sb.d, 'gen', 'out.txt'), 'reviewed\n');
  sb.git('add', '-A');
  sb.git('add', '-f', 'gen/out.txt');
  assert.equal(review(sb, { primary: { review: PASS } }).code, 0);
  assert.equal(assertPass(sb).status, 0, 'unchanged since the review: the commit may go ahead');
  writeFileSync(path.join(sb.d, 'gen', 'out.txt'), 'changed after the review\n');
  sb.git('add', '-f', 'gen/out.txt');
  const r = assertPass(sb);
  assert.equal(r.status, 1, 'the forced file changed after PASS, so the receipt no longer matches');
  assert.match(r.stderr, /the code changed since the last passing review/);
});

test('an ignored file that is NOT in the index does not disturb the receipt', () => {
  const sb = sandbox();
  writeFileSync(path.join(sb.d, '.gitignore'), 'tmp/\n.claude/state/\nlogs/\n');
  assert.equal(review(sb, { primary: { review: PASS } }).code, 0);
  mkdirSync(path.join(sb.d, 'logs'));
  writeFileSync(path.join(sb.d, 'logs', 'run.log'), 'noise\n');
  sb.git('add', '-A');
  assert.equal(assertPass(sb).status, 0, 'logs/ is ignored and a bookkeeping path: it changes nothing');
});

test('a FAIL removes an earlier receipt even when publishing the log then fails', () => {
  // Codex review 20261128-181007 #2: the receipt used to be removed only after the log was
  // redacted and published, so a failure in those steps left the old PASS usable.
  const sb = sandbox();
  assert.equal(review(sb, { primary: { review: PASS } }).code, 0);
  sb.git('add', '-A');
  assert.equal(assertPass(sb).status, 0);
  const real = readFileSync(path.join(sb.d, 'scripts', 'personal-paths.mjs'), 'utf8');
  writeFileSync(path.join(sb.d, 'scripts', 'personal-paths.mjs'), 'process.exit(1);\n'); // redaction now fails
  const r = review(sb, { primary: { review: FAIL } });
  writeFileSync(path.join(sb.d, 'scripts', 'personal-paths.mjs'), real);
  assert.equal(r.code, 1);
  assert.match(r.stdout, /personal-path redaction failed; nothing published/);
  assert.equal(r.log, null, 'nothing was published');
  assert.ok(!r.receipt(), 'the rejected content must not keep its old receipt');
  assert.equal(assertPass(sb).status, 1);
});
