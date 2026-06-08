# PowerGenAI Engineering Foundation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stand up the engineering foundation for PowerGenAI — a `build.ps1` entry point, a Pester 5 test suite (including a hermetic `/buildfeature` end-to-end test), PSScriptAnalyzer linting, a Forgejo Actions workflow, and a `CLAUDE.md` — plus two behavior-preserving testability refactors.

**Architecture:** All dev tooling is additive and lives outside the shipped module (`*.psd1`, `*.psm1`, `Public\`, `Private\`). `build.ps1 -Task Bootstrap|Lint|Test|CI` is the single source of truth, called identically by a developer and by the Forgejo workflow. Tests use Pester 5 with `InModuleScope PowerGenAI` to reach private functions and mock the gateway (`Invoke-RestMethod` / `Invoke-GenAIRestCall`) so nothing touches the network or real host. Two pure helpers are extracted from large functions to make the riskiest logic unit-testable.

**Tech Stack:** Windows PowerShell 5.1, Pester 5.x, PSScriptAnalyzer, Forgejo Actions (GitHub-Actions-compatible YAML).

**Spec:** [docs/superpowers/specs/2026-06-07-engineering-foundation-design.md](../specs/2026-06-07-engineering-foundation-design.md)

**Conventions for every task:**
- Run all commands from the repo root `C:\Users\jason\code\power-genai` in **Windows PowerShell 5.1**.
- Work happens on the `engineering-foundation` branch (already created).
- Commits use Conventional Commits and **end with the trailer** `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>` (shown in every commit step below).
- The two new helpers go in `Private\` as plain (module-scope) `function`s — matching `Register-GenAISlashCommand` / `Invoke-GenAIRestCall` — so the loader and `/reload` pick them up automatically. They are **not** `global:` (only `Get-GenAIDefaultModel` needs that).

---

## File structure

**Created:**
- `build.ps1` — task runner (Bootstrap / Lint / Test / CI).
- `PSScriptAnalyzerSettings.psd1` — lint configuration.
- `tests/_helpers/TestHelpers.psm1` — `Import-PowerGenAIForTest`, `New-GatewayResponse`.
- `tests/Module.Tests.ps1` — import / export / slash-registration / `/reload` smoke.
- `tests/Private.InvokeGenAIRestCall.Tests.ps1`
- `tests/Private.FormatAIResponse.Tests.ps1`
- `tests/Private.RegisterGenAISlashCommand.Tests.ps1`
- `tests/Private.GetGenAICommonPrefix.Tests.ps1`
- `tests/Private.TestGenAIFeatureBody.Tests.ps1`
- `tests/Public.NewGenAIFeature.Tests.ps1` — `/buildfeature` E2E.
- `tests/Public.StartGenAIChat.Tests.ps1` — dispatcher routing.
- `tests/Public.Misc.Tests.ps1` — small commands.
- `Private/Get-GenAICommonPrefix.ps1` — extracted LCP helper.
- `Private/Test-GenAIFeatureBody.ps1` — extracted parse+validate helper.
- `.forgejo/workflows/ci.yml` — CI workflow calling `build.ps1`.
- `CLAUDE.md` — conventions, constraints, dev workflow, deploy boundary.

**Modified:**
- `Private/Read-GenAILine.ps1` — call `Get-GenAICommonPrefix` instead of the inline LCP loop.
- `Public/New-GenAIFeature.ps1` — call `Test-GenAIFeatureBody` instead of inline parse/validate.
- `Public/Start-GenAIChat.ps1` — harden the window-width read so the REPL is testable headless.
- `.gitignore` — ignore generated test artifacts.

---

## Task 1: Harness — `build.ps1`, test helper, and module smoke test

**Files:**
- Create: `build.ps1`
- Create: `tests/_helpers/TestHelpers.psm1`
- Create: `tests/Module.Tests.ps1`

- [ ] **Step 1: Create `build.ps1`**

```powershell
[CmdletBinding()]
param(
    [ValidateSet('Bootstrap', 'Lint', 'Test', 'CI')]
    [string]$Task = 'CI'
)

$ErrorActionPreference = 'Stop'
$repoRoot = $PSScriptRoot

function Invoke-Bootstrap {
    Write-Host '== Bootstrap ==' -ForegroundColor Cyan
    if (-not (Get-PackageProvider -Name NuGet -ErrorAction SilentlyContinue)) {
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope CurrentUser | Out-Null
    }
    if ((Get-PSRepository -Name PSGallery).InstallationPolicy -ne 'Trusted') {
        Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
    }
    $havePester5 = Get-Module -ListAvailable Pester | Where-Object { $_.Version -ge [version]'5.0.0' }
    if (-not $havePester5) {
        Write-Host 'Installing Pester 5.x...' -ForegroundColor Yellow
        Install-Module Pester -MinimumVersion 5.5.0 -Scope CurrentUser -Force -SkipPublisherCheck
    }
    if (-not (Get-Module -ListAvailable PSScriptAnalyzer)) {
        Write-Host 'Installing PSScriptAnalyzer...' -ForegroundColor Yellow
        Install-Module PSScriptAnalyzer -Scope CurrentUser -Force
    }
    Write-Host 'Bootstrap OK.' -ForegroundColor Green
}

function Invoke-Lint {
    Write-Host '== Lint ==' -ForegroundColor Cyan
    Import-Module PSScriptAnalyzer -ErrorAction Stop
    $settings = Join-Path $repoRoot 'PSScriptAnalyzerSettings.psd1'
    $targets = @(
        (Join-Path $repoRoot 'Public'),
        (Join-Path $repoRoot 'Private'),
        (Join-Path $repoRoot 'PowerGenAI.psm1'),
        (Join-Path $repoRoot 'build.ps1')
    )
    $results = @()
    foreach ($t in $targets) {
        if (Test-Path $t) {
            $results += Invoke-ScriptAnalyzer -Path $t -Recurse -Settings $settings
        }
    }
    if ($results.Count -gt 0) { $results | Format-Table -AutoSize | Out-String | Write-Host }
    $errCount = @($results | Where-Object { $_.Severity -eq 'Error' }).Count
    if ($errCount -gt 0) { throw "PSScriptAnalyzer found $errCount error(s)." }
    Write-Host ("Lint OK ({0} finding(s), 0 errors)." -f $results.Count) -ForegroundColor Green
}

function Invoke-Test {
    Write-Host '== Test ==' -ForegroundColor Cyan
    Get-Module Pester | Remove-Module -Force -ErrorAction SilentlyContinue
    Import-Module Pester -MinimumVersion 5.0.0 -Force -ErrorAction Stop
    $config = New-PesterConfiguration
    $config.Run.Path = Join-Path $repoRoot 'tests'
    $config.Run.PassThru = $true
    $config.Run.Exit = $false
    $config.TestResult.Enabled = $true
    $config.TestResult.OutputPath = Join-Path $repoRoot 'testResults.xml'
    $config.TestResult.OutputFormat = 'NUnitXml'
    $config.CodeCoverage.Enabled = $true
    $config.CodeCoverage.Path = @((Join-Path $repoRoot 'Public'), (Join-Path $repoRoot 'Private'))
    $config.CodeCoverage.OutputPath = Join-Path $repoRoot 'coverage.xml'
    $config.Output.Verbosity = 'Detailed'
    $result = Invoke-Pester -Configuration $config
    if ($result.FailedCount -gt 0) { throw "$($result.FailedCount) test(s) failed." }
    Write-Host ("All {0} test(s) passed." -f $result.PassedCount) -ForegroundColor Green
}

try {
    switch ($Task) {
        'Bootstrap' { Invoke-Bootstrap }
        'Lint'      { Invoke-Lint }
        'Test'      { Invoke-Test }
        'CI'        { Invoke-Bootstrap; Invoke-Lint; Invoke-Test }
    }
} catch {
    Write-Host ("BUILD FAILED: " + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
exit 0
```

- [ ] **Step 2: Create `tests/_helpers/TestHelpers.psm1`**

```powershell
$script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

function Import-PowerGenAIForTest {
    # Fresh import of the module under test, into the global session so Pester can see it.
    Import-Module (Join-Path $script:RepoRoot 'PowerGenAI.psd1') -Force -Global
}

function New-GatewayResponse {
    # Builds the OpenAI-style shape the real gateway returns: choices[0].message.content
    param([string]$Content)
    [pscustomobject]@{
        choices = @(
            [pscustomobject]@{ message = [pscustomobject]@{ content = $Content } }
        )
    }
}

Export-ModuleMember -Function Import-PowerGenAIForTest, New-GatewayResponse
```

- [ ] **Step 3: Create `tests/Module.Tests.ps1`**

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Module import and exports' {
    It 'exports the expected public functions' {
        $names = (Get-Command -Module PowerGenAI).Name
        $names | Should -Contain 'Start-GenAIChat'
        $names | Should -Contain 'New-GenAIFeature'
        $names | Should -Contain 'Get-GenAIModels'
        $names | Should -Contain 'Invoke-GenAIHotReload'
    }
}

Describe 'Slash command registration' {
    It 'registers the expected slash commands on import' {
        InModuleScope PowerGenAI {
            $keys = @($script:GenAISlashCommands.Keys)
            $keys | Should -Contain 'models'
            $keys | Should -Contain 'buildfeature'
            $keys | Should -Contain 'clear'
            $keys | Should -Contain 'run'
            $keys | Should -Contain 'review'
        }
    }
}

Describe '/reload re-registers commands' {
    It 'repopulates the registry after a clear + reload' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.Clear()
            $script:GenAISlashCommands.Count | Should -Be 0
            Invoke-GenAIHotReload
            @($script:GenAISlashCommands.Keys) | Should -Contain 'models'
            @($script:GenAISlashCommands.Keys) | Should -Contain 'buildfeature'
        }
    }
}
```

- [ ] **Step 4: Bootstrap the dev dependencies**

Run: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File build.ps1 -Task Bootstrap`
Expected: ends with `Bootstrap OK.` and Pester 5.x + PSScriptAnalyzer are now installed
(`Get-Module -ListAvailable Pester` shows a 5.x version).

- [ ] **Step 5: Run the smoke tests**

Run: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File build.ps1 -Task Test`
Expected: PASS — 3 describes green, `All N test(s) passed.`, exit code 0.

- [ ] **Step 6: Commit**

```bash
git add build.ps1 tests/_helpers/TestHelpers.psm1 tests/Module.Tests.ps1
git commit -m "test: add build.ps1 harness, test helpers, and module smoke tests" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Task 2: Linting — `PSScriptAnalyzerSettings.psd1` + intentional suppression

**Files:**
- Create: `PSScriptAnalyzerSettings.psd1`
- Modify: `Public/Invoke-GenAINativeCommand.ps1` (add inline suppression for the intentional `Invoke-Expression`)

- [ ] **Step 1: Create `PSScriptAnalyzerSettings.psd1`**

```powershell
@{
    # Report errors and warnings; build.ps1 fails the build only on Error severity.
    Severity = @('Error', 'Warning')

    # PowerGenAI is an interactive console REPL — Write-Host is the correct, pervasive
    # output mechanism here, not a smell. Exclude it globally to keep the report signal-rich.
    ExcludeRules = @(
        'PSAvoidUsingWriteHost'
    )
}
```

- [ ] **Step 2: Add inline suppression to `Invoke-GenAINativeCommand`**

In `Public/Invoke-GenAINativeCommand.ps1`, place a suppression attribute directly above the
existing `param([string]$CommandLine)` line — i.e. between the closing `#>` of the help block and
the `param`. The result looks like:

```powershell
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingInvokeExpression', '',
        Justification = 'By design: /run and ! execute ONLY human-typed input (never model output). Documented IL5 control.')]
    param([string]$CommandLine)
```

This suppresses the (intentional) `Invoke-Expression` finding for this function only, without
broadening the global `ExcludeRules`. (`PSAvoidUsingInvokeExpression` is a Warning, so the build
passes either way; this just keeps the lint report clean and records the intent.)

- [ ] **Step 3: Run the linter**

Run: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File build.ps1 -Task Lint`
Expected: PASS — prints a findings table of **warnings only**, ends with `Lint OK (N finding(s), 0 errors).`, exit code 0.

If any **Error**-severity finding appears, fix it at the source if it is a real defect; if it is
an intentional pattern, add a narrow inline `[Diagnostics.CodeAnalysis.SuppressMessageAttribute(...)]`
with a `Justification` on that specific function (do **not** broaden the global `ExcludeRules`).

- [ ] **Step 4: Commit**

```bash
git add PSScriptAnalyzerSettings.psd1 Public/Invoke-GenAINativeCommand.ps1
git commit -m "build: add PSScriptAnalyzer config and lint task; suppress intentional IEX" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Task 3: Tests for `Invoke-GenAIRestCall`

**Files:**
- Create: `tests/Private.InvokeGenAIRestCall.Tests.ps1`

These pin the behavior of existing code; they should pass on first run.

- [ ] **Step 1: Create the test file**

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAIRestCall' {
    It 'throws when no API key is set' {
        InModuleScope PowerGenAI {
            $savedNew = $env:GENAI_API_KEY; $savedOld = $env:GEMINI_API_KEY
            $env:GENAI_API_KEY = $null; $env:GEMINI_API_KEY = $null
            try {
                { Invoke-GenAIRestCall -Endpoint 'models' -Method 'Get' } |
                    Should -Throw -ExpectedMessage '*GENAI_API_KEY*'
            } finally {
                $env:GENAI_API_KEY = $savedNew; $env:GEMINI_API_KEY = $savedOld
            }
        }
    }

    It 'serializes the hashtable body to JSON on POST' {
        InModuleScope PowerGenAI {
            $env:GENAI_API_KEY = 'test-key'
            Mock Invoke-RestMethod { @{ ok = $true } }
            $body = @{ model = 'm'; messages = @(@{ role = 'user'; content = 'hi' }) }
            Invoke-GenAIRestCall -Endpoint 'chat/completions' -Method 'Post' -Body $body
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                $Method -eq 'Post' -and ($Body | ConvertFrom-Json).model -eq 'm'
            }
        }
    }

    It 'sends the GENAI_API_KEY as a Bearer token' {
        InModuleScope PowerGenAI {
            $env:GENAI_API_KEY = 'primary-key'
            Mock Invoke-RestMethod { @{} }
            Invoke-GenAIRestCall -Endpoint 'models' -Method 'Get'
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                $Headers.Authorization -eq 'Bearer primary-key'
            }
        }
    }

    It 'falls back to GEMINI_API_KEY when GENAI_API_KEY is absent' {
        InModuleScope PowerGenAI {
            $env:GENAI_API_KEY = $null
            $env:GEMINI_API_KEY = 'legacy-key'
            Mock Invoke-RestMethod { @{} }
            try {
                Invoke-GenAIRestCall -Endpoint 'models' -Method 'Get'
                Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                    $Headers.Authorization -eq 'Bearer legacy-key'
                }
            } finally { $env:GEMINI_API_KEY = $null }
        }
    }
}
```

- [ ] **Step 2: Run the test file**

Run: `Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.InvokeGenAIRestCall.Tests.ps1 -Output Detailed`
Expected: PASS — 4 tests green.

- [ ] **Step 3: Commit**

```bash
git add tests/Private.InvokeGenAIRestCall.Tests.ps1
git commit -m "test: cover Invoke-GenAIRestCall key handling and body serialization" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Task 4: Tests for `Format-AIResponse`

