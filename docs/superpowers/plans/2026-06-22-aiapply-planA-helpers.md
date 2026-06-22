# AI Apply — Plan A: Apply Helpers

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the `/apply` helper layer — parse the model's JSON change-set (with path safety), gate PowerShell syntax, write the change-set to disk, and append an audit record — all `Private/`, no UI, no gateway.

**Architecture:** Four focused `Private/` functions: `ConvertFrom-GenAIApplyResponse` (JSON → file changes, reject unsafe paths), `Test-GenAIApplyPowerShell` (AST parse gate for `.ps1*`), `Write-GenAIApplyChangeSet` (write files with a defense-in-depth path check), `Add-GenAIApplyAuditRecord` (append-only JSONL). The `/apply` command (Plan B) composes these.

**Tech Stack:** PowerShell 7.6+ (.NET 9), `System.Management.Automation.Language.Parser`, Pester 5.

## Global Constraints

- PowerShell 7.6+ (pwsh) only; modern syntax welcome.
- **Never executes generated code** — these helpers only parse JSON, AST-check, write files, and log.
- Returned paths are constrained to the working dir: reject rooted/absolute paths and any `..` component (at parse time AND again at write time).
- All helpers are `Private/` (ship to IL5). Tests are `tests/` (dev-only). The audit log default is `<ModuleBase>\Logs\apply-audit.jsonl` (runtime data, like `/buildfeature`'s); tests pass an explicit `-Path` under `TestDrive`.
- Functions take explicit inputs; return structured objects; throw clear messages on malformed/unsafe input (except the audit writer, which must never throw).
- Lint each impl `.ps1` → 0 Errors (Warnings OK). UTF-8 (BOM-less; no literal non-ASCII).
- Tests: Pester 5, `InModuleScope PowerGenAI`, `Import-PowerGenAIForTest`. On `TestDrive`; **no gateway, no network, no git.exe, no code execution**.
- One commit per task, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`

## File structure

- `Private/ConvertFrom-GenAIApplyResponse.ps1` — Task 1.
- `Private/Test-GenAIApplyPowerShell.ps1` — Task 2.
- `Private/Write-GenAIApplyChangeSet.ps1` + `Private/Add-GenAIApplyAuditRecord.ps1` — Task 3.

Tests: `tests/Private.ApplyResponse.Tests.ps1`, `tests/Private.ApplyPowerShell.Tests.ps1`, `tests/Private.ApplyWriteAudit.Tests.ps1`.

---

### Task 1: Parse the change-set (`ConvertFrom-GenAIApplyResponse`)

**Files:**
- Create: `Private/ConvertFrom-GenAIApplyResponse.ps1`
- Test: `tests/Private.ApplyResponse.Tests.ps1`

**Interfaces:**
- Consumes: nothing.
- Produces: `ConvertFrom-GenAIApplyResponse -Text <string>` → `object[]` of `@{ Path<string forward-slash>; Content<string> }`. Strips a leading/trailing code fence; parses JSON `{ "files":[ { "path"; "content" } ] }`; throws on malformed JSON, missing `files`, an empty set, a file with no path, or an **unsafe path** (rooted/absolute, or any `..` component).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.ApplyResponse.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertFrom-GenAIApplyResponse' {
    It 'parses a plain JSON change-set' {
        InModuleScope PowerGenAI {
            $json = '{"files":[{"path":"a.txt","content":"hello"},{"path":"sub/b.ps1","content":"Write-Host 1"}]}'
            $cs = @(ConvertFrom-GenAIApplyResponse -Text $json)
            $cs.Count | Should -Be 2
            $cs[0].Path | Should -Be 'a.txt'
            $cs[0].Content | Should -Be 'hello'
            $cs[1].Path | Should -Be 'sub/b.ps1'
        }
    }
    It 'strips a ```json code fence' {
        InModuleScope PowerGenAI {
            $fenced = "``````json`n{""files"":[{""path"":""a.txt"",""content"":""x""}]}`n``````"
            (@(ConvertFrom-GenAIApplyResponse -Text $fenced)[0].Path) | Should -Be 'a.txt'
        }
    }
    It 'normalizes backslash paths to forward slashes' {
        InModuleScope PowerGenAI {
            $json = '{"files":[{"path":"sub\\c.txt","content":"x"}]}'
            (@(ConvertFrom-GenAIApplyResponse -Text $json)[0].Path) | Should -Be 'sub/c.txt'
        }
    }
    It 'throws on malformed JSON' {
        InModuleScope PowerGenAI { { ConvertFrom-GenAIApplyResponse -Text 'not json' } | Should -Throw '*JSON*' }
    }
    It 'rejects a parent-escaping path' {
        InModuleScope PowerGenAI {
            { ConvertFrom-GenAIApplyResponse -Text '{"files":[{"path":"../evil.txt","content":"x"}]}' } | Should -Throw '*Unsafe path*'
        }
    }
    It 'rejects an absolute path' {
        InModuleScope PowerGenAI {
            { ConvertFrom-GenAIApplyResponse -Text '{"files":[{"path":"C:/evil.txt","content":"x"}]}' } | Should -Throw '*Unsafe path*'
        }
    }
    It 'throws when files is missing or empty' {
        InModuleScope PowerGenAI {
            { ConvertFrom-GenAIApplyResponse -Text '{"nope":1}' } | Should -Throw
            { ConvertFrom-GenAIApplyResponse -Text '{"files":[]}' } | Should -Throw
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ApplyResponse.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/ConvertFrom-GenAIApplyResponse.ps1`:

```powershell
function ConvertFrom-GenAIApplyResponse {
    <# .SYNOPSIS Parse a model JSON change-set into @{ Path; Content } file changes (path-safe). #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Text)
    $t = $Text.Trim()
    if ($t -match '(?s)^```[a-zA-Z]*\s*(.*?)\s*```$') { $t = $Matches[1].Trim() }
    try { $obj = $t | ConvertFrom-Json } catch { throw "Apply response is not valid JSON: $($_.Exception.Message)" }
    if (-not $obj.files) { throw "Apply response is missing a 'files' array." }
    $result = [System.Collections.Generic.List[object]]::new()
    foreach ($f in @($obj.files)) {
        $path = [string]$f.path
        if ([string]::IsNullOrWhiteSpace($path)) { throw "Apply response has a file with no path." }
        $norm = ($path -replace '\\', '/').Trim()
        if ([System.IO.Path]::IsPathRooted($norm) -or (@($norm -split '/') -contains '..')) {
            throw "Unsafe path in apply response: '$path'."
        }
        $result.Add([pscustomobject]@{ Path = $norm; Content = [string]$f.content })
    }
    if ($result.Count -eq 0) { throw "Apply response has no files." }
    return $result.ToArray()
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ApplyResponse.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/ConvertFrom-GenAIApplyResponse.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/ConvertFrom-GenAIApplyResponse.ps1 tests/Private.ApplyResponse.Tests.ps1
git commit -m "feat: parse AI apply change-set (path-safe)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: PowerShell syntax gate (`Test-GenAIApplyPowerShell`)

**Files:**
- Create: `Private/Test-GenAIApplyPowerShell.ps1`
- Test: `tests/Private.ApplyPowerShell.Tests.ps1`

**Interfaces:**
- Consumes: nothing.
- Produces: `Test-GenAIApplyPowerShell -Path <string> -Content <string>` → `@{ Ok<bool>; Errors<string[]> }`. For `.ps1/.psm1/.psd1` paths, AST-parse the content and report any parse-error messages (`Ok=$false` when there are errors). Non-PowerShell extensions → `@{ Ok=$true; Errors=@() }` (never parsed).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.ApplyPowerShell.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Test-GenAIApplyPowerShell' {
    It 'accepts valid PowerShell' {
        InModuleScope PowerGenAI {
            $r = Test-GenAIApplyPowerShell -Path 'a.ps1' -Content 'function Foo { param($x) $x + 1 }'
            $r.Ok | Should -BeTrue
            @($r.Errors).Count | Should -Be 0
        }
    }
    It 'rejects broken PowerShell with error messages' {
        InModuleScope PowerGenAI {
            $r = Test-GenAIApplyPowerShell -Path 'a.ps1' -Content 'function Foo { param($x'
            $r.Ok | Should -BeFalse
            @($r.Errors).Count | Should -BeGreaterThan 0
        }
    }
    It 'does not parse non-PowerShell files' {
        InModuleScope PowerGenAI {
            $r = Test-GenAIApplyPowerShell -Path 'notes.txt' -Content 'this is { not ) valid powershell'
            $r.Ok | Should -BeTrue
        }
    }
    It 'also gates .psm1 and .psd1' {
        InModuleScope PowerGenAI {
            (Test-GenAIApplyPowerShell -Path 'm.psm1' -Content 'function {').Ok | Should -BeFalse
            (Test-GenAIApplyPowerShell -Path 'd.psd1' -Content '@{ Name = ').Ok | Should -BeFalse
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ApplyPowerShell.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/Test-GenAIApplyPowerShell.ps1`:

```powershell
function Test-GenAIApplyPowerShell {
    <# .SYNOPSIS AST-parse a .ps1/.psm1/.psd1 change for syntax errors; non-PS files always pass. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path, [AllowEmptyString()][string]$Content = '')
    $ext = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
    if ($ext -notin '.ps1', '.psm1', '.psd1') { return @{ Ok = $true; Errors = @() } }
    $tokens = $null; $perrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($Content, [ref]$tokens, [ref]$perrors)
    if ($perrors -and $perrors.Count -gt 0) {
        return @{ Ok = $false; Errors = @($perrors | ForEach-Object { [string]$_.Message }) }
    }
    return @{ Ok = $true; Errors = @() }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ApplyPowerShell.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Test-GenAIApplyPowerShell.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/Test-GenAIApplyPowerShell.ps1 tests/Private.ApplyPowerShell.Tests.ps1
git commit -m "feat: PowerShell syntax gate for AI apply" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: Write the change-set + audit (`Write-GenAIApplyChangeSet`, `Add-GenAIApplyAuditRecord`)

**Files:**
- Create: `Private/Write-GenAIApplyChangeSet.ps1`
- Create: `Private/Add-GenAIApplyAuditRecord.ps1`
- Test: `tests/Private.ApplyWriteAudit.Tests.ps1`

**Interfaces:**
- Consumes: nothing (operates on inputs).
- Produces:
  - `Write-GenAIApplyChangeSet -WorkingDir <dir> -Changes <object[]>` → `string[]` written paths. Writes each `@{Path;Content}` under the working dir (creating dirs), with a defense-in-depth check that the resolved path stays under the working dir (throws otherwise — does not write that file).
  - `Add-GenAIApplyAuditRecord -Record <hashtable> [-Path <file>]` → `$null`. Appends one compact JSON line to `Path` (default `<ModuleBase>\Logs\apply-audit.jsonl`, dir created lazily). **Never throws** (audit failure must not abort an apply).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.ApplyWriteAudit.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Write-GenAIApplyChangeSet' {
    It 'writes files and creates directories' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $work = Join-Path $TD 'w'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            $changes = @(
                [pscustomobject]@{ Path = 'a.txt'; Content = 'AAA' }
                [pscustomobject]@{ Path = 'sub/b.txt'; Content = 'BBB' }
            )
            $written = @(Write-GenAIApplyChangeSet -WorkingDir $work -Changes $changes)
            $written.Count | Should -Be 2
            [System.IO.File]::ReadAllText((Join-Path $work 'a.txt')) | Should -Be 'AAA'
            [System.IO.File]::ReadAllText((Join-Path $work 'sub\b.txt')) | Should -Be 'BBB'
        }
    }
    It 'refuses to write outside the working dir' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $work = Join-Path $TD 'w2'
            New-Item -ItemType Directory -Path $work -Force | Out-Null
            { Write-GenAIApplyChangeSet -WorkingDir $work -Changes @([pscustomobject]@{ Path = '..\evil.txt'; Content = 'x' }) } | Should -Throw '*outside*'
            (Test-Path -LiteralPath (Join-Path $TD 'evil.txt')) | Should -BeFalse
        }
    }
}

Describe 'Add-GenAIApplyAuditRecord' {
    It 'appends one JSONL line per call' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $log = Join-Path $TD 'audit\apply.jsonl'
            Add-GenAIApplyAuditRecord -Record @{ instruction = 'do x'; decision = 'applied' } -Path $log
            Add-GenAIApplyAuditRecord -Record @{ instruction = 'do y'; decision = 'declined' } -Path $log
            $lines = @(Get-Content -LiteralPath $log)
            $lines.Count | Should -Be 2
            ($lines[0] | ConvertFrom-Json).decision | Should -Be 'applied'
        }
    }
    It 'never throws on a bad path' {
        InModuleScope PowerGenAI {
            { Add-GenAIApplyAuditRecord -Record @{ a = 1 } -Path 'Z:\no\such\drive\x.jsonl' } | Should -Not -Throw
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ApplyWriteAudit.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not recognized.

- [ ] **Step 3: Write the implementations**

Create `Private/Write-GenAIApplyChangeSet.ps1`:

```powershell
function Write-GenAIApplyChangeSet {
    <# .SYNOPSIS Write an apply change-set under the working dir (path-safe); return written paths. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$WorkingDir, [Parameter(Mandatory)][object[]]$Changes)
    $root = ([System.IO.Path]::GetFullPath($WorkingDir)).TrimEnd('\') + '\'
    $written = [System.Collections.Generic.List[string]]::new()
    foreach ($c in $Changes) {
        $abs = [System.IO.Path]::GetFullPath((Join-Path $WorkingDir ([string]$c.Path -replace '/', '\')))
        if (-not $abs.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to write outside the working dir: '$($c.Path)'."
        }
        $dir = Split-Path -Path $abs -Parent
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [System.IO.File]::WriteAllText($abs, [string]$c.Content)
        $written.Add([string]$c.Path)
    }
    return $written.ToArray()
}
```

Create `Private/Add-GenAIApplyAuditRecord.ps1`:

```powershell
function Add-GenAIApplyAuditRecord {
    <# .SYNOPSIS Append one JSON line to the apply audit log; never throws. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][hashtable]$Record, [string]$Path)
    try {
        if ([string]::IsNullOrWhiteSpace($Path)) {
            $moduleBase = Split-Path -Path $PSScriptRoot -Parent
            $Path = Join-Path $moduleBase 'Logs\apply-audit.jsonl'
        }
        $dir = Split-Path -Path $Path -Parent
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Add-Content -Path $Path -Value ($Record | ConvertTo-Json -Depth 6 -Compress) -Encoding utf8
    } catch {
        # Audit must never abort an apply.
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ApplyWriteAudit.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Verify module load + full suite**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; `$r = Invoke-Pester -Path ./tests -Output None -PassThru; 'PASSED=' + `$r.PassedCount + ' FAILED=' + `$r.FailedCount"` → `FAILED=0`.

- [ ] **Step 6: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Write-GenAIApplyChangeSet.ps1,./Private/Add-GenAIApplyAuditRecord.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors (lint each file separately if the comma-list errors).

```
git add Private/Write-GenAIApplyChangeSet.ps1 Private/Add-GenAIApplyAuditRecord.ps1 tests/Private.ApplyWriteAudit.Tests.ps1
git commit -m "feat: write AI apply change-set + append-only audit" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Notes for the implementer

- **No code execution, no gateway, no git, no network** in these helpers or their tests — pure parse/validate/write/log on `TestDrive`.
- Path safety is enforced twice: `ConvertFrom-GenAIApplyResponse` rejects unsafe paths at parse time, and `Write-GenAIApplyChangeSet` re-checks the resolved path at write time (defense in depth).
- `Add-GenAIApplyAuditRecord` must swallow all errors (an audit failure must not abort an apply); tests pass an explicit `-Path` under `TestDrive` so nothing writes to the module's real `Logs\`.
- `[System.IO.File]::WriteAllText` writes UTF-8 without a BOM on .NET — correct for this module.
- Do not touch files other than those named per task.
