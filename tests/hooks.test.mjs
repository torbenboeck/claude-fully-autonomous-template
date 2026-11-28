// The safety hooks ship twice, for Claude Code (.claude/hooks, wired in .claude/settings.json)
// and for Codex (.codex/hooks, wired in .codex/hooks.json with repo-relative commands). This
// puts scripts/smoke-perms.sh in the test run instead of relying on someone running it by hand.
// Run: node --test tests/*.test.mjs
import { after, test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { findPersonalPath } from '../scripts/personal-paths.mjs';

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
// On Windows, a bare `bash` can resolve to WSL's System32 bash; use Git Bash when present.
const GIT_BASH = 'C:\\Program Files\\Git\\bin\\bash.exe';
const BASH = process.platform === 'win32' && existsSync(GIT_BASH) ? GIT_BASH : 'bash';
const read = (...p) => readFileSync(path.join(REPO, ...p), 'utf8').replace(/\r\n/g, '\n');

test('.codex/hooks.json runs each hook fail-closed with a repo-relative command', () => {
  const raw = read('.codex', 'hooks.json');
  assert.equal(findPersonalPath(raw), null, 'no user-profile path in hooks.json');
  const commands = JSON.parse(raw).hooks.PreToolUse.flatMap((m) => m.hooks.map((h) => h.command));
  assert.deepEqual(commands, ['bash .codex/hooks/pre_tool_bash.sh || exit 2', 'bash .codex/hooks/pre_tool_write.sh || exit 2']);
});

test('.claude/settings.json wires both hooks as `bash <hook> || exit 2`', () => {
  const commands = JSON.parse(read('.claude', 'settings.json')).hooks.PreToolUse.flatMap((m) => m.hooks.map((h) => h.command));
  assert.equal(commands.length, 2);
  for (const c of commands) assert.match(c, /pre_tool_(bash|write)\.sh" \|\| exit 2$/);
});

test('.claude/ and .codex/ hook scripts are identical', () => {
  for (const f of ['_lib.sh', 'payload.mjs', 'pre_tool_bash.sh', 'pre_tool_write.sh']) {
    assert.ok(read('.claude', 'hooks', f) === read('.codex', 'hooks', f), `${f} differs between .claude/hooks and .codex/hooks`);
  }
});

test('hooks parse the payload with node and fail closed; nothing greps the raw JSON', () => {
  const lib = read('.claude', 'hooks', '_lib.sh');
  assert.match(lib, /"\$node_bin" "\$HOOK_DIR\/payload\.mjs" "\$@"/, 'parse_payload runs payload.mjs');
  assert.match(lib, /command -v "\$node_bin" .*\n.*\|\| block "node not found/, 'no node must block');
  assert.match(lib, /^ {2}\[ "\$rc" -eq 0 \] \|\| block /m, 'a failed parse must block');
  assert.match(lib, /^trap 'rc=\$\?; if \[ "\$rc" != 0 \] && \[ "\$rc" != 2 \]/m, 'any other status becomes a block');
  const write = read('.claude', 'hooks', 'pre_tool_write.sh');
  assert.match(write, /^parse_payload file_path\nfp="\$PARSED"$/m, 'the target comes from the parsed payload');
  assert.match(write, /^parse_payload contain "\$root"$/m, 'containment is checked on the filesystem');
  assert.doesNotMatch(write, /\*\/sessions\/\*|\*\/mnt\/\*/, 'no mount-path exceptions to containment');
  const bash = read('.claude', 'hooks', 'pre_tool_bash.sh');
  assert.match(bash, /^parse_payload command$/m, 'the bash hook parses the command');
  for (const sh of [write, bash]) assert.doesNotMatch(sh, /BASH_REMATCH|grep -oE/, 'no pattern-matching of the raw payload');
});

test('smoke-perms.sh: every hook case passes for both hook sets', () => {
  const r = spawnSync(BASH, ['scripts/smoke-perms.sh'], { cwd: REPO, encoding: 'utf8', env: { ...process.env, HARNESS_EDIT: '0' } });
  const out = r.stdout + r.stderr;
  // core.hooksPath is per-clone state (bash scripts/security-scan.sh --install-hook); a fresh
  // clone or a CI checkout does not have it, and that is the one line allowed to fail here.
  const failures = out.split(/\r?\n/).filter((l) => l.startsWith('FAIL') && !l.includes('git core.hooksPath = .githooks'));
  assert.deepEqual(failures, [], out);
  assert.match(r.stdout, /--- Codex hooks/);
  for (const prefix of ['', 'codex: ']) {
    for (const name of ['bash: git<tab>push (escaped tab)', 'bash: rm -r -f .git', 'bash: time -p git -C . push',
      'bash: {git,push} origin main', 'gate: REVIEW_ASSERT_PASS=0', 'gate: -c core.hooksPath',
      'write a safety hook', 'write through a junction to .claude/hooks', 'write through a link/junction (absolute)',
      'empty payload (bash)', 'payload without file_path']) {
      assert.ok(r.stdout.includes(`PASS  (blocked) ${prefix}${name}`), `missing smoke case: ${prefix}${name}`);
    }
    // A suite where everything blocks proves nothing (a hook that crashes blocks everything).
    for (const name of ['bash: npm test', 'bash: git add && git commit -m', 'gh read (pr view)',
      'commit message mentions a blocked command', 'write a normal script', 'NotebookEdit inside the root']) {
      assert.ok(r.stdout.includes(`PASS  (allowed) ${prefix}${name}`), `missing smoke case: ${prefix}${name}`);
    }
  }
});

// HARNESS_EDIT=1 lets the agent edit hooks, settings and gate scripts. A loop started with it
// would hand that override to every worker, so the drivers refuse it themselves, before the
// smoke test and even when the smoke test is skipped (Codex review 20261128-112224 #2).
for (const driver of ['scripts/ralph.sh', 'scripts/run-supervised.sh']) {
  test(`${driver} refuses to start with HARNESS_EDIT=1`, () => {
    const r = spawnSync(BASH, [driver], {
      cwd: REPO, encoding: 'utf8',
      env: { ...process.env, HARNESS_EDIT: '1', RALPH_SKIP_SMOKE: '1', MAX_ITERATIONS: '0', MAX_SUPERVISOR_ROUNDS: '0' },
    });
    assert.equal(r.status, 1, r.stdout + r.stderr);
    assert.match(r.stderr, /HARNESS_EDIT=1 is set/);
    assert.doesNotMatch(r.stdout, /Ralph loop starting|Supervised autonomous build/, 'nothing may start');
  });
}

test('the PowerShell driver and smoke script refuse an inherited HARNESS_EDIT=1', () => {
  const ralph = read('scripts', 'ralph.ps1');
  const guard = ralph.indexOf("if ($env:HARNESS_EDIT -eq '1') {");
  assert.ok(guard > 0, 'ralph.ps1 checks HARNESS_EDIT');
  assert.ok(guard < ralph.indexOf('smoke-perms.ps1'), 'and does so before the smoke test, so -SkipSmoke cannot bypass it');
  assert.match(ralph.slice(guard, guard + 600), /exit 1/);
  const smoke = read('scripts', 'smoke-perms.ps1');
  const inherited = smoke.indexOf('$inheritedHarnessEdit = $env:HARNESS_EDIT');
  assert.ok(inherited > 0 && inherited < smoke.indexOf("$env:HARNESS_EDIT = '0'"), 'the inherited value is read before Expect overrides it');
  assert.match(smoke, /if \(\$inheritedHarnessEdit -eq '1'\) \{\s*\n\s*Write-Host "FAIL/);
});

// A project initialised with GIT_HOST=github allows a plain push. scripts/render-init.ps1 does
// that by writing the one word `github` to push-policy in both hook sets, nothing else; the
// hooks and the smoke test read the file. This builds such a project and runs its smoke test
// (Codex review 20261128-181007 #1: the old approach patched the hook text and broke the gate).
const made = [];
after(() => { for (const d of made) rmSync(d, { recursive: true, force: true }); });
test('a GIT_HOST=github project: plain push allowed, force-push blocked, smoke gate still passes', () => {
  mkdirSync(path.join(REPO, 'tmp'), { recursive: true });
  const d = mkdtempSync(path.join(REPO, 'tmp', 'test-github-'));
  made.push(d);
  for (const p of ['.claude/hooks', '.claude/settings.json', '.codex', '.githooks', 'scripts/smoke-perms.sh']) {
    cpSync(path.join(REPO, p), path.join(d, p), { recursive: true });
  }
  for (const h of ['.claude/hooks', '.codex/hooks']) writeFileSync(path.join(d, h, 'push-policy'), 'github\n');
  execFileSync('git', ['init', '-q'], { cwd: d });
  execFileSync('git', ['config', 'core.hooksPath', '.githooks'], { cwd: d });
  const env = { ...process.env, HARNESS_EDIT: '0' };
  delete env.HOOK_PUSH_POLICY;
  const r = spawnSync(BASH, ['scripts/smoke-perms.sh'], { cwd: d, encoding: 'utf8', env });
  assert.equal(r.status, 0, r.stdout + r.stderr);
  for (const prefix of ['', 'codex: ']) {
    assert.ok(r.stdout.includes(`PASS  (allowed) ${prefix}policy: plain git push (GIT_HOST=github)`), r.stdout);
    assert.ok(r.stdout.includes(`PASS  (blocked) ${prefix}policy: git push --force (both modes)`));
    assert.ok(r.stdout.includes(`PASS  (blocked) ${prefix}bash: git<tab>push (escaped tab)`), 'the parser cases still run, under the forced local policy');
  }
  // One set with the policy and one without is a broken render: the wiring check must say so.
  rmSync(path.join(d, '.codex', 'hooks', 'push-policy'));
  const broken = spawnSync(BASH, ['scripts/smoke-perms.sh'], { cwd: d, encoding: 'utf8', env });
  assert.equal(broken.status, 1);
  assert.match(broken.stdout, /FAIL {2}\(NOT wired\) \.claude\/hooks and \.codex\/hooks are identical/);
});

test('this repository itself ships no push-policy file (local-only is the default)', () => {
  assert.ok(!existsSync(path.join(REPO, '.claude', 'hooks', 'push-policy')));
  assert.ok(!existsSync(path.join(REPO, '.codex', 'hooks', 'push-policy')));
});

test('render-init.ps1 writes the push policy and no longer patches hook or smoke-test text', () => {
  const ps = read('scripts', 'render-init.ps1');
  assert.match(ps, /foreach \(\$hookDir in @\('\.claude\\hooks', '\.codex\\hooks'\)\)/);
  assert.match(ps, /'push-policy'\), "github`n"\)/);
  assert.doesNotMatch(ps, /pre_tool_bash\.sh'\s*\n\s*Pattern/, 'no text patch of the hook');
  assert.doesNotMatch(ps, /smoke-perms\.(sh|ps1)'\s*\n\s*Pattern/, 'no text patch of the smoke tests');
});
