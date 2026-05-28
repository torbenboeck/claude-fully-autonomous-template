<#
.SYNOPSIS
    Clone the template into a new project folder (without .git history).

.DESCRIPTION
    Copies the template's working tree into -Target, omitting .git/. The new folder is a clean
    starting point -- you'll run /init-project in Claude Code, then setup-github.ps1 if needed.

.PARAMETER Target
    Full destination folder path. Must not already exist as a non-empty directory (refuses to overwrite).

.PARAMETER Name
    Project name (kebab-case). Optional -- defaults to the leaf name of -Target. Used only to
    record the requested name in .claude/state/template-source.json so /init-project can suggest it.

.EXAMPLE
    .\scripts\new-from-template.ps1 -Target D:\dev\my-new-project
    .\scripts\new-from-template.ps1 -Target D:\dev\my-new-project -Name my-new-project
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$Target,

    [string]$Name = ''
)

$ErrorActionPreference = 'Stop'

$templateRoot = Split-Path -Parent $PSScriptRoot

if ([string]::IsNullOrWhiteSpace($Name)) {
    $Name = Split-Path -Leaf $Target
}

if (Test-Path $Target) {
    $existing = Get-ChildItem -Path $Target -Force -ErrorAction SilentlyContinue
    if ($existing) {
        Write-Host "FAIL: $Target already exists and is not empty. Refusing to overwrite." -ForegroundColor Red
        exit 1
    }
}

Write-Host "=== Copying template ===" -ForegroundColor Cyan
Write-Host "From: $templateRoot"
Write-Host "To:   $Target"
Write-Host "Name: $Name"
Write-Host ""

New-Item -ItemType Directory -Force -Path $Target | Out-Null

# robocopy /E copies subdirs including empty; /XD .git excludes git history.
# Exit codes 0-7 are success; 8+ are real failures.
robocopy $templateRoot $Target /E /XD .git /NFL /NDL /NJH /NJS | Out-Null
if ($LASTEXITCODE -gt 7) {
    Write-Host "FAIL: robocopy failed with code $LASTEXITCODE" -ForegroundColor Red
    exit 1
}
$LASTEXITCODE = 0  # normalize so callers don't see robocopy's nonzero-success code

# Remember template source commit (if the template itself is a git repo)
$templateCommit = git -C $templateRoot rev-parse HEAD 2>$null
if ($LASTEXITCODE -eq 0) {
    $stateDir = Join-Path $Target '.claude\state'
    New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
    @{
        templateRoot   = $templateRoot
        templateCommit = $templateCommit
        clonedAt       = (Get-Date -Format 'yyyy-MM-dd')
        nameRequested  = $Name
    } | ConvertTo-Json | Set-Content -Path (Join-Path $stateDir 'template-source.json')
    Write-Host "OK: Recorded template source commit: $templateCommit" -ForegroundColor Green
} else {
    Write-Host "Note: Template is not in a git repo -- skipping template-source.json (TEMPLATE_GIT_HASH will be 'unknown')." -ForegroundColor DarkGray
}

# Remove this script from the new project -- it's the template's own scaffolding,
# not something the rendered project needs. The renderer also removes it as
# defense-in-depth, but doing it here keeps the new folder clean immediately.
Remove-Item -Path (Join-Path $Target 'scripts\new-from-template.ps1') -ErrorAction SilentlyContinue

Write-Host ""
Write-Host "=== Done ===" -ForegroundColor Green
Write-Host ""
Write-Host "Next steps:"
Write-Host "  cd $Target"
Write-Host "  claude"
Write-Host "  /init-project"
Write-Host ""
