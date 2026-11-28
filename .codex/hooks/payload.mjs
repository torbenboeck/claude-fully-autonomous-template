// payload.mjs — decode a PreToolUse payload for the bash safety hooks.
// Hooks PARSE, they do not grep (docs/decisions.md): pattern-matching raw JSON misses every
// encoding (escaped key names, decoy keys, escaped whitespace inside a command).
//
// Usage: node payload.mjs file_path|contain <root>|command   (the hook payload on stdin)
//   file_path  prints the write target, decoded: tool_input.file_path, or notebook_path for
//              NotebookEdit. Requires a non-empty string with no control characters.
//   contain R  blocks unless the write target, resolved against project root R with links and
//              junctions followed (realpath of the nearest existing ancestor), lies inside R.
//              On success prints the RESOLVED path relative to R (lower-cased, '/' separators),
//              so the hook can repeat its protected-path rules on what the write really hits.
//   command    prints the decoded tool_input.command, lower-cased with whitespace runs collapsed
//              to one space (the fixed-string layer), then one NORMALISED line per simple command
//              (see normalise below), each preceded by the same command's words as written,
//              quotes removed (env prefixes and git options kept: the gate-bypass rules read
//              those). The hook applies its block rules to all of it.
//              The very first line is the decoded command with whitespace collapsed and CASE
//              KEPT (curl -F is an upload, curl -f is not); the lower-cased layers follow it.
// Exit 3 with a one-line reason on stdout when the payload is unusable; the hook blocks on it.
//
// No literal backslash appears in this file: characters are built from their codes so no tool
// or editor can decode an escape on the way into it.
import { lstatSync, readFileSync, realpathSync } from 'node:fs';
import path from 'node:path';

const ch = (n) => String.fromCharCode(n);
const BS = ch(92), NL = ch(10), SQ = ch(39), DQ = ch(34), BT = ch(96);
const isSpace = (c) => c === ' ' || c === ch(9) || c === ch(11) || c === ch(12) || c === ch(13);

function fail(m) { process.stdout.write(m); process.exit(3); }
const isObj = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);

// --- Tokeniser: shell words and control operators, quotes removed, escapes resolved ---------
// Not a full shell parser. It covers what changes how a command READS: quoting, backslash
// escapes, any whitespace, and the operators that separate commands (; & && || | |& newline,
// ( ) and command substitution $( ... ) or backticks).
//
// What it does NOT model it refuses (fail closed, exit 3) instead of guessing at, so the hook
// blocks: ANSI-C and locale quoting ($'...', $"...") and brace expansion ({a,b}, {a..b}) in any
// unquoted word (review 20261125-140928: rm -rf $'/' and {git,push} origin main read as
// harmless). Words are tracked twice: w is the word after quote removal, u its UNQUOTED
// skeleton (each quoted or escaped part becomes 'q'), which is what the brace test looks at.
// A '$' right before '{' is parameter expansion, not brace expansion.
const BRACE = /(^|[^$])[{][^{}]*(,|[.][.])[^{}]*[}]/;
// Index of the ')' closing a '$(' whose body starts at k (nesting counted), or s.length.
// Quote-aware: a ')' inside quotes or escaped does not close it ("$(printf ')'; git push)" ended
// early and hid the push: Codex review 20261125-173850 #1). Inside $( ) quoting starts afresh.
// A case clause's bare ')' would close it early too, and case is not modelled: block.
function closeParen(s, k) {
  let depth = 1;
  for (let i = k; i < s.length; i++) {
    const c = s[i];
    if (c === BS) { i++; continue; }
    if (c === SQ) { const j = s.indexOf(SQ, i + 1); if (j < 0) return s.length; i = j; continue; }
    if (c === DQ) { i++; while (i < s.length && s[i] !== DQ) { if (s[i] === BS) i++; i++; } continue; }
    if (c === '(') depth++;
    else if (c === ')' && --depth === 0) {
      if (/(^|[^A-Za-z0-9_])case([^A-Za-z0-9_]|$)/.test(s.slice(k, i))) fail('case inside a command substitution: the hook does not model it, so it blocks');
      return i;
    }
  }
  return s.length;
}

