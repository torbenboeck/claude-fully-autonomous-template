<#
.SYNOPSIS
    GitHub setup (opt-in). Creates the repo and pushes the first commit using the
    gh CLI's existing auth. No PAT, no MCP server.

.DESCRIPTION
    1. Preflight: gh CLI present + authenticated.
    2. Preflight: current folder is a git repo with at least one commit.
    3. `gh repo create` with --source=. and --remote=origin.
    4. `git push -u origin main`.

    Read access to issues/PRs/repo metadata is provided by the `gh` CLI itself
    (`gh issue list`, `gh pr view`, `gh api`), which runs under your own auth and is
    subject to the same PreToolUse hooks as every other Bash call. The template
    deliberately ships no MCP server: a local (stdio) MCP server runs as a subprocess
    of the agent with your privileges and none of the harness mitigations apply to it.
    See ADR-003 in docs/architecture/decision-log.md.

.PARAMETER ProjectName
    Repo name (kebab-case).

.PARAMETER Visibility
    'private' (default) or 'public'.

.PARAMETER Org
    GitHub org or user. Defaults to the authenticated gh user.

.EXAMPLE
    .\scripts\setup-github.ps1 -ProjectName my-app
    .\scripts\setup-github.ps1 -ProjectName my-app -Visibility public -Org myorg
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$ProjectName,

    [ValidateSet('private', 'public')]
    [string]$Visibility = 'private',

    [string]$Org = ''
)

$ErrorActionPreference = 'Stop'

Write-Host ""
Write-Host "=== claude-fully-autonomous-template -- GitHub setup ===" -ForegroundColor Cyan
Write-Host ""
Write-Host "Project:        $ProjectName"
Write-Host "Visibility:     $Visibility"
Write-Host ""

# ---------------------------------------------------------------- Preflight

$gh = Get-Command gh -ErrorAction SilentlyContinue
if (-not $gh) {
    Write-Host "FAIL: 'gh' CLI not found on PATH. Install from https://cli.github.com/ and re-run." -ForegroundColor Red
    exit 1
}

gh auth status 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Host "FAIL: 'gh' is not authenticated. Run 'gh auth login' first, then re-run this script." -ForegroundColor Red
    exit 1
}

git rev-parse --git-dir 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Host "FAIL: Current folder is not a git repository. Run /init-project first (it does git init for you)." -ForegroundColor Red
    exit 1
}

$hasCommit = git rev-parse HEAD 2>$null
if ($LASTEXITCODE -ne 0) {
    Write-Host "FAIL: No commits yet. The /init-project flow commits before invoking this script." -ForegroundColor Red
    exit 1
}

$repoTarget = if ($Org) { "$Org/$ProjectName" } else { $ProjectName }

# ---------------------------------------------------------------- Create + push

Write-Host "Creating repo + pushing (uses gh's existing auth)" -ForegroundColor Yellow
Write-Host ""

$visFlag = if ($Visibility -eq 'public') { '--public' } else { '--private' }

$ghCreateOutput = gh repo create $repoTarget $visFlag --source=. --remote=origin --description="(set in README)" 2>&1
if ($LASTEXITCODE -ne 0) {
    if ($ghCreateOutput -match 'already exists') {
        Write-Host "WARN: Repo already exists on GitHub. Skipping creation, ensuring remote is set." -ForegroundColor Yellow
        $existingRemote = git remote get-url origin 2>$null
        if (-not $existingRemote) {
            $remoteUrl = "https://github.com/$repoTarget.git"
            git remote add origin $remoteUrl
            Write-Host "  Added remote: $remoteUrl" -ForegroundColor Green
        }
    } else {
        Write-Host "FAIL: gh repo create failed:" -ForegroundColor Red
        Write-Host $ghCreateOutput
        exit 1
    }
} else {
    Write-Host "OK: Repo created -- https://github.com/$repoTarget" -ForegroundColor Green
}

Write-Host ""
Write-Host "Pushing main branch..."
git push -u origin main 2>&1 | Write-Host
if ($LASTEXITCODE -ne 0) {
    Write-Host "FAIL: Push failed. Resolve manually then re-run 'git push -u origin main'." -ForegroundColor Red
    Write-Host "      Re-running this script is safe -- repo creation is a no-op when it already exists." -ForegroundColor Yellow
    exit 1
}

# ---------------------------------------------------------------- Done

Write-Host ""
Write-Host "=== Done ===" -ForegroundColor Green
Write-Host ""
Write-Host "Repo: https://github.com/$repoTarget"
Write-Host ""
Write-Host "The agent reads GitHub through the gh CLI under your own auth"
Write-Host "(e.g. 'gh issue list', 'gh pr view', 'gh api'). No PAT and no MCP server"
Write-Host "are involved -- see ADR-003 in docs/architecture/decision-log.md."
Write-Host ""
