# /buildfeature v2 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rework `/buildfeature` per the approved spec (`docs/superpowers/specs/2026-06-10-buildfeature-v2-design.md`): JSON-envelope generation probed once with fence fallback, documented gateway knobs on every call, deep static validation, a fast-model critique pass, Prompt-type generated features, `--example` input, diff preview, classified errors.

**Architecture:** Four new small Private helpers (probe, fast-model id, critique, error hint) plus one tiny diff helper; `Test-GenAIFeatureBody` gains format auto-detection and new static checks; `New-GenAIFeature` wires it together. The pipeline NEVER executes generated code (IL5 static-only). All gateway calls in tests are mocked.

**Tech Stack:** Windows PowerShell 5.1, Pester 5, PowerShell AST (`[System.Management.Automation.Language.Parser]`), STARK gateway via `Invoke-GenAIRestCall`.

**Conventions that bind every task:**
- PS 5.1 syntax only — no `??`, no ternary, no `?.`. ESC/backtick literals via `[string]([char]96) * 3` for fences in tests.
- Source files must be pure ASCII; if you add a `•` or any non-ASCII char to a `.ps1`, save it UTF-8 **with BOM** (run the BOM sweep in Task 11; `tests/Encoding.Tests.ps1` enforces).
- Run a single test file: `Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed`
- Never hit the network: mock `Invoke-GenAIRestCall` (and the new helpers where noted).
- Commit after each task with the message given.

---

### Task 1: `Get-GenAIFastModel` (env-driven critique model id)

**Files:**
- Create: `Private/Get-GenAIFastModel.ps1`
- Test: `tests/Private.BuildFeatureHelpers.Tests.ps1` (new file)

- [ ] **Step 1: Write the failing tests**