**Files:**
- Create: `tests/Private.FormatAIResponse.Tests.ps1`

- [ ] **Step 1: Create the test file**

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Format-AIResponse coloring' {
    It 'colors headings yellow' {
        InModuleScope PowerGenAI {
            $script:fg = @()
            Mock Write-Host { if ($ForegroundColor) { $script:fg += $ForegroundColor } }
            Format-AIResponse -Text '# Heading'
            $script:fg | Should -Contain 'Yellow'
        }
    }

    It 'colors fenced code blocks (fence dark-gray, body cyan)' {
        InModuleScope PowerGenAI {
            $fence = [string]([char]96) * 3
            $script:fg = @()
            Mock Write-Host { if ($ForegroundColor) { $script:fg += $ForegroundColor } }
            Format-AIResponse -Text ("{0}`ncode line`n{0}" -f $fence)
            $script:fg | Should -Contain 'DarkGray'
            $script:fg | Should -Contain 'Cyan'
        }
    }

    It 'colors plain text gray' {
        InModuleScope PowerGenAI {
            $script:fg = @()
            Mock Write-Host { if ($ForegroundColor) { $script:fg += $ForegroundColor } }
            Format-AIResponse -Text 'just some text'
            $script:fg | Should -Contain 'Gray'
        }
    }
}
```

- [ ] **Step 2: Run the test file**

Run: `Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.FormatAIResponse.Tests.ps1 -Output Detailed`
Expected: PASS — 3 tests green.

- [ ] **Step 3: Commit**

```bash
git add tests/Private.FormatAIResponse.Tests.ps1
git commit -m "test: cover Format-AIResponse line coloring" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Task 5: Tests for `Register-GenAISlashCommand`