function tokenise(s) {
  const toks = []; let w = null; let u = ''; let i = 0; let inBT = false; let wr = false;
  const flush = () => {
    if (w !== null) {
      if (BRACE.test(u)) fail('brace expansion in ' + w + ': the hook does not model it, so it blocks (quote the braces if they are literal)');
      toks.push({ w, r: wr }); w = null;
    }
    u = ''; wr = false;
  };
  const op = (o) => { flush(); toks.push({ op: o }); };
  // A command substitution is marked GLUED ('$(+') when it continues a word (x=$(date),
  // g$(echo it)), so normaliseLines can tell a value from a command name.
  const sub = (body) => { const g = !!w; flush(); toks.push({ op: g ? '$(+' : '$(' }, ...tokenise(body), { op: ')' }); w = ''; };
  while (i < s.length) {
    const c = s[i];
    if (c === BS) { if (s[i + 1] === NL) { i += 2; continue; } w = (w ?? '') + (s[i + 1] ?? ''); u += 'q'; i += 2; continue; }
    if (c === SQ) { const j = s.indexOf(SQ, i + 1); const e = j < 0 ? s.length : j; w = (w ?? '') + s.slice(i + 1, e); u += 'q'; i = e + 1; continue; }
    if (c === DQ) {
      i++; w = w ?? ''; u += 'q';
      while (i < s.length && s[i] !== DQ) {
        if (s[i] === BS && i + 1 < s.length && [DQ, BS, '$', BT, NL].includes(s[i + 1])) { if (s[i + 1] !== NL) w += s[i + 1]; i += 2; continue; }
        // A substitution inside double quotes is still a command: tokenise its body on its own
        // (Codex review 20261125-115908 #1: echo "$(git -C . push)" read as one quoted word).
        if (s[i] === '$' && s[i + 1] === '(') { const e = closeParen(s, i + 2); sub(s.slice(i + 2, e)); i = e + 1; continue; }
        if (s[i] === BT) { const j = s.indexOf(BT, i + 1); const e = j < 0 ? s.length : j; sub(s.slice(i + 1, e)); i = e + 1; continue; }
        w += s[i]; i++;
      }
      i++; continue;
    }
    if (isSpace(c)) { flush(); i++; continue; }
    if (c === NL) { op(';'); i++; continue; }
    if (c === '#' && w === null) { while (i < s.length && s[i] !== NL) i++; continue; }
    if (c === '$' && (s[i + 1] === SQ || s[i + 1] === DQ)) fail('ANSI-C or locale quoting (' + c + s[i + 1] + '...): the hook does not model it, so it blocks');
    if (c === '$' && s[i + 1] === '(') { op(w ? '$(+' : '$('); i += 2; continue; }
    if (c === BT) { op(inBT ? ')' : (w ? '$(+' : '$(')); inBT = !inBT; i++; continue; }
    // A redirection (>, >>, 2>&1, &>, <, <<, <<<, >|) is a word of its own, marked r: normaliseLines
    // drops it and, when the operator stands alone, its target word, so '> /dev/null git push' and
    // 'git>/dev/null push' read as 'git push' (Codex review 20261125-171754 #1). A digits-only
    // word right before it is its fd number (2>err).
    if (c === '>' || c === '<' || (c === '&' && s[i + 1] === '>')) {
      if (w !== null && !/^[0-9]+$/.test(w)) flush();
      let o = c; i++;
      while (i < s.length && o.length < 3 && (s[i] === '>' || s[i] === '<' || s[i] === '&' || s[i] === '|')) { o += s[i]; i++; }
      w = (w ?? '') + o; u += o; wr = true; continue;
    }
    if (c === '|') { if (s[i + 1] === '|') { op('||'); i += 2; } else { op('|'); i += s[i + 1] === '&' ? 2 : 1; } continue; }
    if (c === '&') { if (s[i + 1] === '&') { op('&&'); i += 2; } else { op('&'); i++; } continue; }
    if (c === ';' || c === '(' || c === ')') { op(c); i++; continue; }
    w = (w ?? '') + c; u += c; i++;
  }
  flush();
  return toks;
}