Create `tests/Private.BuildFeatureHelpers.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIFastModel' {
    It 'returns GENAI_FAST_MODEL when set' {
        InModuleScope PowerGenAI {
            $saved = $env:GENAI_FAST_MODEL
            try {
                $env:GENAI_FAST_MODEL = 'gemini-3.5-fast'
                Get-GenAIFastModel | Should -Be 'gemini-3.5-fast'
            } finally {
                if ($null -eq $saved) { Remove-Item Env:\GENAI_FAST_MODEL -ErrorAction SilentlyContinue }
                else { $env:GENAI_FAST_MODEL = $saved }
            }
        }
    }
    It 'falls back to the default model when unset' {
        InModuleScope PowerGenAI {
            $saved = $env:GENAI_FAST_MODEL
            try {
                Remove-Item Env:\GENAI_FAST_MODEL -ErrorAction SilentlyContinue
                Mock Get-GenAIDefaultModel { 'default-model' }
                Get-GenAIFastModel | Should -Be 'default-model'
            } finally {
                if ($null -ne $saved) { $env:GENAI_FAST_MODEL = $saved }
            }
        }
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `Invoke-Pester -Path ./tests/Private.BuildFeatureHelpers.Tests.ps1 -Output Detailed`
Expected: 2 failures — `Get-GenAIFastModel` is not recognized.

- [ ] **Step 3: Implement**

Create `Private/Get-GenAIFastModel.ps1`:

```powershell
function Get-GenAIFastModel {
    <#
    .SYNOPSIS
        Returns the model id used for fast/cheap auxiliary calls (e.g. the /buildfeature critique).
    .DESCRIPTION
        Reads the GENAI_FAST_MODEL environment variable (e.g. 'gemini-3.5-fast'); when unset or
        blank, falls back to (Get-GenAIDefaultModel) so auxiliary calls always have a valid model
        without hardcoding one (golden rule: no hardcoded model ids).
    .EXAMPLE
        $model = Get-GenAIFastModel
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    [CmdletBinding()]
    param()
    if (-not [string]::IsNullOrWhiteSpace($env:GENAI_FAST_MODEL)) { return $env:GENAI_FAST_MODEL }
    return (Get-GenAIDefaultModel)
}
```

- [ ] **Step 4: Run to verify pass**

Run: `Invoke-Pester -Path ./tests/Private.BuildFeatureHelpers.Tests.ps1 -Output Detailed`
Expected: 2 passed.

- [ ] **Step 5: Commit**

```powershell
git add Private/Get-GenAIFastModel.ps1 tests/Private.BuildFeatureHelpers.Tests.ps1
git commit -m "feat: Get-GenAIFastModel env-driven auxiliary model id"
```

---

### Task 2: `Get-GenAIGatewayErrorHint` (classified gateway errors)

**Files:**
- Create: `Private/Get-GenAIGatewayErrorHint.ps1`
- Test: `tests/Private.BuildFeatureHelpers.Tests.ps1` (append)

- [ ] **Step 1: Write the failing tests** (append to the test file)

```powershell
Describe 'Get-GenAIGatewayErrorHint' {
    It 'maps the documented STARK status codes to hints' {
        InModuleScope PowerGenAI {
            (Get-GenAIGatewayErrorHint -StatusCode 400).Hint | Should -Match 'rejected'
            (Get-GenAIGatewayErrorHint -StatusCode 403).Hint | Should -Match 'scope'
            (Get-GenAIGatewayErrorHint -StatusCode 404).Hint | Should -Match 'model'
            (Get-GenAIGatewayErrorHint -StatusCode 429).Hint | Should -Match 'rate'
            (Get-GenAIGatewayErrorHint -StatusCode 502).Hint | Should -Match 'upstream'
        }
    }
    It 'returns the message for an unknown status' {
        InModuleScope PowerGenAI {
            $h = Get-GenAIGatewayErrorHint -StatusCode 0 -Message 'kaboom'
            $h.Hint | Should -Match 'kaboom'
        }
    }
    It 'parses Retry-After on 429 and caps it at 30' {
        InModuleScope PowerGenAI {
            (Get-GenAIGatewayErrorHint -StatusCode 429 -Headers @{ 'Retry-After' = '7' }).RetryAfterSeconds | Should -Be 7
            (Get-GenAIGatewayErrorHint -StatusCode 429 -Headers @{ 'Retry-After' = '120' }).RetryAfterSeconds | Should -Be 30
            (Get-GenAIGatewayErrorHint -StatusCode 429).RetryAfterSeconds | Should -Be 0
        }
    }
}
```

- [ ] **Step 2: Run to verify failure** (same command; new Describe fails on missing function)

- [ ] **Step 3: Implement**

Create `Private/Get-GenAIGatewayErrorHint.ps1`:

```powershell
function Get-GenAIGatewayErrorHint {
    <#
    .SYNOPSIS
        Maps a gateway failure to a friendly hint using the documented STARK API error semantics.
    .DESCRIPTION
        Pure core: given an HTTP status code (and optional headers/message), returns
        @{ Status; Hint; RetryAfterSeconds }. The -ErrorRecord parameter set extracts the status
        and headers from a WebException response, then delegates to the pure core. Hints follow
        the STARK OpenAPI spec: 400 invalid body, 401 auth, 403 model scope, 404 model not
        enabled, 429 rate limit (Retry-After honoured, capped at 30s), 502 upstream LLM error.
    .PARAMETER StatusCode
        The HTTP status code (0/absent = unknown).
    .PARAMETER Headers
        Optional response headers (hashtable or WebHeaderCollection); used for Retry-After.
    .PARAMETER Message
        Optional raw exception message, used when the status is unknown.
    .PARAMETER ErrorRecord
        An ErrorRecord whose exception may be a WebException with a response.
    .EXAMPLE
        $hint = Get-GenAIGatewayErrorHint -ErrorRecord $_
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    [CmdletBinding(DefaultParameterSetName = 'Raw')]
    param(
        [Parameter(ParameterSetName = 'Raw')][int]$StatusCode = 0,
        [Parameter(ParameterSetName = 'Raw')]$Headers,
        [Parameter(ParameterSetName = 'Raw')][string]$Message = '',
        [Parameter(ParameterSetName = 'Record', Mandatory = $true)]
        [System.Management.Automation.ErrorRecord]$ErrorRecord
    )

    if ($PSCmdlet.ParameterSetName -eq 'Record') {
        $code = 0; $hdrs = $null; $msg = ''
        if ($ErrorRecord.Exception) { $msg = $ErrorRecord.Exception.Message }
        $resp = $null
        if ($ErrorRecord.Exception -is [System.Net.WebException]) { $resp = $ErrorRecord.Exception.Response }
        if ($resp) {
            try { $code = [int]$resp.StatusCode } catch { $code = 0 }
            try { $hdrs = $resp.Headers } catch { $hdrs = $null }
        }
        return (Get-GenAIGatewayErrorHint -StatusCode $code -Headers $hdrs -Message $msg)
    }

    $retryAfter = 0
    if ($Headers) {
        $raw = $null
        try { $raw = $Headers['Retry-After'] } catch { $raw = $null }
        $parsed = 0
        if ($raw -and [int]::TryParse([string]$raw, [ref]$parsed) -and $parsed -gt 0) {
            $retryAfter = [Math]::Min(30, $parsed)
        }
    }

    $hint = switch ($StatusCode) {
        400 { 'the gateway rejected the request body (400). The request may use a field STARK does not accept.' }
        401 { 'authentication failed (401). Check GENAI_API_KEY.' }
        403 { 'the API key lacks scope for this model (403).' }
        404 { 'model not found or not enabled (404). Check /models for available ids.' }
        429 { 'rate limited (429). The gateway throttles tokens/requests per window.' }
        502 { 'upstream LLM error (502). The gateway reached the model but it failed.' }
        default { if ([string]::IsNullOrWhiteSpace($Message)) { 'unknown gateway error.' } else { $Message } }
    }

    return @{ Status = $StatusCode; Hint = $hint; RetryAfterSeconds = $retryAfter }
}
```

- [ ] **Step 4: Run to verify pass** (file's 3 new tests pass; 5 total green)

- [ ] **Step 5: Commit**

```powershell
git add Private/Get-GenAIGatewayErrorHint.ps1 tests/Private.BuildFeatureHelpers.Tests.ps1
git commit -m "feat: Get-GenAIGatewayErrorHint classifies STARK gateway errors"
```

---

### Task 3: `Test-GenAIJsonModeSupport` (session-cached response_format probe)

**Files:**
- Create: `Private/Test-GenAIJsonModeSupport.ps1`
- Test: `tests/Private.BuildFeatureHelpers.Tests.ps1` (append)

- [ ] **Step 1: Write the failing tests** (append)

```powershell
Describe 'Test-GenAIJsonModeSupport' {
    BeforeEach { InModuleScope PowerGenAI { $script:genAIJsonModeSupported = $null } }

    It 'returns true when the probe reply parses as JSON, and sends the right knobs' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content '{"ok":true}' }
            Test-GenAIJsonModeSupport | Should -BeTrue
            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly -ParameterFilter {
                $Body.response_format.type -eq 'json_object' -and
                $Body.temperature -eq 0 -and $Body.max_tokens -eq 50
            }
        }
    }
    It 'returns false when the gateway throws (e.g. 400/502)' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { throw 'Bad Request' }
            Test-GenAIJsonModeSupport | Should -BeFalse
        }
    }
    It 'returns false when the reply is not JSON' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'sure! here is JSON: nope' }
            Test-GenAIJsonModeSupport | Should -BeFalse
        }
    }
    It 'caches the result for the session and -Force re-probes' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content '{"ok":true}' }
            Test-GenAIJsonModeSupport | Should -BeTrue
            Test-GenAIJsonModeSupport | Should -BeTrue
            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly
            Test-GenAIJsonModeSupport -Force | Should -BeTrue
            Should -Invoke Invoke-GenAIRestCall -Times 2 -Exactly
        }
    }
}
```

- [ ] **Step 2: Run to verify failure**

- [ ] **Step 3: Implement**

Create `Private/Test-GenAIJsonModeSupport.ps1`:

```powershell
function Test-GenAIJsonModeSupport {
    <#
    .SYNOPSIS
        Probes (once per session) whether the gateway honours response_format JSON mode.
    .DESCRIPTION
        The STARK spec does not document response_format, but the gateway forwards bodies to the
        upstream Gemini OpenAI-compatibility layer, which supports it. This sends one tiny probe
        (temperature 0, max_tokens 50) asking for a JSON object with response_format json_object.
        Returns $true only when the call succeeds AND the content parses as JSON. The result is
        cached in $script:genAIJsonModeSupported; -Force re-probes. Any failure -> $false (callers
        fall back to the fence contract), so this can never break a build.
    .PARAMETER Model
        Model id to probe with; defaults to (Get-GenAIDefaultModel).
    .PARAMETER Force
        Ignore the cached result and probe again.
    .EXAMPLE
        if (Test-GenAIJsonModeSupport) { '<json mode>' } else { '<fence mode>' }
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [string]$Model = (Get-GenAIDefaultModel),
        [switch]$Force
    )

    if (-not $Force -and $null -ne $script:genAIJsonModeSupported) {
        return [bool]$script:genAIJsonModeSupported
    }

    $supported = $false
    try {
        $body = @{
            model           = $Model
            messages        = @(@{ role = 'user'; content = 'Reply with the JSON object {"ok":true} and nothing else.' })
            response_format = @{ type = 'json_object' }
            temperature     = 0
            max_tokens      = 50
        }
        $resp = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Method 'Post' -Body $body
        $content = $null
        if ($resp -and $resp.choices) { $content = $resp.choices[0].message.content }
        if ($content) {
            $null = $content | ConvertFrom-Json
            $supported = $true
        }
    } catch {
        Write-Verbose ("JSON-mode probe failed; using fence mode: " + $_.Exception.Message)
        $supported = $false
    }

    $script:genAIJsonModeSupported = $supported
    return $supported
}
```

- [ ] **Step 4: Run to verify pass**

- [ ] **Step 5: Commit**

```powershell
git add Private/Test-GenAIJsonModeSupport.ps1 tests/Private.BuildFeatureHelpers.Tests.ps1
git commit -m "feat: Test-GenAIJsonModeSupport cached response_format probe"
```

---

### Task 4: `Get-GenAIFeatureCritique` (advisory fast-model review)

**Files:**
- Create: `Private/Get-GenAIFeatureCritique.ps1`
- Test: `tests/Private.BuildFeatureHelpers.Tests.ps1` (append)

- [ ] **Step 1: Write the failing tests** (append)

```powershell
Describe 'Get-GenAIFeatureCritique' {
    BeforeEach { InModuleScope PowerGenAI { $script:genAIJsonModeSupported = $false } }

    It 'returns the issues array on a revise verdict, using the fast model' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIFastModel { 'fast-model' }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content '{"verdict":"revise","issues":["Get-Florp does not exist"]}' }
            $r = @(Get-GenAIFeatureCritique -Code 'Get-Florp')
            $r.Count | Should -Be 1
            $r[0] | Should -Match 'Get-Florp'
            Should -Invoke Invoke-GenAIRestCall -Times 1 -Exactly -ParameterFilter { $Body.model -eq 'fast-model' -and $Body.temperature -eq 0.2 }
        }
    }
    It 'returns empty on an ok verdict' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content '{"verdict":"ok","issues":[]}' }
            @(Get-GenAIFeatureCritique -Code 'Write-Host hi').Count | Should -Be 0
        }
    }
    It 'parses JSON wrapped in prose (lenient first-to-last brace)' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'Here you go: {"verdict":"revise","issues":["x"]} hope that helps' }
            @(Get-GenAIFeatureCritique -Code 'x').Count | Should -Be 1
        }
    }
    It 'swallows transport failures (advisory layer never throws)' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { throw '502' }
            { $script:r = @(Get-GenAIFeatureCritique -Code 'x') } | Should -Not -Throw
            $script:r.Count | Should -Be 0
        }
    }
    It 'returns empty on garbage content' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'not json at all' }
            @(Get-GenAIFeatureCritique -Code 'x').Count | Should -Be 0
        }
    }
}
```

- [ ] **Step 2: Run to verify failure**

- [ ] **Step 3: Implement**

Create `Private/Get-GenAIFeatureCritique.ps1`:

```powershell
function Get-GenAIFeatureCritique {
    <#
    .SYNOPSIS
        Asks the fast model to review generated feature code for runtime-breaking problems.
    .DESCRIPTION
        Advisory layer for /buildfeature: one buffered call on (Get-GenAIFastModel) with a
        reviewer prompt that returns {"verdict":"ok"|"revise","issues":[...]}. Parses the reply
        leniently (first '{' to last '}'); ANY failure - transport, parse, odd shape - returns an
        empty array so the critique can never block or fail a build. Static-only: it reads code,
        it never runs it.
    .PARAMETER Code
        The assembled feature file content to review.
    .PARAMETER Model
        Reviewer model; defaults to (Get-GenAIFastModel).
    .EXAMPLE
        $issues = @(Get-GenAIFeatureCritique -Code $fullCode)
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Code,
        [string]$Model = (Get-GenAIFastModel)
    )

    $system = @'
