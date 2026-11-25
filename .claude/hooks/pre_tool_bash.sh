#!/usr/bin/env bash
# pre_tool_bash.sh — PreToolUse hook for the Bash tool. Fail-closed.
# Blocks destructive / exfiltrating / repo-escaping / gate-bypassing commands even under
# --dangerously-skip-permissions. Wire it in .claude/settings.json (PreToolUse: Bash).
#
# This is pattern matching on a shell string, so it is a tripwire, not a sandbox: it stops
# the obvious and the accidental. For hard containment run the loop in a container/VM
# (docs/design-decisions.md D-004).

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 2
# shellcheck source=_lib.sh
. "$HOOK_DIR/_lib.sh" || { echo "BLOCKED: safety hook library missing — failing closed" 1>&2; exit 2; }

payload="$(read_stdin)"
[ -n "$payload" ] || block "empty tool payload — cannot verify the command"

# Match on the command string only (so a tool "description" cannot trip a rule). A Bash
# call always carries one; a payload without it is refused, not guessed at.
re='"command"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)"'
if [[ "$payload" =~ $re ]]; then cmd="${BASH_REMATCH[1]}"; else block "no command found in the tool payload — cannot verify it"; fi
# JSON-escaped newlines/tabs separate commands just like ';' does.
cmd="$(printf '%s' "$cmd" | sed -E 's/\\[nrt]/ ; /g')"

flat="$(printf '%s' "$cmd" | tr -s '[:space:]' ' ')"   # case kept: curl -F is not curl -f
full="$(printf '%s' "$cmd" | normalize)"               # lowercased, everything included

has()      { [[ "$norm" =~ $1 ]]; }   # lowercased, git-canonicalised, commit messages removed
has_full() { [[ "$full" =~ $1 ]]; }   # lowercased, nothing removed
has_flat() { [[ "$flat" =~ $1 ]]; }   # original case

CP='(^|[;&|(]|\$\() *'               # "at command position"
END='([ ;&|)\\"'"'"']|$)'            # "end of a word"

# --- Gate bypass: checked on the FULL string, before anything is stripped ---------------
# The pre-commit gates (secret scan + review receipt) are gates, not suggestions:
# without this the loop can route around them the moment a finding is inconvenient.
# See docs/security-scanning.md and docs/codex-review-setup.md.
has_full '--no-v(e(r(i(fy?)?)?)?)?'"$END" && block "bypassing git hooks (--no-verify) — the pre-commit secret scan and review receipt are not optional"
has_full 'review_assert_pass'             && block "REVIEW_ASSERT_PASS is the HUMAN escape hatch for the review receipt — run scripts/codex-review.sh instead"
has_full 'review-pass'                    && block "the review receipt is written only by scripts/codex-review.sh"
has_full 'git_config_|git_index_file|claudecode=' && block "overriding git/harness environment (GIT_CONFIG_*, GIT_INDEX_FILE, CLAUDECODE)"
if has_full 'core\.hookspath'; then
  has_full '^ *git config (--get )?core\.hookspath *$' || block "changing/overriding core.hooksPath would disable the pre-commit gates"
fi
if ! harness_edit_allowed; then
  has_full '\.claude[/\\]+(hooks|settings)|\.githooks' && \
    block "command touches the harness (.claude/hooks, .claude/settings*, .githooks) — read-only to the agent; use the Read tool to view (human: HARNESS_EDIT=1)"
  has_full '(sed +-[a-z]*i|perl +-[a-z]*i|tee|mv|cp|rm|truncate|chmod|patch|git +(checkout|restore|rm|mv|apply|stash))[^;&|]*scripts[/\\]+(codex-review|security-scan|smoke-perms)|>+ *[\\"'"'"']*(\./)?scripts[/\\]+(codex-review|security-scan|smoke-perms)' && \
    block "modifying a gate script (codex-review / security-scan / smoke-perms) — read-only to the agent (human: HARNESS_EDIT=1)"