**Files:**
- Create: `tests/Private.RegisterGenAISlashCommand.Tests.ps1`

- [ ] **Step 1: Create the test file**

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Register-GenAISlashCommand' {
    It 'stores a command keyed by name with default type Action' {
        InModuleScope PowerGenAI {
            Register-GenAISlashCommand -Name 'utest1' -Description 'desc one' -Action { 'x' }
            $script:GenAISlashCommands['utest1'].Type | Should -Be 'Action'
            $script:GenAISlashCommands['utest1'].Description | Should -Be 'desc one'
        }
    }

    It 'accepts the Prompt type' {
        InModuleScope PowerGenAI {
            Register-GenAISlashCommand -Name 'utest2' -Description 'd' -Type 'Prompt' -Action { 'p' }
            $script:GenAISlashCommands['utest2'].Type | Should -Be 'Prompt'
        }
    }

    It 'rejects an invalid type' {
        InModuleScope PowerGenAI {
            { Register-GenAISlashCommand -Name 'utest3' -Description 'd' -Type 'Bogus' -Action { } } |
                Should -Throw
        }
    }

    It 'overwrites an existing command on re-register' {
        InModuleScope PowerGenAI {
            Register-GenAISlashCommand -Name 'utest4' -Description 'first' -Action { }
            Register-GenAISlashCommand -Name 'utest4' -Description 'second' -Action { }
            $script:GenAISlashCommands['utest4'].Description | Should -Be 'second'
        }
    }
}
```

- [ ] **Step 2: Run the test file**

Run: `Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.RegisterGenAISlashCommand.Tests.ps1 -Output Detailed`
Expected: PASS — 4 tests green.

- [ ] **Step 3: Commit**

```bash
git add tests/Private.RegisterGenAISlashCommand.Tests.ps1
git commit -m "test: cover Register-GenAISlashCommand registry behavior" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Task 6: Refactor — extract `Get-GenAICommonPrefix` (TDD)

**Files:**
- Create: `tests/Private.GetGenAICommonPrefix.Tests.ps1`
- Create: `Private/Get-GenAICommonPrefix.ps1`
- Modify: `Private/Read-GenAILine.ps1:80-87` (replace the inline LCP loop with a call to the helper)