You are a strict Windows PowerShell 5.1 code reviewer. Review ONE generated feature file.
Report ONLY runtime-breaking problems: commands that do not exist in Windows PowerShell 5.1,
parameters that do not exist on the command, PowerShell 7-only syntax (??, ?., ternary),
unhandled empty input, misuse of Invoke-GenAIRestCall (its only parameters are -Endpoint,
-Method, -Body; -Body takes a raw hashtable, never JSON text). Do NOT report style issues.
Reply with EXACTLY one JSON object, no other text:
{"verdict":"ok","issues":[]} or {"verdict":"revise","issues":["<problem 1>","<problem 2>"]}
'@

    try {
        $body = @{
            model       = $Model
            messages    = @(
                @{ role = 'system'; content = $system },
                @{ role = 'user'; content = $Code }
            )
            temperature = 0.2
            max_tokens  = 1000
        }
        if (Test-GenAIJsonModeSupport) { $body.response_format = @{ type = 'json_object' } }

        $resp = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Method 'Post' -Body $body
        $content = $null
        if ($resp -and $resp.choices) { $content = [string]$resp.choices[0].message.content }
        if ([string]::IsNullOrWhiteSpace($content)) { return @() }

        $first = $content.IndexOf('{')
        $last  = $content.LastIndexOf('}')
        if ($first -lt 0 -or $last -le $first) { return @() }
        $obj = $content.Substring($first, $last - $first + 1) | ConvertFrom-Json

        if ($obj.verdict -and ([string]$obj.verdict) -ieq 'revise' -and $obj.issues) {
            return @($obj.issues | ForEach-Object { [string]$_ })
        }
        return @()
    } catch {
        Write-Verbose ("Critique skipped: " + $_.Exception.Message)
        return @()
    }
}
```

- [ ] **Step 4: Run to verify pass** (whole helper file green: 14 tests)

- [ ] **Step 5: Commit**

```powershell
git add Private/Get-GenAIFeatureCritique.ps1 tests/Private.BuildFeatureHelpers.Tests.ps1
git commit -m "feat: Get-GenAIFeatureCritique advisory fast-model review"
```

---

### Task 5: `Get-GenAIDiffPreview` (pure diff helper for the overwrite gate)

Implementation detail serving spec section 5 (diff preview); extracted as a pure helper so it is testable.

**Files:**
- Create: `Private/Get-GenAIDiffPreview.ps1`
- Test: `tests/Private.BuildFeatureHelpers.Tests.ps1` (append)

- [ ] **Step 1: Write the failing tests** (append)

```powershell
Describe 'Get-GenAIDiffPreview' {
    It 'marks removed lines with - and added lines with +' {
        InModuleScope PowerGenAI {
            $old = "alpha`nbeta`ngamma"
            $new = "alpha`nBETA2`ngamma"
            $d = @(Get-GenAIDiffPreview -OldText $old -NewText $new)
            ($d -join "`n") | Should -Match '\- beta'
            ($d -join "`n") | Should -Match '\+ BETA2'
        }
    }
    It 'returns empty for identical text' {
        InModuleScope PowerGenAI {
            @(Get-GenAIDiffPreview -OldText "same`nlines" -NewText "same`nlines").Count | Should -Be 0
        }
    }
    It 'caps output and reports the overflow count' {
        InModuleScope PowerGenAI {
            $old = (1..60 | ForEach-Object { "old$_" }) -join "`n"
            $new = (1..60 | ForEach-Object { "new$_" }) -join "`n"
            $d = @(Get-GenAIDiffPreview -OldText $old -NewText $new -MaxLines 10)
            $d.Count | Should -Be 11
            $d[-1] | Should -Match 'more changed lines'
        }
    }
}
```

- [ ] **Step 2: Run to verify failure**

- [ ] **Step 3: Implement**

Create `Private/Get-GenAIDiffPreview.ps1`:

```powershell
function Get-GenAIDiffPreview {
    <#
    .SYNOPSIS
        Builds a simple line diff preview between two texts (for the /buildfeature overwrite gate).
    .DESCRIPTION
        Pure helper. Compares line arrays with Compare-Object and renders removed lines as "- x"
        and added lines as "+ y", capped at -MaxLines with an overflow summary line. Not a unified
        diff - just enough for a human to see what an overwrite changes.
    .PARAMETER OldText
        Existing file content.
    .PARAMETER NewText
        Replacement content.
    .PARAMETER MaxLines
        Maximum diff lines to return before summarizing (default 40).
    .EXAMPLE
        Get-GenAIDiffPreview -OldText $old -NewText $new | ForEach-Object { Write-Host $_ }
    .NOTES
        Windows PowerShell 5.1. Private (not exported). Pure: same input -> same output.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$OldText = '',
        [AllowEmptyString()][string]$NewText = '',
        [int]$MaxLines = 40
    )

    $oldLines = ($OldText -replace "`r`n", "`n") -split "`n"
    $newLines = ($NewText -replace "`r`n", "`n") -split "`n"

    $diff = @(Compare-Object -ReferenceObject $oldLines -DifferenceObject $newLines)
    if ($diff.Count -eq 0) { return @() }

    $out = New-Object System.Collections.Generic.List[string]
    foreach ($d in $diff) {
        if ($out.Count -ge $MaxLines) { break }
        if ($d.SideIndicator -eq '<=') { $out.Add('- ' + $d.InputObject) }
        elseif ($d.SideIndicator -eq '=>') { $out.Add('+ ' + $d.InputObject) }
    }
    if ($diff.Count -gt $MaxLines) {
        $out.Add('... (' + ($diff.Count - $MaxLines) + ' more changed lines)')
    }
    return $out.ToArray()
}
```

- [ ] **Step 4: Run to verify pass**

- [ ] **Step 5: Commit**

```powershell
git add Private/Get-GenAIDiffPreview.ps1 tests/Private.BuildFeatureHelpers.Tests.ps1
git commit -m "feat: Get-GenAIDiffPreview line diff for the overwrite gate"
```

---

### Task 6: `Test-GenAIFeatureBody` — envelope auto-detect, commandType/testHint, Prompt scaffold

**Files:**
- Modify: `Private/Test-GenAIFeatureBody.ps1`
- Test: `tests/Private.TestGenAIFeatureBody.Tests.ps1` (append)

- [ ] **Step 1: Write the failing tests** (append inside the existing `Describe 'Test-GenAIFeatureBody'`)

```powershell
    It 'parses a bare JSON envelope (command, description, commandType, body, testHint)' {
        InModuleScope PowerGenAI {
            $env = '{"command":"weather","description":"Show weather","commandType":"Action","body":"Write-Host $CommandInput","testHint":"/weather Tokyo"}'
            $v = Test-GenAIFeatureBody -AiText $env -FeatureName 'Invoke-Weather' -Description 'weather'
            $v.Issues.Count | Should -Be 0
            $v.Command | Should -Be 'weather'
            $v.Description | Should -Be 'Show weather'
            $v.CommandType | Should -Be 'Action'
            $v.TestHint | Should -Be '/weather Tokyo'
            $v.FullCode | Should -Match 'Write-Host \$CommandInput'
        }
    }
    It 'parses a JSON envelope wrapped in a code fence' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $env = "${f}json`n{`"command`":`"ping`",`"description`":`"d`",`"commandType`":`"Action`",`"body`":`"Write-Host 'pong'`"}`n${f}"
            $v = Test-GenAIFeatureBody -AiText $env -FeatureName 'Invoke-Ping' -Description 'ping'
            $v.Issues.Count | Should -Be 0
            $v.Command | Should -Be 'ping'
            $v.FullCode | Should -Match "Write-Host 'pong'"
        }
    }
    It 'emits a Prompt-type registration for commandType Prompt' {
        InModuleScope PowerGenAI {
            $env = '{"command":"summary","description":"d","commandType":"Prompt","body":"return (\"Summarize: \" + $CommandInput)"}'
            $v = Test-GenAIFeatureBody -AiText $env -FeatureName 'Get-Summary' -Description 'd'
            $v.CommandType | Should -Be 'Prompt'
            $v.FullCode | Should -Match "-Type 'Prompt'"
        }
    }
    It 'defaults an invalid commandType to Action' {
        InModuleScope PowerGenAI {
            $env = '{"command":"x","description":"d","commandType":"Bogus","body":"Write-Host 1"}'
            (Test-GenAIFeatureBody -AiText $env -FeatureName 'Invoke-X' -Description 'd').CommandType | Should -Be 'Action'
        }
    }
    It 'parses COMMANDTYPE and TESTHINT lines in fence mode' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: brief`nDESCRIPTION: d`nCOMMANDTYPE: Prompt`nTESTHINT: /brief hello`n`n${f}powershell`nreturn ('Brief: ' + `$CommandInput)`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Get-Brief' -Description 'd'
            $v.CommandType | Should -Be 'Prompt'
            $v.TestHint | Should -Be '/brief hello'
            $v.FullCode | Should -Match "-Type 'Prompt'"
        }
    }
```

