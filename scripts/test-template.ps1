<#
.SYNOPSIS
    Smoke test for the template. Renders synthetic answers via render-init.ps1
    in several configurations, asserts files exist with no leftover placeholders,
    and parses key scripts. Read-only with respect to the actual template repo --
    everything happens in $env:TEMP.

.DESCRIPTION
    Run this before pushing a change to the template. Catches the regressions that
    the human reviewer otherwise has to catch: leftover {{...}} placeholders,
    malformed JSON, scripts that won't parse, conditional renders that misfire.

    Test matrix:
      Case A: node       + github + framework-with-CI + USE_GITHUB_MCP=yes + USE_RALPH=yes
      Case B: vanilla-html + local + no-tests-vibe + USE_RALPH=no
      Case C: python     + github + framework-no-CI + USE_GITHUB_MCP=no + USE_RALPH=yes
      Case D: dotnet     + github + framework-with-CI + USE_GITHUB_MCP=yes + USE_RALPH=yes

.EXAMPLE
    pwsh scripts/test-template.ps1
#>

[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'

$templateRoot = Split-Path -Parent $PSScriptRoot
$results = @()
$failures = 0
$script:currentCase = ''

function Assert {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) {
        Write-Host "    [PASS] $Name" -ForegroundColor Green
        $script:results += [pscustomobject]@{ Case = $script:currentCase; Test = $Name; Verdict = 'PASS' }
    } else {
        Write-Host "    [FAIL] $Name $(if($Detail){"-- $Detail"})" -ForegroundColor Red
        $script:results += [pscustomobject]@{ Case = $script:currentCase; Test = $Name; Verdict = 'FAIL' }
        $script:failures++
    }
}

function Copy-Template {
    param([string]$To)
    if (Test-Path $To) { Remove-Item -Recurse -Force $To }
    New-Item -ItemType Directory -Force -Path $To | Out-Null
    robocopy $templateRoot $To /E /XD .git .claude\state /NFL /NDL /NJH /NJS | Out-Null
    if ($LASTEXITCODE -gt 7) { throw "robocopy failed: $LASTEXITCODE" }
    $script:LASTEXITCODE = 0
}

function Write-Answers {
    param([string]$Dir, [hashtable]$Answers)
    $stateDir = Join-Path $Dir '.claude\state'
    New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
    $Answers | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $stateDir 'init-answers.json')
}