- [ ] **Step 1: Write the failing test**

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAICommonPrefix' {
    It 'returns the longest common prefix of several items' {
        InModuleScope PowerGenAI { Get-GenAICommonPrefix @('models', 'model', 'mode') | Should -Be 'mode' }
    }
    It 'compares case-insensitively but preserves the first item casing' {
        InModuleScope PowerGenAI { Get-GenAICommonPrefix @('Models', 'models') | Should -Be 'Models' }
    }
    It 'returns empty when there is no common prefix' {
        InModuleScope PowerGenAI { Get-GenAICommonPrefix @('abc', 'xyz') | Should -Be '' }
    }
    It 'returns a single item unchanged' {
        InModuleScope PowerGenAI { Get-GenAICommonPrefix @('only') | Should -Be 'only' }
    }
    It 'returns empty for empty input' {
        InModuleScope PowerGenAI { Get-GenAICommonPrefix @() | Should -Be '' }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GetGenAICommonPrefix.Tests.ps1 -Output Detailed`
Expected: FAIL — `The term 'Get-GenAICommonPrefix' is not recognized` (function not defined yet).

- [ ] **Step 3: Create `Private/Get-GenAICommonPrefix.ps1`**

```powershell
function Get-GenAICommonPrefix {
    <#
    .SYNOPSIS
        Returns the longest common prefix of a set of strings (case-insensitive compare).
    .DESCRIPTION
        Used by Read-GenAILine's Tab-completion to fill the common prefix of multiple matching
        commands. Comparison is case-insensitive but the casing of the FIRST item is preserved
        in the result, matching the original inline behavior. Empty or single-item input is handled.
    .PARAMETER Items
        The candidate strings.
    .EXAMPLE
        Get-GenAICommonPrefix @('models','model','mode')   # -> 'mode'
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    param([string[]]$Items)
    if (-not $Items -or $Items.Count -eq 0) { return '' }
    $common = $Items[0]
    foreach ($h in $Items) {
        $max = [Math]::Min($common.Length, $h.Length)
        $i = 0
        while ($i -lt $max -and [char]::ToLower($common[$i]) -eq [char]::ToLower($h[$i])) { $i++ }
        $common = $common.Substring(0, $i)
    }
    return $common
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GetGenAICommonPrefix.Tests.ps1 -Output Detailed`
Expected: PASS — 5 tests green.

- [ ] **Step 5: Wire `Read-GenAILine` to use the helper**

In `Private/Read-GenAILine.ps1`, replace this inline block (the `elseif ($hits.Count -gt 1)` branch's prefix loop, currently lines ~80-87):

```powershell
                            # Longest common prefix (case-insensitive), preserving first hit's case.
                            $common = $hits[0]
                            foreach ($h in $hits) {
                                $max = [Math]::Min($common.Length, $h.Length)
                                $i = 0
                                while ($i -lt $max -and [char]::ToLower($common[$i]) -eq [char]::ToLower($h[$i])) { $i++ }
                                $common = $common.Substring(0, $i)
                            }
```

with:

```powershell
                            # Longest common prefix (case-insensitive), preserving first hit's case.
                            $common = Get-GenAICommonPrefix $hits
```

- [ ] **Step 6: Run the full suite to confirm nothing regressed**

Run: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File build.ps1 -Task Test`
Expected: PASS — all tests green (module smoke still passes, proving `Read-GenAILine` still loads and the helper is picked up by the loader).

- [ ] **Step 7: Commit**

```bash
git add Private/Get-GenAICommonPrefix.ps1 Private/Read-GenAILine.ps1 tests/Private.GetGenAICommonPrefix.Tests.ps1
git commit -m "refactor: extract Get-GenAICommonPrefix from Read-GenAILine with tests" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Task 7: Refactor — extract `Test-GenAIFeatureBody` (TDD)

This moves the parse + AST-validation logic out of `New-GenAIFeature` into a pure, testable
helper, then rewires `New-GenAIFeature` to call it. Behavior is preserved exactly.

**Files:**
- Create: `tests/Private.TestGenAIFeatureBody.Tests.ps1`
- Create: `Private/Test-GenAIFeatureBody.ps1`
- Modify: `Public/New-GenAIFeature.ps1` (replace inline parse/validate with a helper call)

- [ ] **Step 1: Write the failing tests**

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Test-GenAIFeatureBody' {
    BeforeAll {
        $script:fence = [string]([char]96) * 3
    }

    It 'accepts a clean body with no issues' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: greet someone`n`n${f}powershell`nWrite-Host `"hi `$CommandInput`"`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'greet someone'
            $r.Issues.Count | Should -Be 0
            $r.Command | Should -Be 'greet'
        }
    }

    It 'rejects a body that declares a function' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: d`n`n${f}powershell`nfunction Foo { 'x' }`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'd'
            ($r.Issues -join ' ') | Should -Match 'Do not declare a function'
        }
    }

    It 'rejects an external API URL' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: d`n`n${f}powershell`n`$u = 'https://api.openai.com/v1/x'`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'd'
            ($r.Issues -join ' ') | Should -Match 'external APIs'
        }
    }

    It 'rejects an invalid Invoke-GenAIRestCall parameter' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: d`n`n${f}powershell`nInvoke-GenAIRestCall -Endpoint 'x' -Bogus 1`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'd'
            ($r.Issues -join ' ') | Should -Match 'no -Bogus parameter'
        }
    }

    It 'rejects @args splatting' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: d`n`n${f}powershell`nWrite-Host @args`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'd'
            ($r.Issues -join ' ') | Should -Match '@args'
        }
    }

    It 'warns (not errors) on a hardcoded model' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: d`n`n${f}powershell`n`$b = @{ model = 'gemini-x'; messages = @() }`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'd'
            $r.Issues.Count | Should -Be 0
            ($r.Warnings -join ' ') | Should -Match 'Hardcodes a model'
        }
    }

    It 'derives the command from the function name when COMMAND is missing' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "DESCRIPTION: d`n`n${f}powershell`nWrite-Host 'x'`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Weather' -Description 'd'
            $r.Command | Should -Be 'weather'
        }
    }

    It 'suffixes a reserved command name' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: clear`nDESCRIPTION: d`n`n${f}powershell`nWrite-Host 'x'`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Clear' -Description 'd'
            $r.Command | Should -Be 'clearcmd'
        }
    }

    It 'flags WillOverwrite when the command already exists' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: d`n`n${f}powershell`nWrite-Host 'x'`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'd' -ExistingCommands @('greet', 'models')
            $r.WillOverwrite | Should -BeTrue
        }
    }

    It 'selects the longest fenced block when several are present' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $ai = "COMMAND: greet`nDESCRIPTION: d`n`n${f}text`nshort`n${f}`n`n${f}powershell`nWrite-Host 'the much longer real body here'`n${f}"
            $r = Test-GenAIFeatureBody -AiText $ai -FeatureName 'Invoke-Greet' -Description 'd'
            $r.FullCode | Should -Match 'the much longer real body here'
        }
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TestGenAIFeatureBody.Tests.ps1 -Output Detailed`
Expected: FAIL — `The term 'Test-GenAIFeatureBody' is not recognized`.

- [ ] **Step 3: Create `Private/Test-GenAIFeatureBody.ps1`**

This is the parse/assemble/validate logic lifted verbatim from `New-GenAIFeature` (current lines
~164-313), wrapped as a pure function. (Four-backtick fence below because the body contains literal
triple-backticks.)

````powershell
function Test-GenAIFeatureBody {
    <#
    .SYNOPSIS
        Parses a /buildfeature model response, assembles the full feature file, and validates it.
    .DESCRIPTION
        Pure helper for New-GenAIFeature. Extracts the COMMAND/DESCRIPTION and the longest fenced
        code block from the model's text, assembles the global: function + Register call exactly as
        it will be written to disk, and validates it with the PowerShell AST (no external URLs,
        correct Invoke-GenAIRestCall params, no @args, no re-declared scaffold), returning issues
        (hard, trigger a retry) and warnings (soft, shown as NOTE). No I/O, no gateway calls.
    .PARAMETER AiText
        The raw model response text.
    .PARAMETER FeatureName
        The human-supplied function name (used for the command fallback and the wrapper).
    .PARAMETER Description
        The original feature request (used as a description/help fallback).
    .PARAMETER ExistingCommands
        The currently-registered slash-command names, used to compute WillOverwrite.
    .OUTPUTS
        [pscustomobject] with Command, Description, DescEscaped, FullCode, Issues, Warnings, WillOverwrite.
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [string]$AiText,
        [string]$FeatureName,
        [string]$Description,
        [string[]]$ExistingCommands = @()
    )

    # --- Extract COMMAND (with fallback derived from the function name) ---
    $command = ''
    $mC = [regex]::Match($AiText, '(?m)^\s*COMMAND:\s*(\S+)')
    if ($mC.Success) { $command = $mC.Groups[1].Value }
    $command = ($command -replace '[^a-zA-Z0-9]', '').ToLower()
    if ([string]::IsNullOrWhiteSpace($command)) {
        $command = (($FeatureName -replace '^(?i)(Invoke|Get|Set|New|Add|Remove|Start|Stop)-', '') -replace '[^a-zA-Z0-9]', '').ToLower()
    }
    if ([string]::IsNullOrWhiteSpace($command)) { $command = 'newfeature' }

    $coreReserved = @('help', 'exit', 'quit', 'clear', 'reload', 'buildfeature')
    if ($coreReserved -contains $command) { $command = $command + 'cmd' }

    $willOverwrite = $false
    if ($ExistingCommands -contains $command) { $willOverwrite = $true }

    # --- Extract DESCRIPTION (fallback to the user's request, trimmed) ---
    $desc = ''
    $mD = [regex]::Match($AiText, '(?m)^\s*DESCRIPTION:\s*(.+)$')
    if ($mD.Success) { $desc = $mD.Groups[1].Value.Trim() }
    if ([string]::IsNullOrWhiteSpace($desc)) {
        $desc = $Description
        if ($desc.Length -gt 80) { $desc = $desc.Substring(0, 80) }
    }
    $descEscaped = $desc.Replace("'", "''")

    # --- Extract the body: take the LONGEST fenced block (robust against prose) ---
    $rawBody = ''
    $blocks = [regex]::Matches($AiText, '(?s)```[^\n]*\n(.*?)```')
    if ($blocks.Count -gt 0) {
        $best = $blocks[0]
        foreach ($m in $blocks) {
            if ($m.Groups[1].Value.Length -gt $best.Groups[1].Value.Length) { $best = $m }
        }
        $rawBody = $best.Groups[1].Value
    }
    $rawBody = ($rawBody -replace "`r`n", "`n").Trim()
    $rawBody = ($rawBody -replace '(?im)^\s*(COMMAND|DESCRIPTION)\s*:.*\n?', '').Trim()

    $issues   = @()
    $warnings = @()

    if ([string]::IsNullOrWhiteSpace($rawBody)) {
        $issues += "No code body found. Return the body inside a single ```powershell block."
    }
    if ($rawBody -match '(?im)^\s*function\b')            { $issues += "Do not declare a function. Write only the statements that go inside it." }
    if ($rawBody -match '(?i)Register-GenAISlashCommand') { $issues += "Do not call Register-GenAISlashCommand. The CLI registers the command for you." }
    if ($rawBody -match '(?i)\[CmdletBinding\(\)\]')      { $issues += "Do not include [CmdletBinding()] or a param() block. Use the provided `$CommandInput." }

    $bodyForFile = $rawBody -replace "`n", "`r`n"

    $descForHelp    = (($desc -replace '\s+', ' ') -replace '#>', '# >').Trim()
    $requestForHelp = (($Description -replace '\s+', ' ') -replace '#>', '# >').Trim()
    $genDate        = (Get-Date -Format 'yyyy-MM-dd')

    $fullCode = @"
