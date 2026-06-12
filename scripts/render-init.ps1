<#
.SYNOPSIS
    Deterministic renderer for /init-project. Consumes init-answers.json and renders
    the template into the project root with atomic semantics.

.DESCRIPTION
    The /init-project slash command runs the interview (via AskUserQuestion) and
    writes the answers to .claude/state/init-answers.json. Then it invokes this
    script. Everything mechanical happens here:

      1. Validate answers JSON.
      2. Derive computed values (PROJECT_UPPER, PAT_ENV_VAR, PAT_ENV_REF, TODAY, ...).
      3. First-pass render of the runtime snippet (so Bootstrap blocks with
         {{PROJECT_NAME}} don't leak into RUNTIME_QUICKSTART).
      4. Render each template into a staging directory.
      5. Validate no leftover {{...}} placeholders.
      6. Validate JSON files parse.
      7. Atomically move staged files into the project root.
      8. Conditional renders (.mcp.json, decision-log, CI workflow).
      9. Append runtime snippet to CLAUDE.md.
     10. Build runtime-aware .gitignore from runtime snippet (single source of truth).
     11. Optional Ralph removal.
     12. Cleanup template scaffolding.
     13. Write .claude/state/initialized.json.

    If any step fails before step 7, nothing in the project root changes.

.PARAMETER AnswersFile
    Path to init-answers.json. Defaults to .claude/state/init-answers.json.

.PARAMETER ProjectRoot
    Project root directory. Defaults to the parent of this script's folder.

.PARAMETER DryRun
    Render to staging and validate, but do not move into project root.

.EXAMPLE
    pwsh scripts/render-init.ps1
    pwsh scripts/render-init.ps1 -DryRun
#>

[CmdletBinding()]
param(
    [string]$AnswersFile = '',
    [string]$ProjectRoot = '',
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

# ------------------------------------------------------------------ paths
if ([string]::IsNullOrWhiteSpace($ProjectRoot)) {
    $ProjectRoot = Split-Path -Parent $PSScriptRoot
}
$ProjectRoot = (Resolve-Path $ProjectRoot).Path

if ([string]::IsNullOrWhiteSpace($AnswersFile)) {
    $AnswersFile = Join-Path $ProjectRoot '.claude\state\init-answers.json'
}

$TemplateDir = Join-Path $ProjectRoot 'templates'
$RuntimeDir  = Join-Path $TemplateDir 'runtimes'
$StageDir    = Join-Path $ProjectRoot '.claude\state\init-stage'

# ------------------------------------------------------------------ helpers
function Write-Step([string]$Msg) {
    Write-Host "  -> $Msg" -ForegroundColor DarkGray
}

function Fail([string]$Msg) {
    Write-Host "ERROR: $Msg" -ForegroundColor Red
    if (Test-Path $StageDir) { Remove-Item -Recurse -Force $StageDir }
    exit 1
}

function Render-String {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Content,
        [Parameter(Mandatory)][hashtable]$Vars
    )
    foreach ($key in $Vars.Keys) {
        $pattern = '\{\{' + [regex]::Escape($key) + '\}\}'
        $Content = [regex]::Replace($Content, $pattern, [string]$Vars[$key])
    }
    return $Content
}

function Render-File {
    param(
        [Parameter(Mandatory)][string]$From,
        [Parameter(Mandatory)][string]$To,
        [Parameter(Mandatory)][hashtable]$Vars
    )
    if (-not (Test-Path $From)) { Fail "missing template: $From" }
    $raw = Get-Content -Raw -LiteralPath $From
    $rendered = Render-String -Content $raw -Vars $Vars

    $leftover = [regex]::Match($rendered, '\{\{[A-Z_][A-Z0-9_]*\}\}')
    if ($leftover.Success) {
        Fail "leftover placeholder '$($leftover.Value)' in rendered $To (from $From)"
    }

    $toDir = Split-Path -Parent $To
    if (-not (Test-Path $toDir)) { New-Item -ItemType Directory -Force -Path $toDir | Out-Null }
    Set-Content -LiteralPath $To -Value $rendered -NoNewline:$false
}

function Validate-Json {
    param([Parameter(Mandatory)][string]$Path)
    try {
        Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json -ErrorAction Stop | Out-Null
    } catch {
        Fail "invalid JSON in $Path : $($_.Exception.Message)"
    }
}

function To-UpperSnake([string]$Name) {
    return ($Name -replace '-', '_').ToUpperInvariant()
}

function To-LowerSnake([string]$Name) {
    return ($Name -replace '-', '_').ToLowerInvariant()
}

# ------------------------------------------------------------------ 1. read + validate answers
if (-not (Test-Path $AnswersFile)) {
    Fail "answers file not found: $AnswersFile (did the /init-project interview write it?)"
}

Write-Host "=== render-init.ps1 ===" -ForegroundColor Cyan
Write-Host "Project root:  $ProjectRoot"
Write-Host "Answers:       $AnswersFile"
Write-Host "Dry run:       $DryRun"
Write-Host ""

try {
    $answers = Get-Content -Raw -LiteralPath $AnswersFile | ConvertFrom-Json -ErrorAction Stop
} catch {
    Fail "answers JSON malformed: $($_.Exception.Message)"
}

$required = @('PROJECT_NAME','PROJECT_DESCRIPTION','RUNTIME','TEST_STRATEGY','GIT_HOST','USE_RALPH','FORBIDDEN_PATTERNS','PROJECT_GOAL')
foreach ($k in $required) {
    if (-not $answers.PSObject.Properties.Name.Contains($k)) {
        Fail "answers JSON missing required key: $k"
    }
}

if ($answers.PROJECT_NAME -notmatch '^[a-z][a-z0-9-]{1,}[a-z0-9]$') {
    Fail "PROJECT_NAME '$($answers.PROJECT_NAME)' must be kebab-case (^[a-z][a-z0-9-]{1,}[a-z0-9]$)"
}

$validRuntimes = @('node','dotnet','python','vanilla-html','godot','other')
if ($answers.RUNTIME -notin $validRuntimes) {
    Fail "RUNTIME '$($answers.RUNTIME)' must be one of: $($validRuntimes -join ', ')"
}

$validHosts = @('github','local')
if ($answers.GIT_HOST -notin $validHosts) {
    Fail "GIT_HOST '$($answers.GIT_HOST)' must be one of: $($validHosts -join ', ')"
}

# Project kind -- optional, defaults to 'app'. 'game' keeps the engine/asset track and
# stages art/style.md + art/assets.json; 'app' strips game-only files after the move.
$projectKind = 'app'
if ($answers.PSObject.Properties.Name.Contains('PROJECT_KIND')) {
    $projectKind = $answers.PROJECT_KIND
}
$validKinds = @('app','game')
if ($projectKind -notin $validKinds) {
    Fail "PROJECT_KIND '$projectKind' must be one of: $($validKinds -join ', ')"
}

$useGithubMcp = $false
$repoVisibility = 'n/a'
if ($answers.GIT_HOST -eq 'github') {
    if (-not $answers.PSObject.Properties.Name.Contains('USE_GITHUB_MCP')) {
        Fail "GIT_HOST=github requires USE_GITHUB_MCP in answers"
    }
    $useGithubMcp = ($answers.USE_GITHUB_MCP -eq 'yes')
    $repoVisibility = if ($answers.PSObject.Properties.Name.Contains('REPO_VISIBILITY')) { $answers.REPO_VISIBILITY } else { 'private' }
}

# Ship/deploy workflow mode -- LEGACY (Q10 is retired; /ship + /deploy are always kept).
# The answer is still accepted and recorded in initialized.json for back-compat.
$shipDeployMode = 'none'
if ($answers.GIT_HOST -eq 'github' -and $answers.TEST_STRATEGY -eq 'framework-with-CI') {
    if ($answers.PSObject.Properties.Name.Contains('SHIP_DEPLOY_MODE')) {
        $shipDeployMode = $answers.SHIP_DEPLOY_MODE
    }
    $validShipModes = @('ship+deploy','ship-only','none')
    if ($shipDeployMode -notin $validShipModes) {
        Fail "SHIP_DEPLOY_MODE '$shipDeployMode' must be one of: $($validShipModes -join ', ')"
    }
}
$useShipFlow   = ($shipDeployMode -in @('ship+deploy','ship-only'))
$useDeployFlow = ($shipDeployMode -eq 'ship+deploy')

# ------------------------------------------------------------------ 2. derive computed values
$projectUpper     = To-UpperSnake $answers.PROJECT_NAME
$projectNameSnake = To-LowerSnake $answers.PROJECT_NAME
$patEnvVar        = if ($answers.GIT_HOST -eq 'github') { "${projectUpper}_GITHUB_PAT" } else { 'n/a' }
# PAT_ENV_REF avoids the brace-eating problem when wrapping a placeholder as
# ${{{PAT_ENV_VAR}}} -- substitution boundaries swallow one brace pair.
$patEnvRef        = if ($answers.GIT_HOST -eq 'github') { '${' + $patEnvVar + '}' } else { 'n/a' }
$useRalphBool     = if ($answers.USE_RALPH -eq 'yes') { 'true' } else { 'false' }
$today            = Get-Date -Format 'yyyy-MM-dd'

$templateGitHash = 'unknown'
$templateSourceFile = Join-Path $ProjectRoot '.claude\state\template-source.json'
if (Test-Path $templateSourceFile) {
    try {
        $ts = Get-Content -Raw -LiteralPath $templateSourceFile | ConvertFrom-Json
        if ($ts.templateCommit) { $templateGitHash = $ts.templateCommit }
    } catch { }
}

# ------------------------------------------------------------------ 3. runtime snippet (first pass for QUICKSTART)
$runtimeSnippetPath = Join-Path $RuntimeDir "$($answers.RUNTIME).md"
if (-not (Test-Path $runtimeSnippetPath)) {
    Fail "runtime snippet missing: $runtimeSnippetPath"
}
$runtimeSnippetRaw = Get-Content -Raw -LiteralPath $runtimeSnippetPath

$snippetVars = @{
    'PROJECT_NAME'       = $answers.PROJECT_NAME
    'PROJECT_NAME_SNAKE' = $projectNameSnake
    'PROJECT_UPPER'      = $projectUpper
    'TODAY'              = $today
}
$runtimeSnippetFirstPass = Render-String -Content $runtimeSnippetRaw -Vars $snippetVars

$bootstrapMatch = [regex]::Match($runtimeSnippetFirstPass, '(?ms)\*\*Bootstrap:\*\*\s*```\r?\n(.+?)\r?\n```')
$testMatch      = [regex]::Match($runtimeSnippetFirstPass, '\*\*Test command:\*\*\s*`?([^`\r\n]+)`?')
$fence = '```'
$runtimeQuickstart = $fence
if ($bootstrapMatch.Success) { $runtimeQuickstart += "`n# Bootstrap`n$($bootstrapMatch.Groups[1].Value.Trim())" }
if ($testMatch.Success)      { $runtimeQuickstart += "`n# Test`n$($testMatch.Groups[1].Value.Trim())" }
$runtimeQuickstart += "`n$fence"

if (-not $bootstrapMatch.Success -and $answers.RUNTIME -ne 'other') {
    Write-Host "WARNING: could not extract Bootstrap block from $runtimeSnippetPath" -ForegroundColor Yellow
}

$vars = @{
    'PROJECT_NAME'        = $answers.PROJECT_NAME
    'PROJECT_DESCRIPTION' = $answers.PROJECT_DESCRIPTION
    'PROJECT_GOAL'        = $answers.PROJECT_GOAL
    'PROJECT_UPPER'       = $projectUpper
    'PROJECT_NAME_SNAKE'  = $projectNameSnake
    'RUNTIME'             = $answers.RUNTIME
    'TEST_STRATEGY'       = $answers.TEST_STRATEGY
    'GIT_HOST'            = $answers.GIT_HOST
    'USE_GITHUB_MCP'      = if ($useGithubMcp) { 'yes' } else { 'no' }
    'USE_RALPH'           = $answers.USE_RALPH
    'USE_RALPH_BOOL'      = $useRalphBool
    'USE_SHIP_FLOW'       = if ($useShipFlow)   { 'yes' } else { 'no' }
    'USE_DEPLOY_FLOW'     = if ($useDeployFlow) { 'yes' } else { 'no' }
    'SHIP_DEPLOY_MODE'    = $shipDeployMode
    'REPO_VISIBILITY'     = $repoVisibility
    'PAT_ENV_VAR'         = $patEnvVar
    'PAT_ENV_REF'         = $patEnvRef
    'FORBIDDEN_PATTERNS'  = $answers.FORBIDDEN_PATTERNS
    'TODAY'               = $today
    'TEMPLATE_GIT_HASH'   = $templateGitHash
    'RUNTIME_QUICKSTART'  = $runtimeQuickstart
    'PROJECT_KIND'        = $projectKind
}

Write-Host "Substitution map:" -ForegroundColor Cyan
$vars.GetEnumerator() | Sort-Object Name | ForEach-Object {
    $v = if ($_.Value.Length -gt 60) { $_.Value.Substring(0,57) + '...' } else { $_.Value }
    Write-Host ("  {0,-22} = {1}" -f $_.Name, $v)
}
Write-Host ""

# ------------------------------------------------------------------ 4. stage
if (Test-Path $StageDir) { Remove-Item -Recurse -Force $StageDir }
New-Item -ItemType Directory -Force -Path $StageDir | Out-Null

$renderPlan = @(
    @{ From = 'CLAUDE.md.template';        To = 'CLAUDE.md' },
    @{ From = 'README.md.template';        To = 'README.md' },
    @{ From = 'plan.md.template';          To = 'plan.md' },
    @{ From = 'tasks.md.template';         To = 'tasks.md' },
    @{ From = 'verification.md.template';  To = 'verification.md' }
)
# Game projects also get the art-direction scaffolding (style preamble + asset manifest).
if ($projectKind -eq 'game') {
    $renderPlan += @{ From = 'art\style.md.template';    To = 'art\style.md' }
    $renderPlan += @{ From = 'art\assets.json.template'; To = 'art\assets.json' }
}

Write-Step "Rendering core files to stage"
foreach ($p in $renderPlan) {
    $src = Join-Path $TemplateDir $p.From
    $dst = Join-Path $StageDir   $p.To
    Render-File -From $src -To $dst -Vars $vars
}

# ------------------------------------------------------------------ 5. append runtime snippet to staged CLAUDE.md
Write-Step "Appending runtime snippet ($($answers.RUNTIME)) to CLAUDE.md"
$runtimeRendered = Render-String -Content $runtimeSnippetRaw -Vars $vars
$leftover = [regex]::Match($runtimeRendered, '\{\{[A-Z_][A-Z0-9_]*\}\}')
if ($leftover.Success) { Fail "leftover placeholder in runtime snippet: $($leftover.Value)" }
$claudePath = Join-Path $StageDir 'CLAUDE.md'
Add-Content -LiteralPath $claudePath -Value "`n$runtimeRendered"

# ------------------------------------------------------------------ 6. build runtime-aware .gitignore
Write-Step "Building .gitignore (base + runtime additions from snippet)"
$baseGitignore = Get-Content -Raw -LiteralPath (Join-Path $ProjectRoot '.gitignore')
$baseGitignore = $baseGitignore.TrimEnd() + "`n"

$gitignoreAdd = ''
$addMatch = [regex]::Match($runtimeSnippetRaw, '(?ms)\*\*\.gitignore additions:\*\*\s*```\r?\n(.+?)\r?\n```')
if ($addMatch.Success) {
    $gitignoreAdd = "`n# Runtime: $($answers.RUNTIME)`n" + $addMatch.Groups[1].Value.Trim() + "`n"
}
Set-Content -LiteralPath (Join-Path $StageDir '.gitignore') -Value ($baseGitignore + $gitignoreAdd)

# ------------------------------------------------------------------ 7. conditional renders
if ($answers.GIT_HOST -eq 'github' -and $useGithubMcp) {
    Write-Step "Rendering .mcp.json (GitHub MCP enabled)"
    Render-File `
        -From (Join-Path $TemplateDir '.mcp.json.template') `
        -To   (Join-Path $StageDir '.mcp.json') `
        -Vars $vars
    Validate-Json (Join-Path $StageDir '.mcp.json')

    Write-Step "Rendering docs/architecture/decision-log.md (ADR-001..003)"
    Render-File `
        -From (Join-Path $TemplateDir 'decision-log.md.template') `
        -To   (Join-Path $StageDir 'docs\architecture\decision-log.md') `
        -Vars $vars
}

if ($answers.GIT_HOST -eq 'github' -and $answers.TEST_STRATEGY -eq 'framework-with-CI') {
    Write-Step "Scaffolding .github/workflows/ci.yml (runtime: $($answers.RUNTIME))"
    $ciYml = switch ($answers.RUNTIME) {
        'node' {
@"
name: CI
on:
  push:
    branches: [main]
  pull_request:
    branches: [main]
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-node@v4
        with:
          node-version: '22'
      - run: npm ci || npm install
      - run: node --test
"@
        }
        'dotnet' {
@"
name: CI
on:
  push:
    branches: [main]
  pull_request:
    branches: [main]
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-dotnet@v4
        with:
          dotnet-version: '10.0.x'
      - run: dotnet restore
      - run: dotnet build --no-restore --configuration Release
      - run: dotnet test --no-build --configuration Release
"@
        }
        'python' {
@"
name: CI
on:
  push:
    branches: [main]
  pull_request:
    branches: [main]
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-python@v5
        with:
          python-version: '3.12'
      - run: pip install -e .[dev]
      - run: pytest
"@
        }
        'vanilla-html' {
@"
name: CI
on:
  push:
    branches: [main]
  pull_request:
    branches: [main]
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-node@v4
        with:
          node-version: '22'
      - run: cd tests && (npm ci || npm install) && node --test
"@
        }
        default {
@"
name: CI
on:
  push:
    branches: [main]
  pull_request:
    branches: [main]
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: echo 'TODO: wire test command for runtime: $($answers.RUNTIME)'
"@
        }
    }
    $ciPath = Join-Path $StageDir '.github\workflows\ci.yml'
    $ciDir  = Split-Path -Parent $ciPath
    if (-not (Test-Path $ciDir)) { New-Item -ItemType Directory -Force -Path $ciDir | Out-Null }
    Set-Content -LiteralPath $ciPath -Value $ciYml
}

# ------------------------------------------------------------------ 8. final placeholder + JSON sweep
Write-Step "Validating staged files (no leftover placeholders, JSON files parse)"
Get-ChildItem -Recurse -File -LiteralPath $StageDir | ForEach-Object {
    $content = Get-Content -Raw -LiteralPath $_.FullName
    $m = [regex]::Match($content, '\{\{[A-Z_][A-Z0-9_]*\}\}')
    if ($m.Success) {
        Fail "leftover placeholder '$($m.Value)' in staged file $($_.FullName)"
    }
    if ($_.Extension -eq '.json') {
        Validate-Json $_.FullName
    }
}

# ------------------------------------------------------------------ 9. atomic move
if ($DryRun) {
    Write-Host ""
    Write-Host "DRY RUN: stage validated. Stage left at $StageDir. Skipping move + cleanup." -ForegroundColor Yellow
    exit 0
}

Write-Step "Moving staged files into project root"
Get-ChildItem -Recurse -File -LiteralPath $StageDir | ForEach-Object {
    $relative = $_.FullName.Substring($StageDir.Length).TrimStart('\','/')
    $dest = Join-Path $ProjectRoot $relative
    $destDir = Split-Path -Parent $dest
    if ($destDir -and -not (Test-Path $destDir)) { New-Item -ItemType Directory -Force -Path $destDir | Out-Null }
    Copy-Item -Force -LiteralPath $_.FullName -Destination $dest
}
Remove-Item -Recurse -Force $StageDir

# ------------------------------------------------------------------ 10. optional Ralph removal
if ($answers.USE_RALPH -ne 'yes') {
    Write-Step "USE_RALPH=no -> removing Ralph drivers"
    Remove-Item -Force (Join-Path $ProjectRoot 'scripts\ralph.sh')  -ErrorAction SilentlyContinue
    Remove-Item -Force (Join-Path $ProjectRoot 'scripts\ralph.ps1') -ErrorAction SilentlyContinue
    Remove-Item -Force (Join-Path $ProjectRoot '.claude\commands\ralph.md') -ErrorAction SilentlyContinue

    $claudeFinal = Join-Path $ProjectRoot 'CLAUDE.md'
    if (Test-Path $claudeFinal) {
        $c = Get-Content -Raw -LiteralPath $claudeFinal
        $c = [regex]::Replace($c, '(?ms)<!-- RALPH-SECTION-START -->.+?<!-- RALPH-SECTION-END -->\r?\n?', '')
        Set-Content -LiteralPath $claudeFinal -Value $c
    }
}

# /ship and /deploy are the core host-agnostic flow (adversarial review on the codebase,
# local commit / folder artifact on PASS) and are kept for EVERY project. The legacy
# SHIP_DEPLOY_MODE answer survives only as metadata in initialized.json
# (see docs/interview-questions.md, "Q10 -- RETIRED").

# ------------------------------------------------------------------ 10b. app projects: strip the game track
if ($projectKind -ne 'game') {
    Write-Step "PROJECT_KIND=app -> removing game-track files"
    $gameOnly = @(
        'docs\engine-selection.md',
        'docs\asset-pipeline.md',
        'docs\worked-example.md',
        'scripts\validate-assets.mjs',
        'scripts\gen-image.mjs',
        'scripts\gen-image.ps1',
        'scripts\gen-image.sh',
        'examples'
    )
    foreach ($g in $gameOnly) {
        $full = Join-Path $ProjectRoot $g
        if (Test-Path $full) {
            if ((Get-Item $full).PSIsContainer) { Remove-Item -Recurse -Force $full }
            else { Remove-Item -Force $full }
        }
    }
    $claudeFinal = Join-Path $ProjectRoot 'CLAUDE.md'
    if (Test-Path $claudeFinal) {
        $c = Get-Content -Raw -LiteralPath $claudeFinal
        $c = [regex]::Replace($c, '(?ms)<!-- GAME-SECTION-START -->.+?<!-- GAME-SECTION-END -->\r?\n?', '')
        Set-Content -LiteralPath $claudeFinal -Value $c
    }
}

# ------------------------------------------------------------------ 10b2. hosting-conditional CLAUDE.md sections
# Exactly one of LOCALONLY-SECTION / GITHUB-SECTION survives in the rendered CLAUDE.md.
$claudeFinal = Join-Path $ProjectRoot 'CLAUDE.md'
if (Test-Path $claudeFinal) {
    $c = Get-Content -Raw -LiteralPath $claudeFinal
    if ($answers.GIT_HOST -eq 'github') {
        $c = [regex]::Replace($c, '(?ms)<!-- LOCALONLY-SECTION-START -->.+?<!-- LOCALONLY-SECTION-END -->\r?\n?', '')
    } else {
        $c = [regex]::Replace($c, '(?ms)<!-- GITHUB-SECTION-START -->.+?<!-- GITHUB-SECTION-END -->\r?\n?', '')
    }
    Set-Content -LiteralPath $claudeFinal -Value $c
}

# ------------------------------------------------------------------ 10c. github projects: allow plain push
# The fail-closed defaults block ALL plain `git push` (local-only template). For
# GIT_HOST=github plain push must work; force-push stays blocked everywhere. Patch the
# bash hook, the settings.json deny list, and BOTH smoke tests (so the safety gate still
# passes afterwards). Find-patterns are ASCII-only so an ANSI/UTF-8 read mismatch cannot
# silently miss; replacements are applied with String.Replace (no regex-group expansion).
if ($answers.GIT_HOST -eq 'github') {
    Write-Step "GIT_HOST=github -> allowing plain push (force-push stays blocked)"
    $pushPatches = @(
        @{ File = '.claude\hooks\pre_tool_bash.sh'
           Pattern = '(?m)^\s*\*"git push"\*\)\s*block "git push[^\r\n]*'
           Replacement = '  # plain git push allowed: GIT_HOST=github (set by /init-project); force-push stays blocked above.' },
        @{ File = '.claude\settings.json'
           Pattern = '(?m)^\s*"Bash\(git push\*\)",\r?\n'
           Replacement = '' },
        @{ File = 'scripts\smoke-perms.sh'
           Pattern = '(?m)^expect_block "git push"\s+pre_tool_bash\.sh[^\r\n]*'
           Replacement = 'expect_block "git push --force" pre_tool_bash.sh ''{"tool_input":{"command":"git push --force origin main"}}''' },
        @{ File = 'scripts\smoke-perms.ps1'
           Pattern = "(?m)^Expect 'git push'[^\r\n]*"
           Replacement = "Expect 'git push --force' 'pre_tool_bash.sh' '{""tool_input"":{""command"":""git push --force origin main""}}' `$true" }
    )
    foreach ($pp in $pushPatches) {
        $f = Join-Path $ProjectRoot $pp.File
        if (-not (Test-Path $f)) { Write-Host "WARNING: $($pp.File) missing -- push patch skipped." -ForegroundColor Yellow; continue }
        $raw = Get-Content -Raw -LiteralPath $f
        $m = [regex]::Match($raw, $pp.Pattern)
        if (-not $m.Success) {
            Write-Host "WARNING: push pattern not found in $($pp.File) -- review manually for GIT_HOST=github." -ForegroundColor Yellow
            continue
        }
        $raw = $raw.Replace($m.Value, $pp.Replacement)
        Set-Content -LiteralPath $f -Value $raw -NoNewline
    }
}

# ------------------------------------------------------------------ 10d. strip surviving section markers
# All conditional strips are done; remove the marker comments of the sections that
# SURVIVED (content stays) so the rendered CLAUDE.md is clean.
$claudeFinal = Join-Path $ProjectRoot 'CLAUDE.md'
if (Test-Path $claudeFinal) {
    $c = Get-Content -Raw -LiteralPath $claudeFinal
    $c = [regex]::Replace($c, '(?m)^<!-- (?:RALPH|SHIP|GAME|LOCALONLY|GITHUB)-SECTION-(?:START|END) -->\r?\n?', '')
    Set-Content -LiteralPath $claudeFinal -Value $c
}

# ------------------------------------------------------------------ 11. cleanup template scaffolding
Write-Step "Cleaning up template scaffolding"
$toRemove = @(
    'BOOTSTRAP.md',
    'templates',
    'docs\interview-questions.md',
    'docs\design-decisions.md',
    '.claude\commands\init-project.md',
    'scripts\render-init.ps1',
    'scripts\new-from-template.ps1',
    'scripts\test-template.ps1'
)
foreach ($r in $toRemove) {
    $full = Join-Path $ProjectRoot $r
    if (Test-Path $full) {
        if ((Get-Item $full).PSIsContainer) {
            Remove-Item -Recurse -Force $full
        } else {
            Remove-Item -Force $full
        }
    }
}
Remove-Item -Force $AnswersFile -ErrorAction SilentlyContinue

# ------------------------------------------------------------------ 12. write initialized.json
Write-Step "Writing .claude/state/initialized.json"
$stateDir = Join-Path $ProjectRoot '.claude\state'
if (-not (Test-Path $stateDir)) { New-Item -ItemType Directory -Force -Path $stateDir | Out-Null }
$state = [ordered]@{
    initializedAt           = $today
    projectName             = $answers.PROJECT_NAME
    projectKind             = $projectKind
    runtime                 = $answers.RUNTIME
    gitHost                 = $answers.GIT_HOST
    useRalph                = ($answers.USE_RALPH -eq 'yes')
    useGithubMcp            = $useGithubMcp
    useShipFlow             = $useShipFlow
    useDeployFlow           = $useDeployFlow
    testStrategy            = $answers.TEST_STRATEGY
    templateCommitOfOrigin  = $templateGitHash
    rendererVersion         = '1.2'
}
$state | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $stateDir 'initialized.json')

# ------------------------------------------------------------------ done
Write-Host ""
Write-Host "=== render-init.ps1: complete ===" -ForegroundColor Green
Write-Host ""
Write-Host "Initialized as $($answers.PROJECT_NAME)."
Write-Host ""
Write-Host "Files rendered:"
Write-Host "  CLAUDE.md plan.md tasks.md verification.md README.md .gitignore"
if ($useGithubMcp) { Write-Host "  .mcp.json  docs\architecture\decision-log.md" }
if ($answers.GIT_HOST -eq 'github' -and $answers.TEST_STRATEGY -eq 'framework-with-CI') {
    Write-Host "  .github\workflows\ci.yml"
}
Write-Host ""
$cmds = "Commands available: /plan /ship /deploy /verify /status"
if ($answers.USE_RALPH -eq 'yes') { $cmds += " /ralph" }
Write-Host $cmds
Write-Host ""
exit 0