- [ ] **Step 2: Run to verify failure**

Run: `Invoke-Pester -Path ./tests/Private.TestGenAIFeatureBody.Tests.ps1 -Output Detailed`
Expected: the 5 new tests fail (no envelope handling, no CommandType/TestHint properties); the 10 existing tests still pass.

- [ ] **Step 3: Implement** in `Private/Test-GenAIFeatureBody.ps1`

3a. Immediately after the `param(...)` block, add envelope detection:

```powershell
    # --- Format auto-detect: JSON envelope (bare or fenced) takes precedence over fence mode ---
    $envelope = $null
    $trimmedText = ([string]$AiText).Trim()
    if ($trimmedText.StartsWith('{')) {
        try {
            $cand = $trimmedText | ConvertFrom-Json
            if ($cand -and $cand.PSObject.Properties['body']) { $envelope = $cand }
        } catch { Write-Verbose 'AiText is not bare JSON; trying fenced JSON.' }
    }
    if (-not $envelope) {
        foreach ($fb in [regex]::Matches($AiText, '(?s)```[^\n]*\n(.*?)```')) {
            $inner = $fb.Groups[1].Value.Trim()
            if ($inner.StartsWith('{')) {
                try {
                    $cand = $inner | ConvertFrom-Json
                    if ($cand -and $cand.PSObject.Properties['body']) { $envelope = $cand; break }
                } catch { Write-Verbose 'Fenced block is not envelope JSON.' }
            }
        }
    }
```

3b. Make COMMAND extraction envelope-aware — replace the line `$mC = [regex]::Match($AiText, '(?m)^\s*COMMAND:\s*(\S+)')` and its `if` with:

```powershell
    if ($envelope -and $envelope.command) { $command = [string]$envelope.command }
    else {
        $mC = [regex]::Match($AiText, '(?m)^\s*COMMAND:\s*(\S+)')
        if ($mC.Success) { $command = $mC.Groups[1].Value }
    }
```

3c. Make DESCRIPTION extraction envelope-aware — replace `$mD = ...` and its `if` with:

```powershell
    if ($envelope -and $envelope.description) { $desc = [string]$envelope.description }
    else {
        $mD = [regex]::Match($AiText, '(?m)^\s*DESCRIPTION:\s*(.+)$')
        if ($mD.Success) { $desc = $mD.Groups[1].Value.Trim() }
    }
```

3d. After the `$descEscaped = ...` line, add commandType + testHint extraction:

```powershell
    # --- commandType (Action default) and optional testHint, from envelope or fence-mode lines ---
    $commandType = 'Action'
    $testHint = ''
    if ($envelope) {
        if ($envelope.PSObject.Properties['commandType'] -and ([string]$envelope.commandType) -match '^(?i)prompt$') { $commandType = 'Prompt' }
        if ($envelope.PSObject.Properties['testHint']) { $testHint = [string]$envelope.testHint }
    } else {
        $mT = [regex]::Match($AiText, '(?m)^\s*COMMANDTYPE:\s*(\S+)')
        if ($mT.Success -and $mT.Groups[1].Value -match '^(?i)prompt$') { $commandType = 'Prompt' }
        $mH = [regex]::Match($AiText, '(?m)^\s*TESTHINT:\s*(.+)$')
        if ($mH.Success) { $testHint = $mH.Groups[1].Value.Trim() }
    }
```

3e. Make body extraction envelope-aware — wrap the existing "longest fenced block" logic:

```powershell
    $rawBody = ''
    if ($envelope) {
        $rawBody = [string]$envelope.body
    } else {
        $blocks = [regex]::Matches($AiText, '(?s)```[^\n]*\n(.*?)```')
        if ($blocks.Count -gt 0) {
            $best = $blocks[0]
            foreach ($m in $blocks) {
                if ($m.Groups[1].Value.Length -gt $best.Groups[1].Value.Length) { $best = $m }
            }
            $rawBody = $best.Groups[1].Value
        }
    }
```

(The two normalization lines that follow — CRLF fold and COMMAND/DESCRIPTION strip — stay unchanged.)

3f. In the `$fullCode` here-string, change the Register line from `-Type 'Action'` to interpolate, and adjust the no-body issue text:

Change `Register-GenAISlashCommand -Name '$command' -Description '$descEscaped' -Type 'Action' -Action {` to:

```
Register-GenAISlashCommand -Name '$command' -Description '$descEscaped' -Type '$commandType' -Action {
```

Change the empty-body issue message to cover both modes: `"No code body found. Return the body inside a single ```powershell block (or the 'body' field of the JSON envelope)."`

3g. Add `CommandType` and `TestHint` to the returned object:

```powershell
    return [pscustomobject]@{
        Command       = $command
        Description   = $desc
        DescEscaped   = $descEscaped
        CommandType   = $commandType
        TestHint      = $testHint
        FullCode      = $fullCode
        Issues        = @($issues)
        Warnings      = @($warnings)
        WillOverwrite = $willOverwrite
    }
```

- [ ] **Step 4: Run to verify pass** — all 15 tests in the file green.

- [ ] **Step 5: Commit**

```powershell
git add Private/Test-GenAIFeatureBody.ps1 tests/Private.TestGenAIFeatureBody.Tests.ps1
git commit -m "feat: feature-body envelope auto-detect, commandType, testHint, Prompt scaffold"
```

---

### Task 7: `Test-GenAIFeatureBody` — command resolution + parameter validation (hard issues)

**Files:**
- Modify: `Private/Test-GenAIFeatureBody.ps1` (inside the existing `if ($ast) { ... }` block, after the existing `$cmdNodes` loop)
- Test: `tests/Private.TestGenAIFeatureBody.Tests.ps1` (append)

- [ ] **Step 1: Write the failing tests** (append; build fenced bodies with the `$f` fence pattern used by existing tests)