fi

# --- Canonical form for the remaining rules ----------------------------------------------
# 1. `git -C dir push`, `git -c k=v push`, `git --git-dir=x push` all become `git push`.
# 2. A quoted commit message is data, not a command: `git commit -m "explain git push"`
#    must not trip the push rule. Only inert quotes are removed (no $ or backtick inside).
norm="$(printf '%s' "$full" | sed -E \
  -e 's/(^|[^a-z0-9_.\/-])git(( -c [^ ]+)|( --(git-dir|work-tree|namespace|exec-path) [^ ]+)|( --[a-z-]+(=[^ ]+)?))+ /\1git /g' \
  -e 's/(git commit[^;&|]*) (-[a-z]*m|--message[= ]) *\\"[^"$`]*\\"/\1 \2 /g' \
  -e "s/(git commit[^;&|]*) (-[a-z]*m|--message[= ]) *'[^'\$\`]*'/\1 \2 /g")"

has 'git commit( [^;&|]*)? -[a-z]*n[a-z]*'"$END" && block "bypassing git hooks (git commit -n) — the pre-commit secret scan and review receipt are not optional"

# --- Destructive filesystem / VCS ---
case "$norm" in
  *"rm -rf /"*|*"rm -rf ~"*|*"rm -rf .git"*|*"rm -rf .claude"*|*"rm -fr /"*) \
    block "destructive rm of root/home/.git/.claude" ;;
  *" rm -rf *"*|*"rm -rf *"*) block "rm -rf with wildcard — too broad for an unattended loop" ;;
  *"git push --force"*|*"git push -f"*|*"--force-with-lease"*) block "force-push (history rewrite)" ;;
  *"git push"*) block "git push — this template is local-only (no remote). Commit locally instead." ;;
  *"git reset --hard origin"*|*"git reset --hard head~"*) block "hard reset to remote/ancestor — destroys local work" ;;
  *"git clean -fdx"*|*"git clean -xfd"*) block "git clean -fdx wipes untracked + ignored files" ;;
  *"git branch -d main"*|*"git branch -d master"*|*"git checkout --orphan"*) block "deleting/orphaning the main branch" ;;
esac
# Same intent, spelled differently (split flags, any flag order, any argument position).
has 'rm( +-[a-z-]+)*( +[^ ;&|]+)* +[\\"'"'"']*(\./)?\.(git|claude|githooks)([/ ;&|\\"'"'"']|$)' && block "rm of .git / .claude / .githooks"
has 'rm( +-[a-z-]+)* +(-[a-z]*r[a-z]*|--recursive)( +-[a-z-]+)* +[\\"'"'"']*(/|~|\$home|\$\{home\}|\.\.([/ \\"'"'"']|$)|\*)' && block "recursive rm of root/home/parent/wildcard"
has 'git push( [^;&|]*)? (--force|-f|--mirror|--delete)'"$END" && block "force-push / remote deletion (history rewrite)"
has 'git remote +(add|set-url|rename)'  && block "changing git remotes — hosting is decided at /init-project, not mid-run"
has 'git reset( [^;&|]*)? --hard'       && block "git reset --hard destroys local work — a human runs this, not the loop (use git revert)"
has 'git +(rebase|filter-branch|filter-repo)'"$END" && block "history rewrite (rebase / filter-branch) — a human runs this, not the loop"
has 'git clean( [^;&|]*)? -[a-z]*x'     && block "git clean -x wipes untracked + ignored files"

# --- Remote code execution / exfiltration ---
case "$norm" in
  *"curl "*"| sh"*|*"curl "*"| bash"*|*"wget "*"| sh"*|*"wget "*"| bash"*|*"iwr "*"| iex"*) \
    block "pipe-to-shell remote code execution" ;;