function Run-Case {
    param([string]$Name, [hashtable]$Answers)
    $script:currentCase = $Name
    Write-Host ""
    Write-Host "=== CASE: $Name ===" -ForegroundColor Cyan

    $caseDir = Join-Path $env:TEMP "template-smoke-$Name-$([guid]::NewGuid().ToString('N').Substring(0,8))"
    try {
        Copy-Template -To $caseDir
        Write-Answers -Dir $caseDir -Answers $Answers

        $out = pwsh -NoProfile -File (Join-Path $caseDir 'scripts\render-init.ps1') 2>&1
        $rc = $LASTEXITCODE

        $outStr = ($out | Out-String)
        Assert "renderer exit code 0" ($rc -eq 0) ("got $rc; output: " + $outStr.Substring(0, [Math]::Min(500, $outStr.Length)))

        if ($rc -ne 0) { return }

        # Core files exist
        Assert "CLAUDE.md exists"        (Test-Path (Join-Path $caseDir 'CLAUDE.md'))
        Assert "plan.md exists"          (Test-Path (Join-Path $caseDir 'plan.md'))
        Assert "tasks.md exists"         (Test-Path (Join-Path $caseDir 'tasks.md'))
        Assert "verification.md exists"  (Test-Path (Join-Path $caseDir 'verification.md'))
        Assert "README.md exists"        (Test-Path (Join-Path $caseDir 'README.md'))
        Assert ".gitignore exists"       (Test-Path (Join-Path $caseDir '.gitignore'))
        Assert "initialized.json exists" (Test-Path (Join-Path $caseDir '.claude\state\initialized.json'))

        # Cleanup happened
        Assert "templates/ removed"             (-not (Test-Path (Join-Path $caseDir 'templates')))
        Assert "BOOTSTRAP.md removed"           (-not (Test-Path (Join-Path $caseDir 'BOOTSTRAP.md')))
        Assert "init-project.md removed"        (-not (Test-Path (Join-Path $caseDir '.claude\commands\init-project.md')))
        Assert "render-init.ps1 removed"        (-not (Test-Path (Join-Path $caseDir 'scripts\render-init.ps1')))
        Assert "new-from-template.ps1 removed"  (-not (Test-Path (Join-Path $caseDir 'scripts\new-from-template.ps1')))
        Assert "test-template.ps1 removed"      (-not (Test-Path (Join-Path $caseDir 'scripts\test-template.ps1')))
        Assert "init-answers.json removed"      (-not (Test-Path (Join-Path $caseDir '.claude\state\init-answers.json')))

        # No leftover placeholders
        $placeholderHit = $null
        # .claude/commands is excluded: command docs legitimately show literal {{...}} examples.
        Get-ChildItem -Recurse -File -LiteralPath $caseDir |
            Where-Object { $_.FullName -notlike '*\.claude\commands\*' } | ForEach-Object {
            $c = Get-Content -Raw -LiteralPath $_.FullName -ErrorAction SilentlyContinue
            if ($c -and ($c -match '\{\{[A-Z_][A-Z0-9_]*\}\}')) {
                $placeholderHit = "$($_.FullName) :: $($Matches[0])"
            }
        }
        Assert "no leftover {{PLACEHOLDER}} in any rendered file" ($null -eq $placeholderHit) $placeholderHit

        # initialized.json parses
        $stateOk = $false
        try {
            $st = Get-Content -Raw (Join-Path $caseDir '.claude\state\initialized.json') | ConvertFrom-Json
            $stateOk = ($st.projectName -eq $Answers.PROJECT_NAME)
        } catch {}
        Assert "initialized.json parses + has correct projectName" $stateOk

        # GitHub push-relax patches (step 10c)
        if ($Answers.GIT_HOST -eq 'github') {
            $hookC = Get-Content -Raw (Join-Path $caseDir '.claude\hooks\pre_tool_bash.sh')
            Assert "plain-push hook clause relaxed (github)" ($hookC -notmatch '\*"git push"\*\)')
            Assert "force-push hook clause kept (github)"    ($hookC -match 'git push --force')
            $setC = Get-Content -Raw (Join-Path $caseDir '.claude\settings.json')
            Assert "settings deny lacks plain push (github)" ($setC -notmatch '"Bash\(git push\*\)"')
            Assert "settings deny keeps force push (github)" ($setC -match '"Bash\(git push --force\*\)"')
            $spC = Get-Content -Raw (Join-Path $caseDir 'scripts\smoke-perms.sh')
            Assert "smoke-perms.sh expects force-push (github)" ($spC -match 'git push --force')
            $sppC = Get-Content -Raw (Join-Path $caseDir 'scripts\smoke-perms.ps1')
            Assert "smoke-perms.ps1 expects force-push (github)" ($sppC -match 'git push --force')
        }

        # Game/app track
        if ($Answers.PROJECT_KIND -eq 'game') {
            Assert "art/style.md rendered (game)"    (Test-Path (Join-Path $caseDir 'art\style.md'))
            Assert "art/assets.json rendered (game)" (Test-Path (Join-Path $caseDir 'art\assets.json'))
            $ckGame = Get-Content -Raw (Join-Path $caseDir 'CLAUDE.md')
            Assert "GAME section kept (game)" ($ckGame -match 'Game track')
        } else {
            Assert "game docs removed (app)" (-not (Test-Path (Join-Path $caseDir 'docs\engine-selection.md')))
            $ckApp = Get-Content -Raw (Join-Path $caseDir 'CLAUDE.md')
            Assert "GAME section stripped (app)" ($ckApp -notmatch 'Game track')
        }

        # Conditional: .mcp.json
        $expectMcp = ($Answers.GIT_HOST -eq 'github' -and $Answers.USE_GITHUB_MCP -eq 'yes')
        if ($expectMcp) {
            Assert ".mcp.json exists (USE_GITHUB_MCP=yes)" (Test-Path (Join-Path $caseDir '.mcp.json'))
            $mcpOk = $false
            $mcpParsed = $null
            try { $mcpParsed = Get-Content -Raw (Join-Path $caseDir '.mcp.json') | ConvertFrom-Json; $mcpOk = $true } catch {}
            Assert ".mcp.json parses as JSON" $mcpOk
            if ($mcpOk -and $mcpParsed) {
                $expectedSrv = "github_$(($Answers.PROJECT_NAME -replace '-', '_').ToLowerInvariant())"
                $expectedPatRef = '${' + ($Answers.PROJECT_NAME -replace '-', '_').ToUpperInvariant() + '_GITHUB_PAT}'
                $actualSrv = ($mcpParsed.mcpServers.PSObject.Properties | Select-Object -First 1).Name
                Assert ".mcp.json server name = $expectedSrv" ($actualSrv -eq $expectedSrv) "got '$actualSrv'"
                $actualPatRef = $mcpParsed.mcpServers.$actualSrv.env.GITHUB_PERSONAL_ACCESS_TOKEN
                Assert ".mcp.json PAT env ref = $expectedPatRef" ($actualPatRef -eq $expectedPatRef) "got '$actualPatRef'"
            }
            Assert "decision-log.md exists" (Test-Path (Join-Path $caseDir 'docs\architecture\decision-log.md'))
        } else {
            Assert ".mcp.json NOT created (USE_GITHUB_MCP!=yes)" (-not (Test-Path (Join-Path $caseDir '.mcp.json')))
        }

        # Conditional: CI workflow
        $expectCi = ($Answers.GIT_HOST -eq 'github' -and $Answers.TEST_STRATEGY -eq 'framework-with-CI')
        if ($expectCi) {
            Assert "ci.yml exists (framework-with-CI + github)" (Test-Path (Join-Path $caseDir '.github\workflows\ci.yml'))
        } else {
            Assert "ci.yml NOT created" (-not (Test-Path (Join-Path $caseDir '.github\workflows\ci.yml')))
        }

        # Conditional: Ralph drivers
        if ($Answers.USE_RALPH -eq 'yes') {
            Assert "ralph.ps1 kept (USE_RALPH=yes)" (Test-Path (Join-Path $caseDir 'scripts\ralph.ps1'))
            Assert "ralph.sh kept (USE_RALPH=yes)"  (Test-Path (Join-Path $caseDir 'scripts\ralph.sh'))
        } else {
            Assert "ralph.ps1 removed (USE_RALPH=no)" (-not (Test-Path (Join-Path $caseDir 'scripts\ralph.ps1')))
            Assert "ralph.sh removed (USE_RALPH=no)"  (-not (Test-Path (Join-Path $caseDir 'scripts\ralph.sh')))
            $claudeContent = Get-Content -Raw (Join-Path $caseDir 'CLAUDE.md')
            Assert "RALPH-SECTION removed from CLAUDE.md" ($claudeContent -notmatch 'RALPH-SECTION')
        }

        # Runtime snippet appended
        $claudeContent = Get-Content -Raw (Join-Path $caseDir 'CLAUDE.md')
        $runtimeMarker = switch ($Answers.RUNTIME) {
            'node'         { 'Node' }
            'dotnet'       { '.NET' }
            'python'       { 'Python' }
            'vanilla-html' { 'Vanilla HTML' }
            'godot'        { 'Godot' }
            'other'        { 'Other' }
        }
        Assert "runtime snippet ($($Answers.RUNTIME)) appended to CLAUDE.md" ($claudeContent -match [regex]::Escape($runtimeMarker))

        # Runtime-aware .gitignore additions
        $gi = Get-Content -Raw (Join-Path $caseDir '.gitignore')
        $expectedGitignoreToken = switch ($Answers.RUNTIME) {
            'node'         { 'node_modules' }
            'dotnet'       { 'bin/' }
            'python'       { '__pycache__' }
            'vanilla-html' { 'node_modules' }
            'godot'        { '.godot' }
            'other'        { '' }
        }
        if ($expectedGitignoreToken) {
            Assert ".gitignore contains runtime token '$expectedGitignoreToken'" ($gi -match [regex]::Escape($expectedGitignoreToken))
        }

        # PS scripts parse
        if (Test-Path (Join-Path $caseDir 'scripts\ralph.ps1')) {
            $errs = $null
            $null = [System.Management.Automation.Language.Parser]::ParseFile(
                (Join-Path $caseDir 'scripts\ralph.ps1'), [ref]$null, [ref]$errs)
            Assert "ralph.ps1 parses" (-not $errs -or $errs.Count -eq 0)
        }
        if (Test-Path (Join-Path $caseDir 'scripts\setup-github.ps1')) {
            $errs = $null
            $null = [System.Management.Automation.Language.Parser]::ParseFile(
                (Join-Path $caseDir 'scripts\setup-github.ps1'), [ref]$null, [ref]$errs)
            Assert "setup-github.ps1 parses" (-not $errs -or $errs.Count -eq 0)
        }
    }
    finally {
        Remove-Item -Recurse -Force $caseDir -ErrorAction SilentlyContinue
    }
}