```powershell
    It 'hard-fails a body that calls a nonexistent command' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`nGet-FlorpData -Path 'c:\'`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Issues | Where-Object { $_ -match "Get-FlorpData" }).Count | Should -BeGreaterThan 0
        }
    }
    It 'hard-fails a known command called with a nonexistent parameter' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`nGet-ChildItem -Florp 5`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Issues | Where-Object { $_ -match 'Florp' }).Count | Should -BeGreaterThan 0
        }
    }
    It 'accepts exact, alias, and unambiguous-prefix parameters' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`nWrite-Host 'hi' -Fore Yellow`nGet-ChildItem -LiteralPath `$env:TEMP | Out-Null`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            $v.Issues.Count | Should -Be 0
        }
    }
    It 'skips dynamic invocations and module-private helpers resolve' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`n`$c = 'Get-Date'`n& `$c | Out-Null`n`$p = ConvertTo-GenAITextPrompt -Instruction 'go' -Body 'b'`nWrite-Host `$p`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            $v.Issues.Count | Should -Be 0
        }
    }
```

- [ ] **Step 2: Run to verify failure** (first two fail — no resolution checks yet; last two pass trivially today, they guard against over-flagging once the checks land)

- [ ] **Step 3: Implement** — inside `if ($ast) { ... }`, after the existing `foreach ($c in $cmdNodes)` loop, add:

```powershell
        # --- Command resolution + parameter validation (static; catches "saved but broken") ---
        foreach ($c in $cmdNodes) {
            $cn = $c.GetCommandName()
            if (-not $cn) { continue }                                   # & $var - not statically resolvable
            if ($cn -ieq $FeatureName) { continue }                      # self-reference (not defined yet)
            if ($cn -ieq 'Invoke-GenAIRestCall') { continue }            # dedicated check above owns this

            $ri = Get-Command -Name $cn -ErrorAction SilentlyContinue
            if (-not $ri) {
                $issues += ("Unknown command '" + $cn + "' - it is not available in Windows PowerShell 5.1 on this system. Use a command that exists.")
                continue
            }

            # Parameter-name validation for cmdlets/functions (skip Applications/scripts).
            $resolved = $ri
            if ($ri.CommandType -eq 'Alias' -and $ri.ResolvedCommand) { $resolved = $ri.ResolvedCommand }
            if ($resolved.CommandType -notin @('Cmdlet', 'Function')) { continue }
            if (-not $resolved.Parameters -or $resolved.Parameters.Count -eq 0) { continue }

            $paramNames = @($resolved.Parameters.Keys)
            foreach ($pv in $resolved.Parameters.Values) { $paramNames += @($pv.Aliases) }

            foreach ($el in $c.CommandElements) {
                if ($el -isnot [System.Management.Automation.Language.CommandParameterAst]) { continue }
                $pn = $el.ParameterName
                $exact  = @($paramNames | Where-Object { $_ -ieq $pn })
                $prefix = @($paramNames | Where-Object { $_.StartsWith($pn, [System.StringComparison]::OrdinalIgnoreCase) })
                if ($exact.Count -eq 0 -and $prefix.Count -ne 1) {
                    $issues += ("'" + $cn + "' has no parameter -" + $pn + " (or it is ambiguous). Check the command's real parameters.")
                }
            }
        }
```

- [ ] **Step 4: Run to verify pass** — all 19 tests green. Also run `Invoke-Pester -Path ./tests/Public.NewGenAIFeature.Tests.ps1` (the e2e bodies use `Write-Host` only — must stay green).

- [ ] **Step 5: Commit**

```powershell
git add Private/Test-GenAIFeatureBody.ps1 tests/Private.TestGenAIFeatureBody.Tests.ps1
git commit -m "feat: static command + parameter resolution in feature validation"
```

---

### Task 8: `Test-GenAIFeatureBody` — STARK schema, PS7 syntax, non-ASCII, Prompt double-call (warnings)

**Files:**
- Modify: `Private/Test-GenAIFeatureBody.ps1`
- Test: `tests/Private.TestGenAIFeatureBody.Tests.ps1` (append)

- [ ] **Step 1: Write the failing tests** (append)

```powershell
    It 'warns when a gateway body uses a key the STARK spec does not document' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`n`$body = @{ model = (Get-GenAIDefaultModel); messages = @(); response_format = @{ type = 'json_object' } }`n`$r = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body `$body`nWrite-Host `$r`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Warnings | Where-Object { $_ -match 'STARK' -and $_ -match 'response_format' }).Count | Should -BeGreaterThan 0
        }
    }
    It 'does not warn for documented gateway body keys' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`n`$body = @{ model = (Get-GenAIDefaultModel); messages = @(); temperature = 0.2; max_tokens = 100 }`n`$r = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body `$body`nWrite-Host `$r`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Warnings | Where-Object { $_ -match 'STARK' }).Count | Should -Be 0
        }
    }
    It 'warns on PS7-only operators in the body' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`n`$v = `$a ?? 'fallback'`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Warnings + $v.Issues | Where-Object { $_ -match '5\.1|PowerShell 7' }).Count | Should -BeGreaterThan 0
        }
    }
    It 'does not fire the PS7 warning for ?? inside a string' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`nWrite-Host 'what?? really??'`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Warnings | Where-Object { $_ -match 'PowerShell 7' }).Count | Should -Be 0
        }
    }
    It 'warns on non-ASCII characters in the body' {
        InModuleScope PowerGenAI {
            $f = [string]([char]96) * 3
            $em = [string][char]0x2014
            $t = "COMMAND: x`nDESCRIPTION: d`n`n${f}powershell`nWrite-Host 'a${em}b'`n${f}"
            $v = Test-GenAIFeatureBody -AiText $t -FeatureName 'Invoke-X' -Description 'd'
            @($v.Warnings | Where-Object { $_ -match 'ASCII' }).Count | Should -BeGreaterThan 0
        }
    }
    It 'warns when a Prompt-type body also calls the gateway itself' {
        InModuleScope PowerGenAI {
            $env = '{"command":"s","description":"d","commandType":"Prompt","body":"$r = Invoke-GenAIRestCall -Endpoint \"chat/completions\" -Body @{model=(Get-GenAIDefaultModel);messages=@()}\nreturn $r"}'
            $v = Test-GenAIFeatureBody -AiText $env -FeatureName 'Get-S' -Description 'd'
            @($v.Warnings | Where-Object { $_ -match 'Prompt' -and $_ -match 'gateway' }).Count | Should -BeGreaterThan 0
        }
    }