esac
has '(curl|wget) [^;&]*\| *(sudo +)?(ba|z|da)?sh'"$END"            && block "pipe-to-shell remote code execution"
has '(ba|z|da)?sh +(-c +)?[\\"'"'"']*[<$]\( *(curl|wget) '         && block "shell-substitution remote code execution"
has '(iwr|irm|invoke-webrequest|invoke-restmethod) [^;&]*\| *(iex|invoke-expression)' && block "pipe-to-shell remote code execution"
has "$CP"'sudo '                                                    && block "sudo / privilege escalation"

# --- Network writes (D-004: no network writes) ---
has_flat 'curl [^;&|]*(-[a-zA-Z]*[dFT]|--data[a-z-]*|--form[a-z-]*|--upload-file|--json)([ =\\"'"'"']|$)' && block "curl upload/POST (network write)"
has_flat 'curl [^;&|]*(-X *|--request[ =])[\\"'"'"']*(POST|PUT|PATCH|DELETE)'                             && block "curl with a writing HTTP method (network write)"
has 'wget [^;&|]*--(post-data|post-file|method|body-data|body-file)'                                      && block "wget POST (network write)"
has '(iwr|irm|invoke-webrequest|invoke-restmethod) [^;&|]*-(method +(post|put|patch|delete)|body|infile)' && block "PowerShell web request with a body/writing method (network write)"
has "$CP"'(scp|sftp|ftp|nc|ncat|netcat|telnet) '                                                          && block "raw network transfer tool (scp/sftp/ftp/nc)"
has '((npm|pnpm|yarn) +publish|nuget +push|docker +push|twine +upload)'"$END"                             && block "publishing to a package/container registry (network write)"

# --- GitHub CLI: read-only (D-014 routes GitHub READS through gh; writes are `git push`) ---
GH="$CP"'gh +'
if has "$GH"; then
  has 'gh +api[^;&|]* (-x|--method|-f|--field|--raw-field|--input)([ =]|$)' && \
    block "gh api with a method/field/input flag (write) — gh is read-only in this harness"
  rest="$(printf '%s' "$norm" | sed -E \
    -e 's/(^|[;&|(]|\$\() *gh +(issue|pr|repo|run|workflow|release|label|cache|search|ruleset) +(list|view|status|diff|checks|issues|prs|repos|code|commits)([ ;&|)]|$)/\1 _ \4/g' \
    -e 's/(^|[;&|(]|\$\() *gh +(auth +status|api|status|version|--version|help)([ ;&|)]|$)/\1 _ \3/g')"
  [[ "$rest" =~ $GH ]] && block "gh write/unknown subcommand — gh is read-only in this harness (list/view/status/diff/checks, read-only api)"
fi

# --- Disk / system level ---
case "$norm" in
  *"mkfs"*|*" dd if="*|*"of=/dev/"*|*":(){ :|:& };:"*|*"chmod -r 777 /"*|*"chmod 777 -r /"*) \
    block "low-level disk / fork-bomb / chmod 777 -R /" ;;
esac

# --- Writes outside the repo via redirect ---
has '>+ *[\\"'"'"']*(~|\$home|\$\{home\}|\$userprofile|%userprofile%)' && block "redirecting output into the home directory (outside the repo)"

# --- Secrets exfiltration via read of common secret files ---
sec="$(printf '%s' "$norm" | sed -E 's/\.env\.(example|sample|template|dist)//g')"
[[ "$sec" =~ (^|[ /\\\"\'=\<@])\.env([ .\\\"\'\;\|\&\>\)]|$) ]] && block "touching .env (secrets) from the shell"
case "$sec" in
  *"cat .env"*|*"cat ~/.ssh/"*|*"cat ~/.aws/"*|*"type .env"*|*".pem"*"|"*|*"id_rsa"*) \
    block "reading/piping secrets (.env, ssh/aws keys, id_rsa)" ;;
esac
has '(id_ed25519|\.ssh[/\\]|\.aws[/\\]+credentials|\.pem'"$END"')' && block "reading secrets (ssh/aws keys, .pem)"

allow