Write-Host "=== template smoke test ===" -ForegroundColor Cyan
Write-Host "Template root: $templateRoot"

Run-Case -Name 'A-node-full' -Answers @{
    PROJECT_NAME = 'smoke-node'; PROJECT_DESCRIPTION = 'Smoke-test node project.'
    RUNTIME = 'node'; TEST_STRATEGY = 'framework-with-CI'
    GIT_HOST = 'github'; REPO_VISIBILITY = 'private'
    USE_GITHUB_MCP = 'yes'; USE_RALPH = 'yes'
    FORBIDDEN_PATTERNS = '- No DB.'; PROJECT_GOAL = 'Ship a passing smoke test.'
}

Run-Case -Name 'B-html-minimal' -Answers @{
    PROJECT_NAME = 'smoke-html'; PROJECT_DESCRIPTION = 'Vanilla HTML local, no Ralph.'
    RUNTIME = 'vanilla-html'; TEST_STRATEGY = 'no-tests-vibe'
    GIT_HOST = 'local'; USE_RALPH = 'no'
    FORBIDDEN_PATTERNS = 'none'; PROJECT_GOAL = 'Open and look at it.'
}

Run-Case -Name 'C-python-no-mcp-no-ci' -Answers @{
    PROJECT_NAME = 'smoke-py'; PROJECT_DESCRIPTION = 'Python, github no MCP, no CI.'
    RUNTIME = 'python'; TEST_STRATEGY = 'framework-no-CI'
    GIT_HOST = 'github'; REPO_VISIBILITY = 'public'
    USE_GITHUB_MCP = 'no'; USE_RALPH = 'yes'
    FORBIDDEN_PATTERNS = '- No DB; no third-party CDN.'
    PROJECT_GOAL = 'Implement and test one function.'
}

