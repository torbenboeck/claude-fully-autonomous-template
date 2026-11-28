#!/usr/bin/env bash
# pre_tool_bash.sh — PreToolUse hook for the Bash tool. Fail-closed.
# Blocks destructive / exfiltrating / repo-escaping / gate-bypassing commands even under
# --dangerously-skip-permissions. Wire it in .claude/settings.json (PreToolUse: Bash).
#
# This is a TRIPWIRE, not a sandbox (docs/design-decisions.md D-004, D-021): it stops the plain
# and the accidental spelling of a blocked command, and every case in scripts/smoke-perms.sh.
# It is not proof against a deliberately obfuscated command. For hard containment run the loop
# in a container/VM.

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 2
# shellcheck source=_lib.sh
. "$HOOK_DIR/_lib.sh" || { echo "BLOCKED: safety hook library missing — failing closed" 1>&2; exit 2; }

payload="$(read_stdin)"
[ -n "$payload" ] || block "empty tool payload — cannot verify the command"

# Hooks PARSE the payload, they do not grep it (D-021). Matching the raw JSON let an escape hide
# a command ("git<tab>push" and a unicode-escaped space both passed). parse_payload (_lib.sh)
# decodes tool_input.command and NORMALISES it: words split on any whitespace, quotes and
# escapes removed, combined short flags expanded (rm -r -f, rm -fr and rm -rf are one form),
# env prefixes and wrappers (env, command, nohup, time, a path like /usr/bin/rm) stripped,
# bash -c and eval bodies recursed into, $HOME resolved to ~. What the parser does not model
# ($'..', brace expansion, a variable or substitution as the command name, a download piped
# into a group) it refuses, and the hook blocks.
# Only tool_input.command is read, so a tool "description" cannot trip a rule.
NL=$'\n'
parse_payload command
flat="${PARSED%%"$NL"*}"              # decoded, whitespace collapsed, case kept: curl -F is not curl -f
lower="${PARSED#*"$NL"}"
full="${lower%%"$NL"*}"                # the same, lower-cased; quotes still in place
lines=""                              # per simple command: its words as written, then its normalised form
case "$lower" in *"$NL"*) lines="${lower#*"$NL"}" ;; esac
# The layers are joined with ' ; ' so that a rule's "rest of this command" ([^;&|]*) can never
# run on from one simple command into the next.
all="$full ; ${lines//"$NL"/ ; }"

# A commit message is data, not a command: `git commit -m "explain git push"` must not trip the
# push rule. For the destructive rules below, an inert quoted message (no $ or backtick inside)
# is removed from the decoded command, and a `git commit` line keeps only its flags. The
# gate-bypass rules run BEFORE this, on everything.
full_c="$(printf '%s' "$full" | sed -E \
  -e 's/(git commit[^;&|]*) (-[a-z]*m|--message[= ]) *"[^"$`]*"/\1 \2 /g' \
  -e "s/(git commit[^;&|]*) (-[a-z]*m|--message[= ]) *'[^'\$\`]*'/\1 \2 /g")"
lines_c=""
while IFS= read -r l; do
  case "$l" in
    " git commit "*)
      read -ra words <<< "$l"
      l=" git commit"
      for w in "${words[@]:2}"; do case "$w" in -*) l+=" $w" ;; esac; done
      l+=" " ;;
  esac
  lines_c+="$l$NL"
done <<< "$lines"
norm="$full_c ; ${lines_c//"$NL"/ ; }"

has()      { [[ "$norm" =~ $1 ]]; }   # commit messages removed
has_full() { [[ "$all"  =~ $1 ]]; }   # nothing removed
has_flat() { [[ "$flat" =~ $1 ]]; }   # original case

CP='(^|[;&|(]|\$\() *'               # "at command position" (every joined line starts one)
END='([ ;&|)\\"'"'"']|$)'            # "end of a word"