const base = (w) => { const p = w.split('/').pop().split(BS).pop(); return p.toLowerCase().replace(/[.]exe$/, ''); };
const isAssign = (w) => /^[A-Za-z_][A-Za-z0-9_]*=/.test(w);
const home = (w) => w.replace(/^[$][{]?HOME[}]?(?=$|[/])/, '~');
const WRAPPERS = new Set(['command', 'builtin', 'exec', 'nohup', 'time', 'nice', 'env', 'doas', 'stdbuf', 'timeout']);
// Wrapper options that take a separate argument (short form also matched as the last letter of
// a combined flag, e.g. env -iu NAME).
const WRAP_ARG = {
  env: ['-u', '--unset', '-C', '--chdir'], nice: ['-n', '--adjustment'],
  timeout: ['-s', '--signal', '-k', '--kill-after'], stdbuf: ['-i', '-o', '-e', '--input', '--output', '--error'],
  exec: ['-a'], time: ['-f', '--format', '-o', '--output'], doas: ['-u', '-C'],
};
const SHELLS = new Set(['sh', 'bash', 'zsh', 'dash', 'ksh']);
const FETCHERS = new Set(['curl', 'wget', 'iwr', 'invoke-webrequest', 'irm', 'invoke-restmethod', 'aria2c', 'fetch']);
// Anything that runs code read from stdin. A fetcher piped into ANY of these emits the canonical
// line 'curl x | sh', which the pipe-to-shell rule matches whatever the names were (Codex review
// 20261125-173850 #3: curl | dash, zsh, ksh exited 0).
const RUNNERS = new Set([...SHELLS, 'fish', 'csh', 'tcsh', 'busybox', 'iex', 'invoke-expression', 'pwsh',
  'powershell', 'python', 'python3', 'node', 'perl', 'ruby', 'php', 'source', '.']);
// 'time' is NOT here: as a wrapper its options (-p, -f FMT) are consumed (Codex review 20261125-181657 #1).
const KEYWORDS = new Set(['if', 'then', 'else', 'elif', 'do', 'while', 'until', '!', '{']);

// Short flags, combined or not, plus long flags mapped to their short letter.
function flagSet(args, longMap = {}) {
  const f = new Set(); const rest = []; let endOpts = false;
  for (const a of args) {
    if (!endOpts && a === '--') { endOpts = true; continue; }
    if (!endOpts && a.startsWith('--')) { const k = a.slice(2).split('=')[0]; f.add(longMap[k] ?? '--' + k); continue; }
    if (!endOpts && a.startsWith('-') && a.length > 1) { for (const l of a.slice(1)) f.add(l); continue; }
    rest.push(a);
  }
  return { f, rest };
}