function global:$FeatureName {
    <#
    .SYNOPSIS
        $descForHelp
    .DESCRIPTION
        Auto-generated PowerGenAI feature, registered as the /$command slash command.
        Original request: $requestForHelp
    .PARAMETER CommandInput
        The argument string passed after /$command (may be empty).
    .EXAMPLE
        /$command
    .NOTES
        Generated by /buildfeature on $genDate. Windows PowerShell 5.1.
    #>
    [CmdletBinding()]
    param([string]`$CommandInput)

$bodyForFile
}

Register-GenAISlashCommand -Name '$command' -Description '$descEscaped' -Type 'Action' -Action {
    param(`$CommandInput)
    global:$FeatureName -CommandInput `$CommandInput
}
"@

    # --- AST validation (keep the AST; don't regex the source) ---
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($fullCode, [ref]$tokens, [ref]$parseErrors)

    if ($parseErrors -and $parseErrors.Count -gt 0) {
        foreach ($pe in $parseErrors) { $issues += ("Syntax error: " + $pe.Message) }
    }

    if ($ast) {
        $strNodes = $ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
            $n -is [System.Management.Automation.Language.ExpandableStringExpressionAst]
        }, $true)
        foreach ($s in $strNodes) {
            if ($s.Extent.Text -match '(?i)googleapis\.com' -or $s.Extent.Text -match '(?i)api\.openai\.com') {
                $issues += "Do not call external APIs. Use the internal gateway: Invoke-GenAIRestCall."
                break
            }
        }

        $cmdNodes = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
        foreach ($c in $cmdNodes) {
            $cn = $c.GetCommandName()
            if ($cn -and $cn -ieq 'Invoke-GenAIRestCall') {
                foreach ($el in $c.CommandElements) {
                    if ($el -is [System.Management.Automation.Language.CommandParameterAst]) {
                        if ($el.ParameterName -notin @('Endpoint', 'Method', 'Body')) {
                            $issues += ("Invoke-GenAIRestCall has no -" + $el.ParameterName + " parameter. Use only -Endpoint, -Method, -Body (a hashtable).")
                        }
                    }
                }
            }
            if ($cn -and $cn -ieq 'ConvertTo-Json') {
                $warnings += "Uses ConvertTo-Json — confirm it is not double-serializing the gateway body."
            }
        }

        $varNodes = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true)
        foreach ($v in $varNodes) {
            if ($v.Splatted -and $v.VariablePath.UserPath -ieq 'args') {
                $issues += "Do not use @args. The body receives `$CommandInput."
                break
            }
        }

        $htNodes = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true)
        foreach ($ht in $htNodes) {
            foreach ($pair in $ht.KeyValuePairs) {
                $keyText = $pair.Item1.Extent.Text.Trim("'`" ")
                if ($keyText -ieq 'model' -and $pair.Item2.Extent.Text -match '^\s*[''"]') {
                    $warnings += ("Hardcodes a model (" + $pair.Item2.Extent.Text.Trim() + "). Prefer (Get-GenAIDefaultModel) so a central model change applies.")
                }
            }
        }
    }

    return [pscustomobject]@{
        Command       = $command
        Description   = $desc
        DescEscaped   = $descEscaped
        FullCode      = $fullCode
        Issues        = @($issues)
        Warnings      = @($warnings)
        WillOverwrite = $willOverwrite
    }
}
````