# --- Gate bypass: checked on EVERYTHING, before anything is stripped --------------------
# The pre-commit gates (secret scan + review receipt) are gates, not suggestions:
# without this the loop can route around them the moment a finding is inconvenient.
# See docs/security-scanning.md and docs/codex-review-setup.md.
has_full '--no-v(e(r(i(fy?)?)?)?)?'"$END" && block "bypassing git hooks (--no-verify) — the pre-commit secret scan and review receipt are not optional"
has_full 'review_assert_pass'             && block "REVIEW_ASSERT_PASS is the HUMAN escape hatch for the review receipt — run scripts/codex-review.sh instead"
has_full 'review-pass'                    && block "the review receipt is written only by scripts/codex-review.sh"
has_full 'git_config_|git_index_file|claudecode=|harness_edit=|hook_node=' && block "overriding git/harness environment (GIT_CONFIG_*, GIT_INDEX_FILE, CLAUDECODE, HARNESS_EDIT, HOOK_NODE)"
if has_full 'core\.hookspath'; then
  [[ "$full" =~ ^\ *git\ config\ (--get\ )?core\.hookspath\ *$ ]] || block "changing/overriding core.hooksPath would disable the pre-commit gates"
fi
if ! harness_edit_allowed; then
  has_full '\.(claude|codex)[/\\]+(hooks|settings)|\.githooks' && \
    block "command touches the harness (.claude/hooks, .claude/settings*, .codex/hooks*, .githooks) — read-only to the agent; use the Read tool to view (human: HARNESS_EDIT=1)"
  has_full '(sed +-[a-z]*i|perl +-[a-z]*i|tee|mv|cp|rm|truncate|chmod|patch|git +(checkout|restore|rm|mv|apply|stash))[^;&|]*scripts[/\\]+(codex-review|security-scan|smoke-perms|personal-paths)|>+ *[\\"'"'"']*(\./)?scripts[/\\]+(codex-review|security-scan|smoke-perms|personal-paths)' && \
    block "modifying a gate script (codex-review / security-scan / smoke-perms / personal-paths) — read-only to the agent (human: HARNESS_EDIT=1)"
fi

has 'git commit( [^;&|]*)? -[a-z]*n[a-z]*'"$END" && block "bypassing git hooks (git commit -n) — the pre-commit secret scan and review receipt are not optional"

# --- Destructive filesystem / VCS ---
case "$norm" in
  *"rm -rf /"*|*"rm -rf ~"*|*"rm -rf .git"*|*"rm -rf .claude"*|*"rm -fr /"*) \
    block "destructive rm of root/home/.git/.claude" ;;
  *" rm -rf *"*|*"rm -rf *"*) block "rm -rf with wildcard — too broad for an unattended loop" ;;
  *"git push --force"*|*"git push -f"*|*"--force-with-lease"*) block "force-push (history rewrite)" ;;
  *"git reset --hard origin"*|*"git reset --hard head~"*) block "hard reset to remote/ancestor — destroys local work" ;;
  *"git clean -fdx"*|*"git clean -xfd"*) block "git clean -fdx wipes untracked + ignored files" ;;
  *"git branch -d main"*|*"git branch -d master"*|*"git checkout --orphan"*) block "deleting/orphaning the main branch" ;;
esac
# Plain `git push` depends on how the project is hosted. The default is local-only: no remote,
# so every push is blocked. /init-project with GIT_HOST=github writes the one word `github` to
# the file push-policy next to this hook, and then a plain push is allowed (force-push, mirror
# and remote deletion stay blocked in both modes). The file sits in the hooks directory, so the
# agent cannot edit it. The environment can only make this STRICTER: HOOK_PUSH_POLICY=local
# forces the local-only rule, which is how the smoke suite runs its push cases in both modes.
push_policy="local"
if [ -f "$HOOK_DIR/push-policy" ]; then IFS= read -r push_policy < "$HOOK_DIR/push-policy" || true; fi
push_policy="${push_policy%$'\r'}"
[ "${HOOK_PUSH_POLICY:-}" = "local" ] && push_policy="local"
if [ "$push_policy" != "github" ]; then
  case "$norm" in
    *"git push"*) block "git push — this project is local-only (no remote). Commit locally instead." ;;
  esac