```

- [ ] **Step 2: Run to verify failure** (the PS7-in-string and documented-keys tests pass today as guards; the other four fail)

- [ ] **Step 3: Implement**

3a. Replace the existing hardcoded-model hashtable walk (the `foreach ($ht in $htNodes)` loop) with a combined walk that also does the STARK schema check:

```powershell
        $starkKeys = @('model', 'messages', 'max_tokens', 'stream', 'temperature')
        $htNodes = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true)
        foreach ($ht in $htNodes) {
            $keys = @()
            foreach ($pair in $ht.KeyValuePairs) {
                $keyText = $pair.Item1.Extent.Text.Trim("'`" ")
                $keys += $keyText
                if ($keyText -ieq 'model' -and $pair.Item2.Extent.Text -match '^\s*[''"]') {
                    $warnings += ("Hardcodes a model (" + $pair.Item2.Extent.Text.Trim() + "). Prefer (Get-GenAIDefaultModel) so a central model change applies.")
                }
            }
            # A hashtable with BOTH model and messages keys is a gateway body: validate against
            # the STARK ChatCompletionRequest schema (documented keys only).
            $hasModel = @($keys | Where-Object { $_ -ieq 'model' }).Count -gt 0
            $hasMessages = @($keys | Where-Object { $_ -ieq 'messages' }).Count -gt 0
            if ($hasModel -and $hasMessages) {
                foreach ($k in $keys) {
                    if (@($starkKeys | Where-Object { $_ -ieq $k }).Count -eq 0) {
                        $warnings += ("Gateway body key '" + $k + "' is not in the STARK API spec (documented: model, messages, max_tokens, stream, temperature). It may be ignored or rejected.")
                    }
                }
            }
        }
```

3b. After the AST block (still before the `return`), add the text-level scans on `$rawBody`:

```powershell
    # --- Text-level scans (host-independent; run even when parsing failed) ---
    if (-not [string]::IsNullOrWhiteSpace($rawBody)) {
        # Strip string literals and comments so quoted text cannot false-positive.
        $scrubbed = $rawBody -replace "'[^']*'", "''" -replace '"[^"]*"', '""' -replace '(?m)#.*$', ''
        if ($scrubbed -match '\?\?=?' -or $scrubbed -match '\?\.(?=\w)' -or $scrubbed -match '\?\[') {
            $warnings += 'Uses a PowerShell 7-only operator (??, ?. or ?[]). This breaks Windows PowerShell 5.1.'
        }
        if ($rawBody -match '[^\x00-\x7F]') {
            $warnings += 'Body contains non-ASCII characters (e.g. em-dash or smart quotes). Saved file is BOM-safe, but console output may mangle; prefer ASCII.'
        }
        if ($commandType -eq 'Prompt' -and $rawBody -match '(?i)Invoke-GenAI(Rest|Stream)Call') {
            $warnings += 'Prompt-type body calls the gateway itself; the dispatcher already sends the returned prompt to the AI (double call).'
        }
    }
```

- [ ] **Step 4: Run to verify pass** — file fully green (25 tests). Note: under PS 5.1 the `??` body ALSO produces a hard syntax-error issue from the parser — the test accepts either, by matching across `Warnings + Issues`.

- [ ] **Step 5: Commit**

```powershell
git add Private/Test-GenAIFeatureBody.ps1 tests/Private.TestGenAIFeatureBody.Tests.ps1
git commit -m "feat: STARK schema, PS7-syntax, non-ASCII, Prompt double-call checks"
```

---

### Task 9: `New-GenAIFeature` — knobs, prompt variants, STARK card, envelope wiring

**Files:**
- Modify: `Public/New-GenAIFeature.ps1`
- Test: `tests/Public.NewGenAIFeature.Tests.ps1` (append)

- [ ] **Step 1: Write the failing tests** (append inside the existing Describe; reuse its BeforeEach/AfterEach tmp pattern)

```powershell
    It 'builds from a JSON envelope in JSON mode with the documented knobs set' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $env = '{"command":"greet","description":"greet someone","commandType":"Action","body":"Write-Host (\"hi \" + $CommandInput)","testHint":"/greet world"}'
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $true }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $env }
            Mock Read-Host { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet someone'

            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeTrue
            Should -Invoke Invoke-GenAIRestCall -ParameterFilter {
                $Body.temperature -eq 0.2 -and $Body.max_tokens -eq 4000 -and $Body.response_format.type -eq 'json_object'
            }
            $audit = Get-Content (Join-Path $Tmp 'Logs\buildfeature-audit.jsonl') -Raw | ConvertFrom-Json
            $audit.jsonMode | Should -BeTrue
            $audit.testHint | Should -Be '/greet world'
            $audit.commandType | Should -Be 'Action'
        }
    }
    It 'builds a Prompt-type feature whose file registers with -Type Prompt' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $env = '{"command":"brief","description":"summarize input","commandType":"Prompt","body":"return (\"Summarize: \" + $CommandInput)"}'
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $true }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $env }
            Mock Read-Host { if ($Prompt -match 'function name') { 'Get-Brief' } else { 'y' } }

            New-GenAIFeature -Description 'summarize input'

            (Get-Content (Join-Path $Tmp 'Public\Get-Brief.ps1') -Raw) | Should -Match "-Type 'Prompt'"
        }
    }
    It 'falls back to fence mode when the probe says no JSON support' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Read-Host { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet'

            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeTrue
            Should -Invoke Invoke-GenAIRestCall -ParameterFilter { $null -eq $Body.response_format }
            (Get-Content (Join-Path $Tmp 'Logs\buildfeature-audit.jsonl') -Raw | ConvertFrom-Json).jsonMode | Should -BeFalse
        }
    }
```

Also update the THREE existing tests in this file: each gains two mocks so they keep testing the fence path deterministically and never invoke the new layers:

```powershell
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Get-GenAIFeatureCritique { @() }
```

(Place both lines next to each test's existing `Mock Invoke-GenAIRestCall`.)

- [ ] **Step 2: Run to verify failure**

Run: `Invoke-Pester -Path ./tests/Public.NewGenAIFeature.Tests.ps1 -Output Detailed`
Expected: 3 new tests fail (no knobs/envelope/audit fields); 3 existing still pass.

- [ ] **Step 3: Implement** in `Public/New-GenAIFeature.ps1`

3a. After the `$FeatureName` normalization block, add mode detection + constants:

```powershell
    # Documented STARK knobs: low temperature for deterministic codegen, generous output cap.
    $buildTemperature = 0.2
    $buildMaxTokens   = 4000
    # Probe once per session whether the gateway honours response_format JSON mode.
    $jsonMode = Test-GenAIJsonModeSupport
    Write-Host ("`n• Designing feature [$FeatureName]..." ) -ForegroundColor DarkGray
    if ($jsonMode) { Write-Host "• JSON mode: on (structured envelope)" -ForegroundColor DarkGray }
    else { Write-Host "• JSON mode: unavailable, using the fence contract" -ForegroundColor DarkGray }
```

(Remove the old duplicate `Write-Host "`n• Designing feature ..."` line that follows today.)

3b. Replace the `$systemPrompt` here-string with mode-dependent assembly. The shared core is the
existing contract text minus its "Return EXACTLY this" section and minus the worked example —
verbatim:

```powershell
    $contractCore = @'
You are a Windows PowerShell 5.1 engineer writing ONE feature for an existing CLI.

You write ONLY the BODY of a function. The CLI supplies the function wrapper, the parameter
block, and the slash-command registration. Do NOT write a function declaration, a param()
block, [CmdletBinding()], or Register-GenAISlashCommand. Write only the statements that go
inside the function.

Contract:
- Your code runs inside a function that already declares:  param([string]$CommandInput)
- $CommandInput is the user's argument string and may be empty. Handle the empty case.
- Show results by writing them (Write-Host, or just emit a string/object). Output is shown.
- Windows PowerShell 5.1 only. No ??, no ?., no ternary operators.
- Use ONLY commands that exist in stock Windows PowerShell 5.1 (or this CLI's documented
  gateway helper). Double-check parameter names - invalid parameters fail validation.