- [ ] **Step 4: Run the tests to verify they pass**

Run: `Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TestGenAIFeatureBody.Tests.ps1 -Output Detailed`
Expected: PASS — 10 tests green.

- [ ] **Step 5: Rewire `New-GenAIFeature` to call the helper**

In `Public/New-GenAIFeature.ps1`, delete the inline parse/validate block — everything from the
comment `# --- Extract COMMAND (with fallback derived from the function name) ---` down to the end
of the AST-validation `if ($ast) { ... }` block (current lines ~164-313) — and replace it with:

```powershell
        # --- Parse + validate the model output (extracted, unit-tested helper) ---
        $existing = @()
        if ($script:GenAISlashCommands) { $existing = @($script:GenAISlashCommands.Keys) }
        $v = Test-GenAIFeatureBody -AiText $aiText -FeatureName $FeatureName -Description $Description -ExistingCommands $existing

        $command       = $v.Command
        $description   = $v.Description
        $fullCode      = $v.FullCode
        $issues        = @($v.Issues)
        $warnings      = @($v.Warnings)
        $willOverwrite = $v.WillOverwrite
```

Leave everything else in `New-GenAIFeature` unchanged: the `if ($issues.Count -gt 0) { ... retry ... }`
block, the confirm-before-save gate, the file write, and the audit log all keep working because they
read `$command`, `$description`, `$fullCode`, `$issues`, `$warnings`, and `$willOverwrite`. Note:
`$descEscaped` is **not** bound here — it is used only inside `Test-GenAIFeatureBody` when building
`$fullCode`, so `New-GenAIFeature` no longer needs it.

- [ ] **Step 6: Run the full suite + lint**

Run: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File build.ps1 -Task Lint`
Then: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File build.ps1 -Task Test`
Expected: both PASS. Lint reports 0 errors; all tests green (the module still imports, proving
`New-GenAIFeature` parses after the edit).

- [ ] **Step 7: Commit**

```bash
git add Private/Test-GenAIFeatureBody.ps1 Public/New-GenAIFeature.ps1 tests/Private.TestGenAIFeatureBody.Tests.ps1
git commit -m "refactor: extract Test-GenAIFeatureBody from New-GenAIFeature with unit tests" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Task 8: `/buildfeature` end-to-end tests

**Files:**
- Create: `tests/Public.NewGenAIFeature.Tests.ps1`

Hermetic: `Get-Module PowerGenAI` is mocked to return a temp `ModuleBase`, so generated files and
the audit log land in a throwaway directory — never the real `Public\`.

- [ ] **Step 1: Create the test file**

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe '/buildfeature end-to-end' {
    BeforeEach {
        $script:tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('pgai_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $script:tmp 'Public') -Force | Out-Null
    }
    AfterEach {
        if ($script:tmp -and (Test-Path $script:tmp)) { Remove-Item $script:tmp -Recurse -Force }
    }

    It 'saves and audits a valid feature when the user confirms (y)' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet someone`n`n${f}powershell`nWrite-Host `"hi `$CommandInput`"`n${f}"
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Read-Host { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet someone'

            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeTrue
            $audit = Join-Path $Tmp 'Logs\buildfeature-audit.jsonl'
            Test-Path $audit | Should -BeTrue
            (Get-Content $audit -Raw | ConvertFrom-Json).decision | Should -Be 'saved'
        }
    }

    It 'writes nothing and audits aborted when the user declines (n)' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Read-Host { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'n' } }

            New-GenAIFeature -Description 'greet'

            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeFalse
            (Get-Content (Join-Path $Tmp 'Logs\buildfeature-audit.jsonl') -Raw | ConvertFrom-Json).decision | Should -Be 'aborted'
        }
    }

    It 'retries after invalid code, then saves the corrected version' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $bad  = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nfunction Foo { 'x' }`n${f}"
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            $script:calls = 0
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Invoke-GenAIRestCall {
                $script:calls++
                if ($script:calls -eq 1) { New-GatewayResponse -Content $bad } else { New-GatewayResponse -Content $good }
            }
            Mock Read-Host { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet'

            $script:calls | Should -BeGreaterOrEqual 2
            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeTrue
        }
    }
}
```

- [ ] **Step 2: Run the test file**

Run: `Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.NewGenAIFeature.Tests.ps1 -Output Detailed`
Expected: PASS — 3 tests green. No files appear under the real `Public\` (confirm `git status` is clean for `Public/`).

- [ ] **Step 3: Commit**

```bash
git add tests/Public.NewGenAIFeature.Tests.ps1
git commit -m "test: add hermetic /buildfeature end-to-end tests (save/abort/retry)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Task 9: Dispatcher / REPL routing tests (with a small headless-safety fix)

**Files:**
- Modify: `Public/Start-GenAIChat.ps1:34` (harden the window-width read)
- Create: `tests/Public.StartGenAIChat.Tests.ps1`

- [ ] **Step 1: Harden the window-width read so the REPL runs headless**

In `Public/Start-GenAIChat.ps1`, replace this line (currently line 34):