Run-Case -Name 'E-godot-game-local' -Answers @{
    PROJECT_NAME = 'smoke-game'; PROJECT_DESCRIPTION = 'Godot game, local-only, full Ralph.'
    PROJECT_KIND = 'game'; RUNTIME = 'godot'; TEST_STRATEGY = 'framework-no-CI'
    GIT_HOST = 'local'; USE_RALPH = 'yes'
    FORBIDDEN_PATTERNS = '- Deterministic generation only.'
    PROJECT_GOAL = 'Render a game-track project.'
}

Run-Case -Name 'D-dotnet-mcp' -Answers @{
    PROJECT_NAME = 'smoke-dotnet'; PROJECT_DESCRIPTION = '.NET full stack.'
    RUNTIME = 'dotnet'; TEST_STRATEGY = 'framework-with-CI'
    GIT_HOST = 'github'; REPO_VISIBILITY = 'private'
    USE_GITHUB_MCP = 'yes'; USE_RALPH = 'yes'
    FORBIDDEN_PATTERNS = '- No reflection in hot path.'
    PROJECT_GOAL = 'Build it.'
}

Write-Host ""
Write-Host "=== Summary ===" -ForegroundColor Cyan
$grouped = $results | Group-Object Case
foreach ($g in $grouped) {
    $pass = ($g.Group | Where-Object Verdict -eq 'PASS').Count
    $fail = ($g.Group | Where-Object Verdict -eq 'FAIL').Count
    $color = if ($fail -eq 0) { 'Green' } else { 'Red' }
    Write-Host ("  {0,-25} pass:{1,3}  fail:{2,3}" -f $g.Name, $pass, $fail) -ForegroundColor $color
}
Write-Host ""

if ($failures -gt 0) {
    Write-Host "FAIL -- $failures assertion(s) failed across the matrix." -ForegroundColor Red
    Write-Host "Failures:" -ForegroundColor Red
    $results | Where-Object Verdict -eq 'FAIL' | Format-Table -AutoSize
    exit 1
} else {
    Write-Host "PASS -- all $(($results).Count) assertions green." -ForegroundColor Green
    exit 0
}