- Do NOT write comment-based help (a <# ... #> block) or function header comments; the CLI adds help.
'@

    $starkCard = @'

Gateway contract (STARK API, OpenAI-compatible):
- POST chat/completions via: Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body <hashtable>
- The ONLY documented body keys are: model, messages, max_tokens, stream, temperature.
  Do not use other keys (e.g. response_format, tools) in generated features.
- messages is an array of @{ role = '...'; content = '...' } hashtables; content is a string.
- Pass a RAW hashtable to -Body; never ConvertTo-Json it.
- Model id: always (Get-GenAIDefaultModel).
- Errors you may see: 400 bad body, 403 model scope, 404 model not enabled, 429 rate limit, 502 upstream.
'@

    if ($jsonMode) {
        $formatContract = @'

Return EXACTLY one JSON object (no markdown, no fences, no other text):
{
  "command": "<one lowercase word>",
  "description": "<one short line>",
  "commandType": "Action" or "Prompt",
  "body": "<the PowerShell function body as a single JSON string>",
  "testHint": "/<command> <example argument>"
}
commandType "Action" = the body runs locally and prints its own output.
commandType "Prompt" = the body RETURNS a prompt string and the CLI sends it to the AI
(use Prompt when the feature's job is to compose a question/analysis for the model).
'@
    } else {
        $formatContract = @'

Return EXACTLY this, and nothing else:
COMMAND: <one lowercase word, the slash-command name>
DESCRIPTION: <one short line>
COMMANDTYPE: Action or Prompt
TESTHINT: /<command> <example argument>

```powershell
<the function body only>
```
COMMANDTYPE Action = the body runs locally and prints its own output.
COMMANDTYPE Prompt = the body RETURNS a prompt string and the CLI sends it to the AI.
'@
    }

    $systemPrompt = $contractCore + $starkCard + $formatContract + $workedExample
```

Where `$contractCore` is the existing first two paragraphs + Contract bullet list (unchanged text, minus the old "Return EXACTLY this" section), and `$workedExample` is the existing worked example reformatted per mode:

```powershell
    if ($jsonMode) {
        $workedExample = @'

Worked example for "ask the AI a one-off question":
{"command":"ask","description":"Ask the AI a one-off question","commandType":"Action","body":"if ([string]::IsNullOrWhiteSpace($CommandInput)) {\n    Write-Host \"Usage: /ask <question>\" -ForegroundColor Yellow\n    return\n}\n$body = @{\n    model    = (Get-GenAIDefaultModel)\n    messages = @( @{ role = 'user'; content = $CommandInput } )\n}\n$response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body $body\nif ($response) {\n    Write-Host $response.choices[0].message.content -ForegroundColor White\n}","testHint":"/ask what is dns"}
'@
    } else {
        $workedExample = @'

Worked example for "ask the AI a one-off question":
COMMAND: ask
DESCRIPTION: Ask the AI a one-off question
COMMANDTYPE: Action
TESTHINT: /ask what is dns

```powershell
if ([string]::IsNullOrWhiteSpace($CommandInput)) {
    Write-Host "Usage: /ask <question>" -ForegroundColor Yellow
    return
}
$body = @{
    model    = (Get-GenAIDefaultModel)
    messages = @( @{ role = 'user'; content = $CommandInput } )
}
$response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body $body
if ($response) {
    Write-Host $response.choices[0].message.content -ForegroundColor White
}
```
'@
    }
```

(Note: the worked example contains a ```` ```powershell ```` fence inside a single-quoted
here-string — that is valid PS 5.1; only the closing `'@` at column 0 matters.)

3c. Add the knobs (and JSON mode) to the build body — replace `$body = @{ model = $Model; messages = $chatHistory }` with:

```powershell
        $body = @{ model = $Model; messages = $chatHistory; temperature = $buildTemperature; max_tokens = $buildMaxTokens }
        if ($jsonMode) { $body.response_format = @{ type = 'json_object' } }
```

3d. Make the retry prompt mode-aware — replace the `$retryPrompt` here-string with:

```powershell
            if ($jsonMode) {
                $retryPrompt = @'
Your previous attempt needs changes:
__ISSUES__

Return EXACTLY one corrected JSON object with the same fields (command, description,
commandType, body, testHint) and no other text. The body must contain ONLY the function
body statements - no function declaration, no param() block, no [CmdletBinding()].
'@
            } else {
                $retryPrompt = @'
Your previous attempt needs changes:
__ISSUES__

Return COMMAND, DESCRIPTION, COMMANDTYPE, TESTHINT, and a single ```powershell block
containing ONLY the function body. Do not include a function declaration, param() block,
[CmdletBinding()], or Register-GenAISlashCommand - the CLI supplies those.
'@
            }
```

3e. Capture the new validator fields next to the existing ones:

```powershell
        $commandType = $v.CommandType
        $testHint    = $v.TestHint
```

(Seed `$commandType = 'Action'` and `$testHint = ''` next to the other audit seeds at the top.)

3f. Extend the audit record (after `warnings = $warnings`):

```powershell
            commandType  = $commandType
            jsonMode     = [bool]$jsonMode
            testHint     = $testHint
```

(The remaining audit fields — `critiqueIssues`, `exampleUsed` — land in Task 10.)

- [ ] **Step 4: Run to verify pass** — all 6 tests in the file green. Also run the full feature-body file (still green).

- [ ] **Step 5: Commit**

```powershell
git add Public/New-GenAIFeature.ps1 tests/Public.NewGenAIFeature.Tests.ps1
git commit -m "feat: buildfeature JSON-mode envelope, STARK card, temperature/max_tokens"
```

---

### Task 10: `New-GenAIFeature` — critique wiring, --example, diff preview, error hints, testHint

**Files:**
- Modify: `Public/New-GenAIFeature.ps1`
- Test: `tests/Public.NewGenAIFeature.Tests.ps1` (append)

- [ ] **Step 1: Write the failing tests** (append)

```powershell
    It 'runs one critique revision then saves, recording critiqueIssues' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            $script:critCalls = 0
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Get-GenAIFeatureCritique { $script:critCalls++; if ($script:critCalls -eq 1) { @('uses a risky pattern') } else { @() } }
            Mock Read-Host { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet'

            $script:critCalls | Should -Be 2          # critique -> one revision -> re-critique
            Should -Invoke Invoke-GenAIRestCall -Times 2 -Exactly   # generation + 1 revision
            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeTrue
        }
    }
    It 'persistent critique issues do not block the save and are audited' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Get-GenAIFeatureCritique { @('still suspicious') }
            Mock Read-Host { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet'

            Test-Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') | Should -BeTrue
            $audit = Get-Content (Join-Path $Tmp 'Logs\buildfeature-audit.jsonl') -Raw | ConvertFrom-Json
            @($audit.critiqueIssues).Count | Should -Be 1
        }
    }
    It 'injects an --example command source into the system prompt' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Read-Host { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }

            New-GenAIFeature -Description 'greet someone --example vet-command'

            # 'Reference implementation' is only appended when the example source actually resolved,
            # so this single match proves the injection happened.
            Should -Invoke Invoke-GenAIRestCall -ParameterFilter {
                $Body.messages[0].content -match 'Reference implementation'
            }
            $audit = Get-Content (Join-Path $Tmp 'Logs\buildfeature-audit.jsonl') -Raw | ConvertFrom-Json
            $audit.exampleUsed | Should -Be 'vet-command'
        }
    }
    It 'shows a diff preview when overwriting an existing feature file' {
        $tmp = $script:tmp
        InModuleScope PowerGenAI -Parameters @{ Tmp = $tmp } {
            param($Tmp)
            Set-Content -Path (Join-Path $Tmp 'Public\Invoke-Greet.ps1') -Value "old content line" -Encoding UTF8
            $f = [string]([char]96) * 3
            $good = "COMMAND: greet`nDESCRIPTION: greet`n`n${f}powershell`nWrite-Host 'hi'`n${f}"
            Mock Get-Module { [pscustomobject]@{ ModuleBase = $Tmp } } -ParameterFilter { $Name -eq 'PowerGenAI' }
            Mock Test-GenAIJsonModeSupport { $false }
            Mock Get-GenAIFeatureCritique { @() }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content $good }
            Mock Read-Host { if ($Prompt -match 'function name') { 'Invoke-Greet' } else { 'y' } }
            Mock Get-GenAIDiffPreview { @('- old content line', '+ new line') }

            New-GenAIFeature -Description 'greet'

            Should -Invoke Get-GenAIDiffPreview -Times 1 -Exactly
        }
    }
```

- [ ] **Step 2: Run to verify failure**

- [ ] **Step 3: Implement** in `Public/New-GenAIFeature.ps1`

3a. `--example` extraction — immediately after the empty-Description guard:

```powershell
    # --- Optional "--example <command>": inject an existing command's source as a reference ---
    $exampleUsed = ''
    $exampleSource = ''
    if ($Description -match '(?i)(^|\s)--example\s+(\S+)') {
        $exampleUsed = $Matches[2].TrimStart('/').ToLower()
        $Description = ($Description -replace '(?i)(^|\s)--example\s+\S+', ' ').Trim()
        if ($script:GenAISlashCommands -and $script:GenAISlashCommands.ContainsKey($exampleUsed)) {
            $fn = Get-GenAIActionFunction -Action $script:GenAISlashCommands[$exampleUsed].Action
            if ($fn) {
                $cmdInfo = Get-Command -Name $fn -ErrorAction SilentlyContinue
                if ($cmdInfo -and $cmdInfo.Definition) {
                    $def = [string]$cmdInfo.Definition
                    if ($def.Length -gt 4096) { $def = $def.Substring(0, 4096) }
                    $exampleSource = $def
                }
            }
        }
        if ([string]::IsNullOrWhiteSpace($exampleSource)) {
            Write-Host ("• Could not resolve --example '" + $exampleUsed + "'; continuing without it.") -ForegroundColor Yellow
        }
    }