```powershell
        $width = if ($Host.UI.RawUI.WindowSize.Width -gt 0) { $Host.UI.RawUI.WindowSize.Width } else { 80 }
```

with:

```powershell
        $width = 80
        try { if ($Host.UI.RawUI.WindowSize.Width -gt 0) { $width = $Host.UI.RawUI.WindowSize.Width } } catch { $width = 80 }
```

This only changes behavior in the previously-fatal case where `WindowSize` is unavailable (e.g.
redirected output under a test runner); the normal interactive path is unchanged.

- [ ] **Step 2: Create the test file**

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Start-GenAIChat dispatcher routing' {
    It 'routes a ! prefix to the native command runner, not the gateway' {
        InModuleScope PowerGenAI {
            $script:q = [System.Collections.Queue]::new()
            $script:q.Enqueue('!Get-Date'); $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'input exhausted' } $script:q.Dequeue() }
            Mock Clear-Host { }
            Mock Write-Host { }
            Mock Invoke-GenAINativeCommand { }
            Mock Invoke-GenAIRestCall { }

            Start-GenAIChat

            Should -Invoke Invoke-GenAINativeCommand -Times 1 -Exactly
            Should -Invoke Invoke-GenAIRestCall -Times 0 -Exactly
        }
    }

    It 'sends plain text to the gateway and commits both turns to history' {
        InModuleScope PowerGenAI {
            $script:q = [System.Collections.Queue]::new()
            $script:q.Enqueue('hello there'); $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'input exhausted' } $script:q.Dequeue() }
            Mock Clear-Host { }
            Mock Write-Host { }
            Mock Format-AIResponse { }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'hi back' }

            Start-GenAIChat

            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly
            $script:genAIChatHistory.Count | Should -Be 2
            $script:genAIChatHistory[0].role | Should -Be 'user'
            $script:genAIChatHistory[1].role | Should -Be 'assistant'
        }
    }

    It 'does not poison history when the gateway call fails' {
        InModuleScope PowerGenAI {
            $script:q = [System.Collections.Queue]::new()
            $script:q.Enqueue('will fail'); $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'input exhausted' } $script:q.Dequeue() }
            Mock Clear-Host { }
            Mock Write-Host { }
            Mock Invoke-GenAIRestCall { throw 'gateway down' }

            Start-GenAIChat

            $script:genAIChatHistory.Count | Should -Be 0
        }
    }

    It 'runs an Action slash command (/models) without calling the gateway' {
        InModuleScope PowerGenAI {
            $script:q = [System.Collections.Queue]::new()
            $script:q.Enqueue('/models'); $script:q.Enqueue('/exit')
            Mock Read-GenAILine { if ($script:q.Count -eq 0) { throw 'input exhausted' } $script:q.Dequeue() }
            Mock Clear-Host { }
            Mock Write-Host { }
            Mock Get-GenAIModels { }
            Mock Invoke-GenAIRestCall { }

            Start-GenAIChat

            Should -Invoke Get-GenAIModels -Times 1 -Exactly
            Should -Invoke Invoke-GenAIRestCall -Times 0 -Exactly
        }
    }
}
```

- [ ] **Step 3: Run the test file**

Run: `Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.StartGenAIChat.Tests.ps1 -Output Detailed`
Expected: PASS — 4 tests green.

- [ ] **Step 4: Commit**

```bash
git add Public/Start-GenAIChat.ps1 tests/Public.StartGenAIChat.Tests.ps1
git commit -m "test: cover Start-GenAIChat dispatcher routing; harden width read for headless" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Task 10: Tests for the small public commands

**Files:**
- Create: `tests/Public.Misc.Tests.ps1`

- [ ] **Step 1: Create the test file**

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAINativeCommand' {
    It 'evaluates a human-typed expression and returns its result' {
        InModuleScope PowerGenAI { Invoke-GenAINativeCommand -CommandLine '1+1' | Should -Be 2 }
    }
    It 'shows usage on empty input' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Invoke-GenAINativeCommand -CommandLine ''
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Usage' } -Times 1
        }
    }
}

Describe 'Set-GenAIContext' {
    It 'appends a system turn to the conversation history' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @()
            Mock Write-Host { }
            Set-GenAIContext -ContextDescription 'I am a dev'
            $script:genAIChatHistory[-1].role | Should -Be 'system'
            $script:genAIChatHistory[-1].content | Should -Match 'I am a dev'
        }
    }
}

Describe 'Get-GenAICodeReview' {
    It 'builds a review prompt containing the file content' {
        InModuleScope PowerGenAI {
            $file = Join-Path ([System.IO.Path]::GetTempPath()) ('rev_' + [guid]::NewGuid().ToString('N') + '.txt')
            Set-Content -Path $file -Value 'SECRET_MARKER_123'
            try {
                $p = Get-GenAICodeReview -FilePath $file
                $p | Should -Match 'SECRET_MARKER_123'
                $p | Should -Match 'review'
            } finally { Remove-Item $file -Force }
        }
    }
    It 'throws on a missing file' {
        InModuleScope PowerGenAI { { Get-GenAICodeReview -FilePath 'Z:\nope\missing.txt' } | Should -Throw }
    }
}

Describe 'Invoke-GenAIWebResearch' {
    It 'builds a research prompt for the topic' {
        InModuleScope PowerGenAI { Invoke-GenAIWebResearch -Topic 'PowerShell' | Should -Match 'PowerShell' }
    }
}

Describe 'Invoke-GenAIQuery' {
    It 'calls the gateway with the default model and formats the reply' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'the answer' }
            Mock Format-AIResponse { }
            Invoke-GenAIQuery -Prompt 'a question'
            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly
            Should -Invoke Format-AIResponse -ParameterFilter { $Text -eq 'the answer' } -Times 1
        }
    }
}

Describe 'Get-GenAIModels' {
    It 'requests the models endpoint and prints rows without throwing' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { [pscustomobject]@{ data = @([pscustomobject]@{ id = 'm1'; object = 'model'; owned_by = 'x' }) } }
            Mock Write-Host { }
            { Get-GenAIModels } | Should -Not -Throw
            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly
        }
    }
}
```

- [ ] **Step 2: Run the test file**

Run: `Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Misc.Tests.ps1 -Output Detailed`
Expected: PASS — 8 tests green.

- [ ] **Step 3: Commit**

```bash
git add tests/Public.Misc.Tests.ps1
git commit -m "test: cover small public commands (native/context/review/research/query/models)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Task 11: Forgejo Actions workflow + ignore generated artifacts

**Files:**
- Create: `.forgejo/workflows/ci.yml`
- Modify: `.gitignore`

- [ ] **Step 1: Create `.forgejo/workflows/ci.yml`**