fi
# Same intent, spelled differently (split flags, any flag order, any argument position).
has 'rm( +-[a-z-]+)*( +[^ ;&|]+)* +[\\"'"'"']*(\./)?\.(git|claude|codex|githooks)([/ ;&|\\"'"'"']|$)' && block "rm of .git / .claude / .codex / .githooks"
has 'rm( +-[a-z-]+)* +(-[a-z]*r[a-z]*|--recursive)( +-[a-z-]+)* +[\\"'"'"']*(/|~|\$home|\$\{home\}|\.\.([/ \\"'"'"']|$)|\*)' && block "recursive rm of root/home/parent/wildcard"
has 'git push( [^;&|]*)? (--force|-f|--mirror|--delete)'"$END" && block "force-push / remote deletion (history rewrite)"
has 'git remote +(add|set-url|rename)'  && block "changing git remotes — hosting is decided at /init-project, not mid-run"
has 'git reset( [^;&|]*)? --hard'       && block "git reset --hard destroys local work — a human runs this, not the loop (use git revert)"
has 'git +(rebase|filter-branch|filter-repo)'"$END" && block "history rewrite (rebase / filter-branch) — a human runs this, not the loop"
has 'git clean( [^;&|]*)? -[a-z]*x'     && block "git clean -x wipes untracked + ignored files"

# --- Remote code execution / exfiltration ---
# A fetcher piped into anything that runs its stdin reaches here as the line 'curl x | sh',
# whatever the two names were (payload.mjs).
case "$norm" in
  *"curl "*"| sh"*|*"curl "*"| bash"*|*"wget "*"| sh"*|*"wget "*"| bash"*|*"iwr "*"| iex"*) \
    block "pipe-to-shell remote code execution" ;;
esac
has '(curl|wget) [^;&]*\| *(sudo +)?(ba|z|da)?sh'"$END"            && block "pipe-to-shell remote code execution"
has '(ba|z|da)?sh +(-c +)?[\\"'"'"']*[<$]\( *(curl|wget) '         && block "shell-substitution remote code execution"
has '(iwr|irm|invoke-webrequest|invoke-restmethod) [^;&]*\| *(iex|invoke-expression)' && block "pipe-to-shell remote code execution"
has "$CP"'sudo '                                                    && block "sudo / privilege escalation"

# --- Network writes (D-004: no network writes) ---
# An option's value may be attached to it (curl -dhello, -XPOST, gh api -XDELETE, -ftitle=x), so
# these rules look at how an option word STARTS, not at what follows it.
has_flat 'curl(\.exe)?( [^;&|]*)? (-[a-zA-Z]*[dFT]|--data|--form|--upload-file|--json)' && block "curl upload/POST (network write)"
has_flat 'curl(\.exe)?( [^;&|]*)? (-X *|--request[ =])[\\"'"'"']*(POST|PUT|PATCH|DELETE)'                             && block "curl with a writing HTTP method (network write)"
# The long forms do not depend on case, so they are also checked on the normalised lines, where
# the command name has lost its path, its quotes and a .exe suffix.
has 'curl( [^;&|]*)? --(data|form|upload-file|json)'                                                       && block "curl upload/POST (network write)"
has 'wget [^;&|]*--(post-data|post-file|method|body-data|body-file)'                                      && block "wget POST (network write)"
has '(iwr|irm|invoke-webrequest|invoke-restmethod) [^;&|]*-(method +(post|put|patch|delete)|body|infile)' && block "PowerShell web request with a body/writing method (network write)"
has "$CP"'(scp|sftp|ftp|nc|ncat|netcat|telnet) '                                                          && block "raw network transfer tool (scp/sftp/ftp/nc)"
has '((npm|pnpm|yarn) +publish|nuget +push|docker +push|twine +upload)'"$END"                             && block "publishing to a package/container registry (network write)"

# --- GitHub CLI: read-only (D-014 routes GitHub READS through gh; writes are `git push`) ---
GH="$CP"'gh +'
if has "$GH"; then
  has 'gh +api( [^;&|]*)? (-[a-z]*[xf]|--method|--field|--raw-field|--input)' && \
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