```

3b. Append the example to the system prompt (after `$systemPrompt` is assembled in Task 9's code):

```powershell
    if (-not [string]::IsNullOrWhiteSpace($exampleSource)) {
        $systemPrompt += ("`n`nReference implementation (an existing command in this CLI; mimic its patterns):`n" + $exampleSource)
    }
```

3c. Critique wiring — at the top with the other seeds add `$critiqueRounds = 0` and `$lastCritique = @()`. Then INSIDE the while loop, right after the `if ($issues.Count -gt 0) { ... continue }` block (i.e. validation passed), insert:

```powershell
        # --- Advisory critique on the fast model (static review; never blocks) ---
        $lastCritique = @(Get-GenAIFeatureCritique -Code $fullCode)
        if ($lastCritique.Count -gt 0 -and $critiqueRounds -lt 1) {
            $critiqueRounds++
            $attempt--   # critique revisions do not consume generation attempts
            Write-Host ("• Critique found " + $lastCritique.Count + " concern(s). Asking for one revision...") -ForegroundColor Yellow
            $critText = (($lastCritique | ForEach-Object { "- " + $_ }) -join "`n")
            $chatHistory += @{ role = 'user'; content = ("A code reviewer flagged these runtime concerns:`n" + $critText + "`n`nRevise the body to address them. Keep the same output format as before.") }
            continue
        }
```

3d. Show persistent critique notes + diff at the gate — right before the `$confirm = Read-Host` line:

```powershell
        foreach ($ci in $lastCritique) { Write-Host ("• REVIEW  : " + $ci) -ForegroundColor Yellow }
        $targetPreview = Join-Path -Path $publicPath -ChildPath ($FeatureName + '.ps1')
        if (Test-Path -LiteralPath $targetPreview) {
            $oldContent = Get-Content -LiteralPath $targetPreview -Raw
            Write-Host "• Overwrite diff (old - / new +):" -ForegroundColor Yellow
            foreach ($dl in @(Get-GenAIDiffPreview -OldText $oldContent -NewText $fullCode)) {
                $col = 'DarkGray'
                if ($dl.StartsWith('+')) { $col = 'Green' } elseif ($dl.StartsWith('-')) { $col = 'Red' }
                Write-Host ("    " + $dl) -ForegroundColor $col
            }
        }
```

3e. testHint after the save (right after the `• Type /reload to activate it.` line):

```powershell
            if (-not [string]::IsNullOrWhiteSpace($testHint)) {
                Write-Host ("• Try     : " + $testHint + "   (type it yourself - nothing runs automatically)") -ForegroundColor Cyan
            }
```

3f. Error hints in the transport-failure path — replace the catch + failure handling in the gateway call block:

```powershell
        $response = $null
        $gatewayHint = $null
        try {
            $response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Method 'Post' -Body $body
        } catch {
            $response = $null
            $gatewayHint = Get-GenAIGatewayErrorHint -ErrorRecord $_
            Write-Host ("`n• Gateway error: " + $gatewayHint.Hint) -ForegroundColor Red
        }

        if ($null -eq $response -or $null -eq $response.choices) {
            $apiFailures++
            $attempt--
            Write-Host ("• Gateway call failed (transport/proxy), not a code problem. ($apiFailures/$maxApiFailures)") -ForegroundColor Red
            if ($apiFailures -ge $maxApiFailures) {
                Write-Host "• Giving up after repeated gateway failures.`n" -ForegroundColor Red
                break
            }
            $waitSeconds = [Math]::Min(8, 2 * $apiFailures)
            if ($gatewayHint -and $gatewayHint.RetryAfterSeconds -gt 0) { $waitSeconds = $gatewayHint.RetryAfterSeconds }
            Start-Sleep -Seconds $waitSeconds
            continue
        }
```

3g. Extend the audit record with the remaining fields (next to Task 9's additions):

```powershell
            critiqueIssues = @($lastCritique)
            exampleUsed    = $exampleUsed
```

- [ ] **Step 4: Run to verify pass**

Run: `Invoke-Pester -Path ./tests/Public.NewGenAIFeature.Tests.ps1 -Output Detailed`
Expected: all 10 tests green.

- [ ] **Step 5: Commit**

```powershell
git add Public/New-GenAIFeature.ps1 tests/Public.NewGenAIFeature.Tests.ps1
git commit -m "feat: buildfeature critique pass, --example, diff preview, error hints, testHint"
```

---

### Task 11: Docs, encoding sweep, full CI

**Files:**
- Modify: `CLAUDE.md` (architecture bullets)
- Verify: whole suite + lint + encoding

- [ ] **Step 1: Update CLAUDE.md** — in the `Private/` bullet list, append to the helper inventory:

```
`Test-GenAIJsonModeSupport` (cached response_format probe) + `Get-GenAIFastModel` ($env:GENAI_FAST_MODEL)
+ `Get-GenAIFeatureCritique` (advisory fast-model review) + `Get-GenAIGatewayErrorHint` (STARK error
classifier) + `Get-GenAIDiffPreview` (overwrite diff), all serving /buildfeature v2
```

And in the golden-rules/buildfeature section, extend rule 5's description: `/buildfeature` generates via a JSON envelope when the gateway honours `response_format` (probed once, fence fallback), validates statically (command/parameter resolution, STARK body schema, PS7-syntax scan), runs an advisory fast-model critique, and never executes generated code.

- [ ] **Step 2: BOM sweep** (the `•` output lines added to .ps1 files need a BOM):

```powershell
$files = Get-ChildItem -Path "$PWD\Public","$PWD\Private" -Filter *.ps1 -Recurse
foreach ($f in $files) {
  $b = [System.IO.File]::ReadAllBytes($f.FullName)
  $hasBom = ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
  $nonAscii = $false; foreach ($x in $b) { if ($x -gt 127) { $nonAscii = $true; break } }
  if ($nonAscii -and -not $hasBom) { [System.IO.File]::WriteAllBytes($f.FullName, ([byte[]](0xEF,0xBB,0xBF) + $b)); "BOM added: $($f.Name)" }
}
```

- [ ] **Step 3: Full verification**

Run: `./build.ps1 -Task Lint` — expected: `Lint OK (... 0 errors)`.
Run: `./build.ps1 -Task Test` — expected: `All <N> test(s) passed` (163 existing + ~33 new).

If lint flags `PSReviewUnusedParameter` or similar on new code, fix with the established patterns (use the parameter, or a `SuppressMessageAttribute` with justification as in `Get-GenAIRetryPrompt.ps1`).

- [ ] **Step 4: Commit**

```powershell
git add CLAUDE.md Public Private
git commit -m "docs: CLAUDE.md buildfeature v2 helpers + encoding sweep"
```

---

## Plan self-review (done at write time)

- **Spec coverage:** §1 format layer → Tasks 3, 6, 9. §2 validation table → Tasks 7, 8 (+ existing checks retained). §3 model strategy → Tasks 1, 4, 10 (critique wiring, 1-revision bound, attempts not consumed). §4 features → Task 6 (Prompt scaffold), Task 10 (--example), Task 9 (STARK card). §5 UX → Tasks 2, 5, 10 (diff, hints, testHint), audit fields Tasks 9-10. §6 components → one task per new file. Acceptance criteria 1-7 all have test coverage (AC1 Task 9 tests; AC2 Task 9 fallback test + Task 3; AC3 Task 7; AC4 Task 8; AC5 Task 10; AC6 Tasks 9-10 audit asserts; AC7 Task 11).
- **Placeholders:** none — every step has complete code or exact edit anchors. The one intentionally descriptive edit (Task 9 step 3b `$contractCore`/`$workedExample` split) names the exact existing text to carry over and supplies all new text verbatim.
- **Type consistency:** validator output fields `CommandType`/`TestHint` (Task 6) match consumers `$v.CommandType`/`$v.TestHint` (Task 9); helper names and parameter sets match across Tasks 1-5 and their call sites in Tasks 9-10; cache variable `$script:genAIJsonModeSupported` consistent across Tasks 3, 4, and tests.