// Strip what stands in front of the real command: env assignments, shell keywords (if, then,
// do, while, ! ...: Codex review 20261125-115908 #3), wrappers with their options, and sudo
// (recorded, since sudo is itself blocked). Used for normalisation AND pipeline endpoints, so a
// wrapper cannot hide a pipe into a shell either (same review, #2).
function strip(words) {
  const ws = words.slice(); const sudo = [];
  for (;;) {
    while (ws.length && (isAssign(ws[0]) || KEYWORDS.has(ws[0]))) ws.shift();
    if (!ws.length) return { ws, sudo };
    const n = base(ws[0]);
    if (n === 'sudo') {
      sudo.push('sudo ' + ws.slice(1).join(' '));
      ws.shift();
      while (ws.length && ws[0].startsWith('-')) { const o = ws.shift(); if (['-u', '-g', '-U', '-C', '-h', '-p'].includes(o)) ws.shift(); }
      continue;
    }
    if (WRAPPERS.has(n)) {
      // Options that take an argument consume it: 'env -u UNUSED git push' left UNUSED as the
      // command name (Codex review 20261125-171754 #1). env -S re-splits a string into a new
      // command line; that is not modelled, so it blocks.
      ws.shift();
      const takes = WRAP_ARG[n] ?? [];
      let positional = n === 'timeout' ? 1 : 0; // timeout's DURATION
      while (ws.length) {
        const a = ws[0];
        if (a === '--') { ws.shift(); break; }
        if (a.startsWith('-') && a.length > 1) {
          // getopt_long accepts any unambiguous prefix (--sp for --split-string, --un for --unset).
          const k = a.split('=')[0];
          const isLong = (full) => a.startsWith('--') && k.length > 3 && full.startsWith(k);
          if (n === 'env' && (isLong('--split-string') || /^-[A-Za-z]*S/.test(a))) fail('env -S (split string): the hook does not model it, so it blocks');
          ws.shift();
          // Short flags are read as getopt does: the FIRST letter that takes an argument takes the
          // rest of the word as its value ('env -uu git' unsets u, so git is the command: Codex
          // review 20261125-173850 #2) and consumes the next word only when nothing follows it.
          let consume = false;
          if (a.startsWith('--')) consume = !a.includes('=') && takes.some((t) => t.startsWith('--') && isLong(t));
          else for (let q = 1; q < a.length; q++) if (takes.includes('-' + a[q])) { consume = q === a.length - 1; break; }
          if (consume && ws.length) ws.shift();
          continue;
        }
        if (isAssign(a)) { ws.shift(); continue; }
        if (positional > 0) { positional--; ws.shift(); continue; }
        break;
      }
      continue;
    }
    return { ws, sudo };
  }
}

// One simple command (array of words) -> normalised lines.
function canon(words, depth) {
  const { ws, sudo } = strip(words);
  // The words as written (quotes removed) come first: strip() below drops env assignments and
  // the git branch drops git's own options, and the harness's gate-bypass rules are about exactly
  // those (REVIEW_ASSERT_PASS=0 git commit, git -c core.hooksPath=... commit).
  const out = [words.join(' '), ...sudo];
  if (!ws.length) return out;
  const n = base(ws[0]); const args = ws.slice(1);
  if (SHELLS.has(n)) {
    const ci = args.findIndex((a) => /^-[a-z]*c[a-z]*$/.test(a));
    if (ci >= 0 && args[ci + 1] !== undefined && depth < 4) out.push(...normaliseLines(args[ci + 1], depth + 1));
  }
  if (n === 'eval' && depth < 4) out.push(...normaliseLines(args.join(' '), depth + 1));
  if (n === 'rm') {
    const { f, rest } = flagSet(args, { recursive: 'r', force: 'f' });
    const flags = (f.has('r') || f.has('R') ? 'r' : '') + (f.has('f') ? 'f' : '');
    const lead = 'rm' + (flags ? ' -' + flags : '');
    if (!rest.length) out.push(lead);
    for (const t of rest) out.push(lead + ' ' + home(t));
    return out;
  }
  if (n === 'git') {
    let i = 0;
    while (i < args.length && args[i].startsWith('-')) { const o = args[i]; i += ['-C', '-c'].includes(o) ? 2 : 1; }
    const sub = (args[i] ?? '').toLowerCase(); const sa = args.slice(i + 1);
    if (sub === 'push') {
      const { f, rest } = flagSet(sa);
      const force = f.has('f') || f.has('--force') || f.has('--force-with-lease') || f.has('--force-if-includes') || rest.some((r) => r.startsWith('+'));
      out.push('git push' + (force ? ' --force' : '') + (rest.length ? ' ' + rest.join(' ') : ''));
      return out;
    }
    if (sub === 'reset') {
      const hard = sa.includes('--hard'); const rest = sa.filter((a) => a !== '--hard');
      out.push('git reset' + (hard ? ' --hard' : '') + (rest.length ? ' ' + rest.join(' ') : ''));
      return out;
    }
    if (sub === 'clean') {
      const { f } = flagSet(sa, { force: 'f' });
      out.push('git clean ' + (f.has('f') && f.has('d') && f.has('x') ? '-fdx' : '-' + [...f].join('')));
      return out;
    }
    if (sub === 'branch') {
      const { f, rest } = flagSet(sa, { delete: 'd', force: 'f' });
      if (f.has('d') || f.has('D')) { for (const b of rest) out.push('git branch -d ' + b); return out; }
    }
    out.push(['git', sub, ...sa].join(' '));
    return out;
  }
  if (n === 'chmod') {
    const { f, rest } = flagSet(args, { recursive: 'R' });
    out.push('chmod' + (f.has('R') || f.has('r') ? ' -r' : '') + ' ' + rest.map(home).join(' '));
    return out;
  }
  out.push([n, ...args.map(home)].join(' '));
  return out;
}

