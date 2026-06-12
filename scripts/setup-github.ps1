<#
.SYNOPSIS
    Two-phase GitHub setup. Phase A creates+pushes the repo via gh's existing auth.
    Phase B walks the user through creating a read-only fine-grained PAT (scoped to
    the now-existing repo) that the GitHub MCP server uses.

.DESCRIPTION
    Phase A -- repo creation + push (uses gh CLI's existing auth, NOT the PAT):
      1. Preflight: gh CLI present + authenticated.
      2. Preflight: current folder is a git repo with at least one commit.
      3. `gh repo create` with --source=. and --remote=origin.
      4. `git push -u origin main`.

    Phase B -- fine-grained PAT for GitHub MCP (skip with -SkipPat):
      5. Open the fine-grained PAT page, scoped to the repo created in phase A.
      6. Capture the PAT via SecureString.
      7. Persist in $env:<PROJECT_UPPER>_GITHUB_PAT (User scope, permanent).

    The PAT is ONLY for the GitHub MCP server's read-only API calls. It is NOT used
    for `gh repo create` or `git push` -- those use gh's existing auth.

.PARAMETER ProjectName
    Repo name (kebab-case). Derives PAT env-var name (<PROJECT_UPPER>_GITHUB_PAT).

.PARAMETER Visibility
    'private' (default) or 'public'.

.PARAMETER Org
    GitHub org or user. Defaults to the authenticated gh user.

.PARAMETER SkipPat
    Skip the PAT step. Use when you've already set the env var, or you don't want MCP.

.EXAMPLE
    .\scripts\setup-github.ps1 -ProjectName my-app
    .\scripts\setup-github.ps1 -ProjectName my-app -Visibility public -Org myorg
    .\scripts\setup-github.ps1 -ProjectName my-app -SkipPat
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$ProjectName,

    [ValidateSet('private', 'public')]
    [string]$Visibility = 'private',

    [string]$Org = '',

    [switch]$SkipPat
)

$ErrorActionPreference = 'Stop'

$projectUpper = ($ProjectName -replace '-', '_').ToUpperInvariant()
$envVarName   = "${projectUpper}_GITHUB_PAT"

Write-Host ""
Write-Host "=== claude-fully-autonomous-template -- GitHub setup ===" -ForegroundColor Cyan
Write-Host ""
Write-Host "Project:        $ProjectName"
Write-Host "Visibility:     $Visibility"
Write-Host "PAT env var:    `$env:$envVarName  (set in Phase B unless -SkipPat)"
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

# ---------------------------------------------------------------- Phase A

Write-Host "PHASE A -- Create GitHub repo + push (uses gh's auth, NOT a PAT)" -ForegroundColor Yellow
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
    Write-Host "      Re-running this script is safe -- Phase A is a no-op when the repo already exists." -ForegroundColor Yellow
    exit 1
}

Write-Host ""
Write-Host "OK: Phase A complete -- repo created and pushed via gh's auth." -ForegroundColor Green
Write-Host ""

if ($SkipPat) {
    Write-Host "=== Done (PAT step skipped) ===" -ForegroundColor Green
    Write-Host ""
    Write-Host "Repo: https://github.com/$repoTarget"
    Write-Host ""
    Write-Host "If you later wire the GitHub MCP server, you'll need to set `$env:$envVarName."
    Write-Host "Re-run this script without -SkipPat to do that."
    exit 0
}

# ---------------------------------------------------------------- Phase B

Write-Host "PHASE B -- Fine-grained PAT for GitHub MCP server (read-only)" -ForegroundColor Yellow
Write-Host ""
Write-Host "This PAT is ONLY used by the GitHub MCP server (.mcp.json) to read repo metadata,"
Write-Host "issues, and PRs. It is NOT used to push code -- gh's auth handles that."
Write-Host ""
Write-Host "Opening https://github.com/settings/personal-access-tokens/new in your browser..."
Write-Host ""
Write-Host "Configure the token EXACTLY as follows:"
Write-Host "  - Token name:        $ProjectName (Claude MCP)"
Write-Host "  - Expiration:        90 days (rotate before expiry)"
Write-Host "  - Resource owner:    your GitHub user (or org if applicable)"
Write-Host "  - Repository access: Only select repositories  ->  $repoTarget"
Write-Host "                       (the repo now exists -- it was created above)"
Write-Host "  - Permissions (Repository):"
Write-Host "       Contents:       Read-only"
Write-Host "       Issues:         Read-only"
Write-Host "       Pull requests:  Read-only"
Write-Host "       Metadata:       Read-only (mandatory)"
Write-Host ""
Write-Host "  All other permissions: leave at 'No access'. Defense-in-depth."
Write-Host ""

Start-Process "https://github.com/settings/personal-access-tokens/new"
Read-Host "Press Enter when the PAT is generated and visible on screen"

Write-Host ""
Write-Host "Paste the PAT (input is hidden)"
$patSecure = Read-Host "Token" -AsSecureString
$pat = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto(
    [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($patSecure)
)

if ([string]::IsNullOrWhiteSpace($pat)) {
    Write-Host "FAIL: Empty token. Aborting (repo is still created -- re-run later)." -ForegroundColor Red
    exit 1
}

if ($pat -notmatch '^github_pat_') {
    Write-Host "WARN: Token doesn't start with 'github_pat_' -- may not be a fine-grained PAT." -ForegroundColor Yellow
    $continue = Read-Host "Continue anyway? (y/N)"
    if ($continue -ne 'y') { exit 1 }
}

Write-Host ""
Write-Host "Storing in `$env:$envVarName (User scope, permanent)..."
[Environment]::SetEnvironmentVariable($envVarName, $pat, [EnvironmentVariableTarget]::User)
Set-Item -Path "env:$envVarName" -Value $pat
Write-Host "OK: Stored." -ForegroundColor Green

# ---------------------------------------------------------------- Done

Write-Host ""
Write-Host "=== Done ===" -ForegroundColor Green
Write-Host ""
Write-Host "Repo:    https://github.com/$repoTarget"
Write-Host "Env var: `$env:$envVarName (User scope -- open a new terminal to use it elsewhere)"
Write-Host ""
Write-Host "Next steps:"
Write-Host "  1. Open a fresh terminal so `$env:$envVarName loads in PATH."
Write-Host "  2. (If MCP enabled) Restart Claude Code so .mcp.json picks up the new env var."
Write-Host "  3. Type /status in Claude to verify the GitHub MCP server connects."
Write-Host ""
