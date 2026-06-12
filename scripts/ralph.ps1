<#
.SYNOPSIS
    Ralph loop driver -- Windows PowerShell.

.DESCRIPTION
    Runs claude in headless mode (-p), one fresh context per iteration.
    State lives in tasks.md + verification.md -- not in Claude's context.
    Done signal: last non-empty line of verification.md is exactly "DONE".

.PARAMETER MaxIterations
    Maximum loop iterations before giving up. Default 60.

.PARAMETER LoopPrompt
    Override the default Ralph prompt.

.EXAMPLE
    pwsh scripts/ralph.ps1
    pwsh scripts/ralph.ps1 -MaxIterations 30
#>

[CmdletBinding()]
param(
    [int]$MaxIterations = 60,
    [string]$LoopPrompt = ''
)

$ErrorActionPreference = 'Stop'

$projectDir = Split-Path -Parent $PSScriptRoot
Set-Location $projectDir

if (-not (Test-Path 'verification.md')) {
    Write-Host "verification.md not found. Create them from the source template repo's templates/ first (see README)." -ForegroundColor Red
    exit 1
}

if (-not (Test-Path 'tasks.md')) {
    Write-Host "tasks.md not found. Create them from the source template repo's templates/ first (see README)." -ForegroundColor Red
    exit 1
}

if ([string]::IsNullOrWhiteSpace($LoopPrompt)) {
    $LoopPrompt = 'Read CLAUDE.md for project context. Read tasks.md and pick the first unchecked task. Complete it fully. Update tasks.md: apply the idempotency rule before marking done (search both ## Tasks and ## Done for the T-ID; if duplicate, dedupe instead of re-moving), then move the completed `- [x]` line to ## Done. If all tasks are done and the last non-empty line of verification.md is DONE, stop. State lives in files; do not rely on memory from previous turns.'
}

$consecFails = 0
$maxConsecFails = 5

Write-Host "=== Ralph loop starting ===" -ForegroundColor Cyan
Write-Host "Project:        $(Split-Path -Leaf $projectDir)"
Write-Host "Max iterations: $MaxIterations"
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

    & claude --dangerously-skip-permissions -p $LoopPrompt
    if ($LASTEXITCODE -ne 0) {
        $consecFails++
        Write-Host "WARN: claude exited with code $LASTEXITCODE on iteration $i (consecutive failures: $consecFails/$maxConsecFails)" -ForegroundColor Yellow
        if ($consecFails -ge $maxConsecFails) {
            Write-Host "ERROR: $maxConsecFails consecutive failures -- aborting; state is preserved in files + git. Run claude --debug to diagnose, then re-run." -ForegroundColor Red
            exit 1
        }
        Start-Sleep -Seconds 5
    } else {
        $consecFails = 0
    }

    Write-Host "--- Iteration $i complete ---"
    Start-Sleep -Seconds 2
}

Write-Host "Reached max iterations ($MaxIterations) without DONE signal in verification.md." -ForegroundColor Red
exit 1