function normaliseLines(s, depth = 0) {
  const toks = tokenise(s); const lines = []; let cur = []; let prevName = null; let pipedFrom = null;
  const end = (o) => {
    // A download piped into a group ('curl x | ( sh )', 'curl x | { cd /; sh; }') would need the
    // pipe's provenance carried through the group's commands. Not modelled: block (Codex review
    // 20261125-181657 #2).
    if (pipedFrom && ((o === '(' && !cur.length) || cur[0] === '{')) fail('a download piped into a ( ) or { } group: the hook does not model it, so it blocks');
    if (cur.length) {
      const { ws } = strip(cur);
      // Whatever strip() could not account for leaves an option as the "name" (time -p git
      // push did): a command name never starts with '-', so block.
      if (ws.length && ws[0].startsWith('-')) fail('option ' + ws[0] + ' where the command name should be: the hook does not model it, so it blocks');
      // A command NAME that comes from a variable or a substitution ($x push, $(echo git) push,
      // g$(echo it) push) is not modelled: block. A substitution stands here as the word '$()'.
      if (ws.length && (ws[0].includes('$') || ws[0].includes(BT))) fail('variable or substitution as the command name (' + ws[0] + '): the hook does not model it, so it blocks');
      const name = ws.length ? base(ws[0]) : '';
      if (pipedFrom && RUNNERS.has(name)) lines.push(pipedFrom + ' x | ' + name, 'curl x | sh');
      lines.push(...canon(cur, depth));
      prevName = name;
    }
    // Sticky within one pipeline: curl x | tee f | sh still pipes the download into sh.
    pipedFrom = o === '|' ? (FETCHERS.has(prevName) ? prevName : pipedFrom) : null;
    cur = [];
  };
  const stack = []; let skip = false;
  for (const t of toks) {
    if (t.op) skip = false;
    else if (t.r) { skip = /^[0-9]*[<>&|]+$/.test(t.w); continue; }
    else if (skip) { skip = false; continue; }
    if (t.op === '$(' || t.op === '$(+') {
      stack.push({ cur, glued: t.op === '$(+', prevName, pipedFrom });
      cur = []; prevName = null; pipedFrom = null; continue;
    }
    if (t.op === '(') { end('('); stack.push(null); continue; }
    if (t.op === ')') {
      end(')');
      const fr = stack.pop();
      if (fr) {
        ({ cur, prevName, pipedFrom } = fr);
        if (fr.glued && cur.length) cur[cur.length - 1] += '$()'; else cur.push('$()');
      }
      continue;
    }
    if (t.op) end(t.op); else cur.push(t.w);
  }
  end(null);
  return lines;
}

let payload;
try { payload = JSON.parse(readFileSync(0, 'utf8')); } catch { fail('payload is not valid JSON'); }
if (!isObj(payload)) fail('payload is not a JSON object');
if (!isObj(payload.tool_input)) fail('payload has no tool_input object');

function filePath() {
  const p = payload.tool_input.file_path ?? payload.tool_input.notebook_path;
  if (typeof p !== 'string' || p === '') fail('no file_path string in tool_input — cannot verify the target is in the repo');
  if ([...p].some((c) => c.charCodeAt(0) < 32 || c.charCodeAt(0) === 127)) fail('control character in write path');
  return p;
}

