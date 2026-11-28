<#
.SYNOPSIS
    Ralph loop driver -- Windows PowerShell.

.DESCRIPTION
    Runs claude in headless mode (-p), one fresh context per iteration.
    State lives in tasks.md + verification.md -- not in Claude's context.
    Done signal: last non-empty line of verification.md is exactly "DONE".

    Parity with scripts/ralph.sh: env vars MAX_ITERATIONS, LOOP_PROMPT,
    MAX_CONSEC_FAILS and RALPH_SKIP_SMOKE are honoured when the matching
    parameter is not passed explicitly, so wrappers can drive either script.

    Also as in ralph.sh: RALPH_CLAUDE_FLAGS (default '--strict-mcp-config', so MCP
    servers from your Claude profile do not load in an unattended run -- D-014) and
    SECURITY_SCAN_STRICT (defaults to 1 here; the loop refuses to start without a
    secret scanner unless you set it to 0 -- D-015).

.PARAMETER MaxIterations
    Maximum loop iterations before giving up. Default: $env:MAX_ITERATIONS or 60.

.PARAMETER LoopPrompt
    Override the default Ralph prompt. Default: $env:LOOP_PROMPT or the built-in prompt.

.PARAMETER MaxConsecFails
    Abort after this many consecutive claude failures. Default: $env:MAX_CONSEC_FAILS or 5.

.PARAMETER Model
    Model for the worker. Default: $env:RALPH_MODEL or 'sonnet'.
    The worker's job is mechanical -- take the next task, implement it, run the suite,
    react to review findings -- and the review gate catches mistakes, so it does not need
    the most expensive model; 60 iterations on one is the classic way to burn a budget.
    Hard judgement belongs to the supervisor (SUPERVISOR_MODEL in run-supervised.sh).

.PARAMETER SkipSmoke
    Skip the pre-run hook smoke test (also via RALPH_SKIP_SMOKE=1), e.g. when a
    wrapper already ran it.

.EXAMPLE
    pwsh scripts/ralph.ps1
    pwsh scripts/ralph.ps1 -MaxIterations 30
    pwsh scripts/ralph.ps1 -Model opus
#>

[CmdletBinding()]
param(
    [int]$MaxIterations = -1,
    [string]$LoopPrompt = '',
    [int]$MaxConsecFails = -1,
    [string]$Model = '',
    [switch]$SkipSmoke
)


# Claude profile: the default one (~/.claude). Set $env:CLAUDE_CONFIG_DIR yourself before
# calling this script if the loop should run under a different profile.
$ErrorActionPreference = 'Stop'

$projectDir = Split-Path -Parent $PSScriptRoot
Set-Location $projectDir

# The harness is read-only to the agent unless a human sets HARNESS_EDIT=1 for a maintenance
# session. A loop started with it would hand that override to every worker, so refuse here,
# before anything else and whether or not the smoke test runs.
if ($env:HARNESS_EDIT -eq '1') {
    Write-Host "ERROR: HARNESS_EDIT=1 is set. That is the maintenance override that lets the agent edit hooks, settings and gate scripts; an unattended run must not inherit it. Remove it (Remove-Item Env:HARNESS_EDIT) and start again." -ForegroundColor Red
    exit 1
}

# Parameter > environment > default (parity with ralph.sh).
if ($MaxIterations -lt 0)  { $MaxIterations  = if ($env:MAX_ITERATIONS)    { [int]$env:MAX_ITERATIONS }    else { 60 } }
if ($MaxConsecFails -lt 0) { $MaxConsecFails = if ($env:MAX_CONSEC_FAILS)  { [int]$env:MAX_CONSEC_FAILS }  else { 5 } }
if ([string]::IsNullOrWhiteSpace($LoopPrompt) -and $env:LOOP_PROMPT) { $LoopPrompt = $env:LOOP_PROMPT }
if ([string]::IsNullOrWhiteSpace($Model)) { $Model = if ($env:RALPH_MODEL) { $env:RALPH_MODEL } else { 'sonnet' } }
# An explicitly empty RALPH_CLAUDE_FLAGS means "no extra flags"; unset means the default.
$claudeFlags = if ($null -eq $env:RALPH_CLAUDE_FLAGS) { '--strict-mcp-config' } else { $env:RALPH_CLAUDE_FLAGS }
$claudeFlagList = @($claudeFlags -split '\s+' | Where-Object { $_ })
if (-not $env:SECURITY_SCAN_STRICT) { $env:SECURITY_SCAN_STRICT = '1' }