```yaml
# PowerGenAI CI. Requires a WINDOWS Forgejo Actions runner (the module is PowerShell 5.1 and
# its tests touch Windows-only APIs). It stays dormant until such a runner is registered with
# the 'windows' label. Until then, run `./build.ps1 -Task CI` locally.
name: CI

on:
  push:
    branches: [ main ]
  pull_request:
    branches: [ main ]

jobs:
  build:
    runs-on: windows
    steps:
      - name: Checkout
        uses: actions/checkout@v4

      - name: Run build.ps1 CI (Windows PowerShell 5.1)
        shell: powershell
        run: ./build.ps1 -Task CI

      - name: Upload test results
        if: always()
        uses: actions/upload-artifact@v3
        with:
          name: test-results
          path: testResults.xml
```

- [ ] **Step 2: Append generated artifacts to `.gitignore`**

Add these lines to the end of `.gitignore`:

```
# Test / build artifacts
testResults.xml
coverage.xml
```

- [ ] **Step 3: Confirm the workflow wires the build entry point**

Run: `Select-String -Path .forgejo/workflows/ci.yml -Pattern 'build.ps1 -Task CI'`
Expected: prints the matching `run: ./build.ps1 -Task CI` line (confirms the file exists and calls the build entry point). Note: actually executing the workflow requires a Windows Forgejo Actions runner and is out of scope for this session.

- [ ] **Step 4: Commit**

```bash
git add .forgejo/workflows/ci.yml .gitignore
git commit -m "ci: add Forgejo Actions workflow calling build.ps1; ignore test artifacts" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Task 12: `CLAUDE.md` and final green CI

**Files:**
- Create: `CLAUDE.md`

- [ ] **Step 1: Create `CLAUDE.md`**

```markdown
# CLAUDE.md — PowerGenAI

PowerGenAI is a modular **Windows PowerShell 5.1** CLI (a Claude-Code-style REPL) for the DoD
`api.genai.mil` OpenAI-compatible gateway. Quick start: `Import-Module PowerGenAI; Start-GenAIChat`.

## Golden rules (do not violate)

1. **PowerShell 5.1 only.** No PS7 syntax (`??`, `?:`, ternary, `-Parallel`, `clean {}` blocks).
2. **One gateway path.** Every AI call goes through `Invoke-GenAIRestCall` (Private). Pass a **raw
   hashtable** to `-Body` — it serializes; never `ConvertTo-Json` yourself. Never call an external
   AI endpoint (no `googleapis.com`, no `api.openai.com`).
3. **Model id from `(Get-GenAIDefaultModel)`** — never hardcode a model string.
4. **Each `Public\*.ps1` self-registers** its slash command via `Register-GenAISlashCommand` at the
   bottom of the file. Functions that must survive `/reload` are declared `function global:`.
5. **IL5 governance:** `/buildfeature` keeps its human confirm-before-save gate and the append-only
   audit log (`Logs\buildfeature-audit.jsonl`). `/run` and `!` execute **human-typed input only** —
   never pipe model output into them.

## Architecture

- `PowerGenAI.psd1` / `PowerGenAI.psm1` — manifest + loader (dot-sources Private then Public; each
  Public file registers its slash command on load; exports Public functions).
- `Private/` — internal helpers: `Invoke-GenAIRestCall` (gateway), `Register-GenAISlashCommand`,
  `Get-GenAIDefaultModel`, `Read-GenAILine` (line editor), `Format-AIResponse` (colorizer),
  `Test-GenAIFeatureBody` (parse+validate generated features), `Get-GenAICommonPrefix` (Tab LCP).
- `Public/` — exported commands; the REPL entry point is `Start-GenAIChat`.
- Dispatcher: `Start-GenAIChat` routes `!` / `/run` → local PowerShell; `/cmd` → registry lookup;
  anything else → the gateway.

## Develop

```powershell
./build.ps1 -Task Bootstrap   # install Pester 5 + PSScriptAnalyzer (online dev/CI; outside IL5)
./build.ps1 -Task Lint        # PSScriptAnalyzer; build fails only on Error severity
./build.ps1 -Task Test        # Pester 5 suite
./build.ps1 -Task CI          # Bootstrap + Lint + Test (what the workflow runs)
```

Run a single test file:

```powershell
Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Module.Tests.ps1 -Output Detailed
```

## Test conventions

- Pester 5. Reach module-private functions and inject mocks with `InModuleScope PowerGenAI`.
- **Never hit the network or the real host.** Mock `Invoke-RestMethod` (for the gateway wrapper) or
  `Invoke-GenAIRestCall` (for anything above it). `tests/_helpers/TestHelpers.psm1` provides
  `Import-PowerGenAIForTest` and `New-GatewayResponse`.
- Intentionally untested: `Convert-PDFtoMD` (Word COM), `Invoke-LatencyTest` (ICMP).

## Deploy boundary (IL5)

Only these ship to an IL5 box: `PowerGenAI.psd1`, `PowerGenAI.psm1`, `Public\`, `Private\`.
Everything else (`build.ps1`, `tests/`, `.forgejo/`, `PSScriptAnalyzerSettings.psd1`, `docs/`,
`CLAUDE.md`) is **dev-only** and must not be copied to the deployment target.
```

- [ ] **Step 2: Run the full pipeline end-to-end**

Run: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File build.ps1 -Task CI`
Expected: PASS — Bootstrap OK, `Lint OK (... 0 errors)`, `All N test(s) passed.`, exit code 0.

- [ ] **Step 3: Confirm the working tree is clean except the intended artifacts**

Run: `git status --porcelain`
Expected: no unexpected modified files; `testResults.xml` and `coverage.xml` are ignored (do not appear). The real `Public/` has no stray generated `.ps1`.

- [ ] **Step 4: Commit**

```bash
git add CLAUDE.md
git commit -m "docs: add CLAUDE.md (conventions, constraints, dev workflow, deploy boundary)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Done — definition of complete

- `./build.ps1 -Task CI` exits 0 locally: deps bootstrap, lint reports 0 errors, all Pester tests pass.
- The two extracted helpers (`Get-GenAICommonPrefix`, `Test-GenAIFeatureBody`) are covered by unit
  tests and wired into `Read-GenAILine` / `New-GenAIFeature` with no behavior change.
- `/buildfeature` is covered end-to-end (save / abort / retry) with no writes to the real `Public\`.
- `.forgejo/workflows/ci.yml` invokes `build.ps1 -Task CI` (dormant until a Windows runner exists).
- `CLAUDE.md` documents conventions, constraints, the dev workflow, and the deploy boundary.
- The shipped module's runtime behavior and IL5 guarantees are unchanged.