// --- Containment on the FILESYSTEM, not the text (Codex review, round 3) --------------------
// A text prefix check passes 'tmp/link/x' when tmp/link is a symlink or junction to a directory
// outside the repo. Resolve the target as the write would: a relative path against the project
// root (not the hook's working directory), then the nearest EXISTING ancestor through realpath
// (links and junctions followed), with the not-yet-existing tail appended. The root gets the
// same treatment. Anything that cannot be resolved blocks (fail closed).
const WIN = process.platform === 'win32';
// Git Bash hands POSIX drive paths (/c/repo/...); node on Windows reads them as C:/c/repo.
const nativePath = (x) => {
  const s = x.split(BS).join('/');
  const m = WIN && /^[/]([a-zA-Z])([/]|$)/.exec(s);
  return m ? m[1] + ':/' + s.slice(3) : s;
};
function realish(abs) {
  let a = abs; const tail = [];
  for (;;) {
    try { lstatSync(a); break; } catch (e) {
      if (e.code !== 'ENOENT' && e.code !== 'ENOTDIR') fail('cannot inspect ' + a + ' (' + e.code + ')');
      const up = path.dirname(a);
      if (up === a) fail('no existing ancestor for ' + abs);
      tail.unshift(path.basename(a)); a = up;
    }
  }
  let r;
  try { r = realpathSync.native(a); } catch (e) { fail('cannot resolve ' + a + ' (' + e.code + '): a dangling link?'); }
  return path.join(r, ...tail);
}

const mode = process.argv[2];
if (mode === 'file_path') {
  process.stdout.write(filePath());
} else if (mode === 'contain') {
  const root = process.argv[3];
  if (typeof root !== 'string' || root === '') fail('contain: no project root given');
  const p = filePath();
  const rootAbs = path.resolve(nativePath(root));
  const r = realish(rootAbs);
  const t = realish(path.resolve(rootAbs, nativePath(p)));
  const fold = (x) => (WIN || process.platform === 'darwin' ? x.toLowerCase() : x);
  const rs = r.endsWith(path.sep) ? r : r + path.sep;
  if (fold(t) !== fold(r) && !fold(t).startsWith(fold(rs))) fail('write to ' + p + ' resolves to ' + t + ', outside the project root ' + r + ' (link or junction)');
  // The secret and .git checks in the hook read the SPELLING. A junction 'alias' to .git, or a
  // link to .env under a harmless name, resolves to a protected file that is still inside the
  // repo (Codex review 20261125-171754 #2). Repeat both checks on the resolved path (realpath
  // also expands 8.3 short names such as GIT~1). A hard link has no target to resolve, so an
  // existing file with more than one link blocks.
  const rel = path.relative(r, t).split(path.sep).join('/').toLowerCase();
  if (rel.split('/').includes('.git')) fail('write to ' + p + ' resolves into .git internals (' + t + ')');
  if (/[.]env$|[.]env[.]|[.]pem$|[.]key$|id_rsa/.test(rel)) fail('write to ' + p + ' resolves to a secret file (' + t + ')');
  let st = null;
  try { st = lstatSync(t); } catch (e) { if (e.code !== 'ENOENT' && e.code !== 'ENOTDIR') fail('cannot inspect ' + t + ' (' + e.code + ')'); }
  if (st && st.isFile() && st.nlink > 1) fail('write to ' + p + ': the file has ' + st.nlink + ' hard links, so its other names cannot be checked');
  process.stdout.write(rel);
} else if (mode === 'command') {
  const c = payload.tool_input.command;
  if (typeof c !== 'string') fail('no command string in tool_input');
  const collapsed = c.toLowerCase().split('').map((x) => (isSpace(x) || x === NL ? ' ' : x)).join('').replace(/ +/g, ' ');
  const lines = normaliseLines(c).map((l) => ' ' + l.toLowerCase() + ' ');
  const cased = c.split('').map((x) => (isSpace(x) || x === NL ? ' ' : x)).join('').replace(/ +/g, ' ');
  process.stdout.write([' ' + cased + ' ', ' ' + collapsed + ' ', ...lines].join(NL));
} else {
  fail('payload.mjs: unknown mode ' + String(mode));
}