if (-not (Test-Path 'verification.md')) {
    Write-Host "verification.md not found. Create them from the source template repo's templates/ first (see README)." -ForegroundColor Red
    exit 1
}

if (-not (Test-Path 'tasks.md')) {
    Write-Host "tasks.md not found. Create them from the source template repo's templates/ first (see README)." -ForegroundColor Red
    exit 1
}

if (-not (Get-Command claude -ErrorAction SilentlyContinue)) {
    Write-Host "ERROR: 'claude' CLI not on PATH." -ForegroundColor Red
    exit 1
}

# A reviewer must exist. Without one, scripts/codex-review.sh returns FAIL on every task
# and the loop can never commit -- it just burns iterations. Fail here instead, loudly.
# REVIEW_FALLBACK_CMD defaults to 'claude -p' inside codex-review.sh; an explicitly empty
# value means the user disabled the fallback on purpose.
$fallbackCmd = if ($null -eq $env:REVIEW_FALLBACK_CMD) { 'claude -p' } else { $env:REVIEW_FALLBACK_CMD }
if ([string]::IsNullOrWhiteSpace($env:CODEX_REVIEW_CMD) -and [string]::IsNullOrWhiteSpace($fallbackCmd)) {
    Write-Host "ERROR: no reviewer configured. Set `$env:CODEX_REVIEW_CMD (see docs/codex-review-setup.md)" -ForegroundColor Red
    Write-Host "       or leave `$env:REVIEW_FALLBACK_CMD at its default. The gate is never skipped."
    exit 1
}

# Safety gate: prove the fail-closed hooks are live AND wired before running unattended.
# (--dangerously-skip-permissions bypasses settings.json rules; only PreToolUse hooks fire.)
$skipSmokeEnv = ($env:RALPH_SKIP_SMOKE -eq '1')
if (-not $SkipSmoke -and -not $skipSmokeEnv -and (Test-Path 'scripts/smoke-perms.ps1')) {
    & pwsh -NoProfile -File 'scripts/smoke-perms.ps1'
    if ($LASTEXITCODE -ne 0) {
        Write-Host "ERROR: smoke-perms failed -- hooks are not wired. Do NOT run Ralph until fixed." -ForegroundColor Red
        exit 1
    }
}

# Strict scanning with no scanner would block every commit and burn the whole run.
if ($env:SECURITY_SCAN_STRICT -eq '1') {
    & bash scripts/security-scan.sh --check | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "ERROR: SECURITY_SCAN_STRICT=1 but no secret scanner is available." -ForegroundColor Red
        Write-Host "       Set `$env:SECRET_SCAN_CMD or start Docker (see docs/security-scanning.md),"
        Write-Host "       or run with `$env:SECURITY_SCAN_STRICT='0' to knowingly commit UNSCANNED."
        exit 1
    }
}

if ([string]::IsNullOrWhiteSpace($LoopPrompt)) {
    $LoopPrompt = 'Read CLAUDE.md for project context (and spec/ if present — the spec is normative). Read tasks.md and pick the first unchecked task. Complete it fully, honoring the non-negotiable invariants in CLAUDE.md. Self-verify GREEN (tests + typecheck/lint/build as the project defines them) — never proceed red. Before any commit, run the adversarial review (bash scripts/codex-review.sh) and require VERDICT: PASS. If the spec is silent or blocked, follow the Clarification & escalation policy in CLAUDE.md: prefer a logged provisional decision in docs/decisions.md; escalate via docs/escalations.md only for genuine product/values calls that are costly to reverse. Update tasks.md: apply the idempotency rule before marking done (search both ## Tasks and ## Done for the T-ID; if duplicate, dedupe instead of re-moving), then move the completed `- [x]` line to ## Done. If all tasks are done and the last non-empty line of verification.md is DONE, stop. State lives in files; do not rely on memory from previous turns.'
}

