#!/usr/bin/env bash
# security-scan.sh — secret / SAST / SCA gate for the autonomous loop.
#
# WHY THIS EXISTS: the "never commit red" gate covers tests + typecheck + lint/build +
# an adversarial review. None of those look for a hardcoded credential or a known-vulnerable
# dependency, and pre_tool_write.sh only blocks writes to secret *paths* (.env, *.pem) —
# a key pasted into src/Foo.cs sails straight through. In an unattended loop nobody is
# reading the diff, so the scanner is the only thing standing between "the agent wrote a
# token into a source file" and "the token is in git history forever".
#
# Backend-agnostic, exactly like codex-review.sh: you supply the command, the script
# enforces the contract. Nothing here hard-depends on Docker.
#
# Usage:
#   bash scripts/security-scan.sh              # all three
#   bash scripts/security-scan.sh --secrets    # fast; what the pre-commit hook runs
#   bash scripts/security-scan.sh --code       # SAST only
#   bash scripts/security-scan.sh --deps       # SCA only
#   bash scripts/security-scan.sh --deps --code   # flags combine
#   bash scripts/security-scan.sh --check      # is a secret scanner available? (no scan)
#   bash scripts/security-scan.sh --install-hook
#
# Configure (see docs/security-scanning.md):
#   SECRET_SCAN_CMD / SAST_CMD / SCA_CMD   — override the Docker defaults below
#   SECURITY_SCAN_STRICT=1                 — a MISSING scanner is a failure, not a skip
#
# Output: a deterministic final line — "SCAN: PASS" | "SCAN: FAIL" | "SCAN: SKIPPED".
# Exit:   0 = every requested scan ran and passed
#         1 = findings
#         2 = strict mode and a requested scanner was unavailable
#         3 = SKIPPED: a requested scanner was unavailable (non-strict). Deliberately NOT 0:
#             "did not run" must never read as "passed" to a caller that only checks the
#             exit code (/verify marks it ⏸, pre-commit warns and continues).

set -uo pipefail
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

STRICT="${SECURITY_SCAN_STRICT:-0}"

# Docker bind-mounts need a HOST path. Under Git Bash/MSYS the shell rewrites both the
# path and the in-container '/src' argument, so ask git for the Windows form and disable
# the rewrite. Without this the Docker defaults silently scan the wrong directory.
host_pwd="$PWD"
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*)
    host_pwd="$(pwd -W 2>/dev/null || pwd)"
    export MSYS_NO_PATHCONV=1
    ;;
esac

docker_ready() { command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; }

# Defaults are used ONLY when the matching env var is unset AND Docker is running.
# Note the exit-code flags: semgrep and trivy both exit 0 on findings by default, which
# would make this gate a no-op that reports success.
default_cmd() {
  case "$1" in
    secrets) printf 'docker run --rm -v "%s:/src" ghcr.io/betterleaks/betterleaks:latest dir /src -v' "$host_pwd" ;;
    code)    printf 'docker run --rm -v "%s:/src" semgrep/semgrep semgrep scan --config=auto --error --quiet /src' "$host_pwd" ;;
    deps)    printf 'docker run --rm -v "%s:/src" aquasec/trivy fs --severity HIGH,CRITICAL --exit-code 1 --quiet /src' "$host_pwd" ;;
  esac
}

failed=0
skipped=0
ran=0

run_scan() { # $1 = key (secrets|code|deps), $2 = label, $3 = env var name
  local key="$1" label="$2" var="$3" cmd
  cmd="$(eval "printf '%s' \"\${$var:-}\"")"

  if [ -z "$cmd" ]; then
    if docker_ready; then
      cmd="$(default_cmd "$key")"
    else
      echo "SKIP  $label — \$$var unset and Docker is not running."
      echo "      Set \$$var, or start Docker Desktop. See docs/security-scanning.md."
      skipped=$((skipped+1))
      return 0
    fi
  fi

  echo "RUN   $label"
  echo "      $cmd"
  if eval "$cmd"; then
    echo "PASS  $label"
  else
    echo "FAIL  $label — findings above are blocking. Fix them; never waive a secret finding."
    failed=$((failed+1))
  fi
  ran=$((ran+1))
}

install_hook() {
  # .git/hooks is not version-controlled, so the hook would not travel with the template.
  # core.hooksPath points git at the committed .githooks/ directory instead.
  git config core.hooksPath .githooks || { echo "ERROR: not a git repo?" 1>&2; exit 2; }
  chmod +x .githooks/pre-commit 2>/dev/null || true
  echo "OK: core.hooksPath = .githooks — the secret scan + review receipt now gate every commit."
  echo "    Verify with: git config core.hooksPath"
  exit 0
}

scanner_available() { # $1 = env var name
  [ -n "$(eval "printf '%s' \"\${$1:-}\"")" ] || docker_ready
}

[ "$#" -gt 0 ] || set -- --all
for arg in "$@"; do
  case "$arg" in
    --install-hook|--check|--secrets|--code|--deps|--all) ;;
    *) echo "Unknown mode '$arg'. Use --secrets | --code | --deps | --all | --check | --install-hook" 1>&2; exit 2 ;;
  esac
done
for arg in "$@"; do
  case "$arg" in
    --install-hook) install_hook ;;
    --check)
      # Preflight for the loop drivers: the commit path needs the SECRET scanner.
      if scanner_available SECRET_SCAN_CMD; then echo "CHECK: secret scanner available"; exit 0; fi
      echo "CHECK: no secret scanner (\$SECRET_SCAN_CMD unset and Docker is not running)"; exit 3 ;;
    --secrets) run_scan secrets "secret scan" SECRET_SCAN_CMD ;;
    --code)    run_scan code    "SAST (own code)" SAST_CMD ;;
    --deps)    run_scan deps    "SCA (dependencies)" SCA_CMD ;;
    --all)
      run_scan secrets "secret scan"       SECRET_SCAN_CMD
      run_scan code    "SAST (own code)"   SAST_CMD
      run_scan deps    "SCA (dependencies)" SCA_CMD
      ;;
  esac
done

echo ""
if [ "$failed" -gt 0 ]; then
  echo "SCAN: FAIL"
  exit 1
fi
if [ "$skipped" -gt 0 ]; then
  if [ "$STRICT" = "1" ]; then
    echo "SCAN: FAIL  (SECURITY_SCAN_STRICT=1 and $skipped scanner(s) unavailable)"
    exit 2
  fi
  echo "SCAN: SKIPPED  ($skipped scanner(s) unavailable, $ran ran clean — this is NOT a pass)"
  exit 3
fi
echo "SCAN: PASS"
exit 0