$consecFails = 0

$reviewGate = if ($env:CODEX_REVIEW_CMD) { $env:CODEX_REVIEW_CMD } else { '<unset>' }
Write-Host "=== Ralph loop starting ===" -ForegroundColor Cyan
Write-Host "Project:        $(Split-Path -Leaf $projectDir)"
Write-Host "Max iterations: $MaxIterations   (abort after $MaxConsecFails consecutive errors)"
Write-Host "Model:          $Model   (override with -Model or `$env:RALPH_MODEL)"
Write-Host "Review gate:    $reviewGate   fallback: $fallbackCmd"
Write-Host "Security scan:  strict=$($env:SECURITY_SCAN_STRICT)   (0 = a missing scanner only warns)"
Write-Host "Claude flags:   --dangerously-skip-permissions $claudeFlags"
$profileShown = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { 'default (~/.claude)' }
Write-Host "Claude profile: $profileShown"
Write-Host ""

for ($i = 1; $i -le $MaxIterations; $i++) {
    Write-Host "=== Iteration $i / $MaxIterations ===" -ForegroundColor Cyan

    # Open escalation = real human gate (parity with ralph.sh).
    if (Test-Path 'docs/escalations.md') {
        $esc = Get-Content -Raw 'docs/escalations.md' -ErrorAction SilentlyContinue
        if ($esc -match '(?m)^## ') {
            Write-Host "HALT: open escalation in docs/escalations.md -- a task needs your decision." -ForegroundColor Red
            Write-Host "      Resolve it, remove the '## ...' entry (or delete the file), then re-run."
            exit 2
        }
    }

    # DONE signal must be the last non-empty line -- stale or mid-file DONE doesn't count
    $lines = @(Get-Content 'verification.md' -ErrorAction SilentlyContinue)
    $lastNonEmpty = ($lines | Where-Object { $_.Trim() -ne '' } | Select-Object -Last 1)
    if ($lastNonEmpty -eq 'DONE') {
        Write-Host "verification.md ends with DONE. Exiting." -ForegroundColor Green
        exit 0
    }

    # Empty queue + no DONE = only human-gated work (manual verification rows) remains (parity with ralph.sh).
    if (-not (Select-String -Path 'tasks.md' -Pattern '^- \[ \]' -Quiet)) {
        Write-Host "Queue empty (no unchecked tasks) and verification.md does not end with DONE." -ForegroundColor Yellow
        Write-Host "Human gates remain: sign off the manual rows in verification.md (or add new tasks), then re-run."
        exit 3
    }

    & claude --dangerously-skip-permissions @claudeFlagList --model $Model -p $LoopPrompt
    if ($LASTEXITCODE -ne 0) {
        $consecFails++
        Write-Host "WARN: claude exited with code $LASTEXITCODE on iteration $i (consecutive failures: $consecFails/$MaxConsecFails)" -ForegroundColor Yellow
        if ($consecFails -ge $MaxConsecFails) {
            Write-Host "ERROR: $MaxConsecFails consecutive failures -- aborting; state is preserved in files + git. Run claude --debug to diagnose, then re-run." -ForegroundColor Red
            exit 1
        }
        Write-Host "Retrying after a short backoff..."
        Start-Sleep -Seconds 5
    } else {
        $consecFails = 0
    }

    Write-Host "--- Iteration $i complete ---"
    Start-Sleep -Seconds 2
}

Write-Host "Reached max iterations ($MaxIterations) without DONE signal in verification.md." -ForegroundColor Red
exit 1
