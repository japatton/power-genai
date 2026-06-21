# /screenshot Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a `/screenshot [path|clip]` command that captures the primary monitor to a PNG (mirroring `/export`'s save logic) or copies it to the clipboard.

**Architecture:** A pure path-resolver (`Get-GenAIScreenshotTarget`) decides File-vs-Clip and the destination path; two CI-untested GDI/clipboard glue helpers do the actual capture; a public orchestrator (`Save-GenAIScreenshot`) wires them together, handles directory creation + error reporting, and self-registers the slash command.

**Tech Stack:** PowerShell 7.6+, `System.Drawing` + `System.Windows.Forms` (Windows), Pester 5.

## Global Constraints

- PowerShell 7.6+ (pwsh) only; modern syntax (`??`, `?.`, ternary) welcome.
- Tests NEVER hit the network or the real host: glue helpers are mocked; no real screen grab ever runs in a test.
- Pester 5; reach module-private functions and inject mocks with `InModuleScope PowerGenAI`. Tests import via `Import-PowerGenAIForTest` from `tests/_helpers/TestHelpers.psm1`.
- Each `Public\*.ps1` self-registers its slash command via `Register-GenAISlashCommand` at the bottom of the file.
- Lint each modified impl `.ps1` with PSScriptAnalyzer → 0 Errors (Warnings OK).
- File encoding UTF-8 (BOM-less is fine).
- Capture area is the **primary monitor only** (`[System.Windows.Forms.Screen]::PrimaryScreen.Bounds`). No multi-monitor.
- Save target mirrors `/export`: default into `$script:genAISessionWorkingDir` if set, else `%APPDATA%\PowerGenAI\screenshots`; relative paths join under the session dir; rooted paths used as-is; `clip` copies the image to the clipboard.
- Output via `Write-Host` with leading/trailing blank lines, matching `Export-GenAIConversation` (the TUI recovers colored command output via its InformationRecord path). Green for success, red for failure. Never throw out of the orchestrator.
- Each task: one commit, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`
- IL5 deploy boundary: the impl files live in `Public/` and `Private/` (ship); `tests/` and `docs/` are dev-only.

---

### Task 1: Pure path resolver `Get-GenAIScreenshotTarget`

**Files:**
- Create: `Private/Get-GenAIScreenshotTarget.ps1`
- Test: `tests/Private.ScreenshotTarget.Tests.ps1`

**Interfaces:**
- Consumes: nothing (pure; reads `$env:APPDATA` only for the no-session fallback).
- Produces: `Get-GenAIScreenshotTarget -Arg <string> -SessionDir <string> -Timestamp <string>` → a hashtable `@{ Mode = 'File' | 'Clip'; Path = <string|null> }`. Task 2 consumes this exact shape.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.ScreenshotTarget.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIScreenshotTarget' {
    It "routes 'clip' to Clip mode with no path" {
        InModuleScope PowerGenAI {
            $r = Get-GenAIScreenshotTarget -Arg 'clip' -SessionDir 'C:\sess' -Timestamp '20260621-120000'
            $r.Mode | Should -Be 'Clip'
            $r.Path | Should -BeNullOrEmpty
        }
    }
    It "matches 'clip' case-insensitively" {
        InModuleScope PowerGenAI {
            (Get-GenAIScreenshotTarget -Arg 'CLIP' -SessionDir 'C:\sess' -Timestamp '20260621-120000').Mode | Should -Be 'Clip'
        }
    }
    It 'empty arg with a session dir builds shot-<ts>.png under the session dir' {
        InModuleScope PowerGenAI {
            $r = Get-GenAIScreenshotTarget -Arg '' -SessionDir 'C:\sess' -Timestamp '20260621-120000'
            $r.Mode | Should -Be 'File'
            $r.Path | Should -Be (Join-Path 'C:\sess' 'shot-20260621-120000.png')
        }
    }
    It 'empty arg with no session dir falls back to %APPDATA%\PowerGenAI\screenshots' {
        InModuleScope PowerGenAI {
            $r = Get-GenAIScreenshotTarget -Arg '' -SessionDir '' -Timestamp '20260621-120000'
            $expected = Join-Path (Join-Path $env:APPDATA 'PowerGenAI\screenshots') 'shot-20260621-120000.png'
            $r.Mode | Should -Be 'File'
            $r.Path | Should -Be $expected
        }
    }
    It 'relative path with a session dir joins under the session dir' {
        InModuleScope PowerGenAI {
            $r = Get-GenAIScreenshotTarget -Arg 'pics\a.png' -SessionDir 'C:\sess' -Timestamp '20260621-120000'
            $r.Mode | Should -Be 'File'
            $r.Path | Should -Be (Join-Path 'C:\sess' 'pics\a.png')
        }
    }
    It 'rooted path is used as-is even with a session dir' {
        InModuleScope PowerGenAI {
            (Get-GenAIScreenshotTarget -Arg 'C:\out\a.png' -SessionDir 'C:\sess' -Timestamp '20260621-120000').Path | Should -Be 'C:\out\a.png'
        }
    }
    It 'relative path with no session dir is used as-is' {
        InModuleScope PowerGenAI {
            (Get-GenAIScreenshotTarget -Arg 'a.png' -SessionDir '' -Timestamp '20260621-120000').Path | Should -Be 'a.png'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ScreenshotTarget.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Get-GenAIScreenshotTarget` is not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/Get-GenAIScreenshotTarget.ps1`:

```powershell
function Get-GenAIScreenshotTarget {
    <#
    .SYNOPSIS
        Resolves where a /screenshot goes from the raw argument (pure; no capture, no IO writes).
    .DESCRIPTION
        Mirrors the path logic of Export-GenAIConversation. Returns a hashtable describing the
        destination: Mode 'Clip' (copy image to clipboard) or 'File' with a resolved Path.
        'clip' (case-insensitive) -> Clip. Empty arg -> shot-<Timestamp>.png under the session dir
        (or %APPDATA%\PowerGenAI\screenshots when no session). A relative path joins under the
        session dir when one is set; a rooted path (or relative with no session) is used as-is.
    .PARAMETER Arg
        The trimmed, de-quoted command argument ('', a path, or 'clip').
    .PARAMETER SessionDir
        The active session working directory, or '' / $null when none.
    .PARAMETER Timestamp
        Timestamp string for the default filename (e.g. 'yyyyMMdd-HHmmss').
    .NOTES
        PowerShell 7.6+. Private helper for /screenshot.
    #>
    [CmdletBinding()]
    param(
        [string]$Arg,
        [string]$SessionDir,
        [Parameter(Mandatory)][string]$Timestamp
    )

    if ($Arg -and $Arg.Trim() -eq 'clip') {
        return @{ Mode = 'Clip'; Path = $null }
    }

    if ([string]::IsNullOrWhiteSpace($Arg)) {
        $baseDir = if (-not [string]::IsNullOrWhiteSpace($SessionDir)) {
            $SessionDir
        } else {
            Join-Path $env:APPDATA 'PowerGenAI\screenshots'
        }
        return @{ Mode = 'File'; Path = (Join-Path $baseDir "shot-$Timestamp.png") }
    }

    if (-not [System.IO.Path]::IsPathRooted($Arg) -and -not [string]::IsNullOrWhiteSpace($SessionDir)) {
        return @{ Mode = 'File'; Path = (Join-Path $SessionDir $Arg) }
    }

    return @{ Mode = 'File'; Path = $Arg }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ScreenshotTarget.Tests.ps1 -Output Detailed"`
Expected: PASS (7 tests).

- [ ] **Step 5: Lint**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAIScreenshotTarget.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: 0 Errors.

- [ ] **Step 6: Commit**

```bash
git add Private/Get-GenAIScreenshotTarget.ps1 tests/Private.ScreenshotTarget.Tests.ps1
git commit -m "feat: pure screenshot path resolver (Get-GenAIScreenshotTarget)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```
Verify `git show --stat HEAD` lists both files.

---

### Task 2: Capture glue + `/screenshot` orchestrator

**Files:**
- Create: `Private/Save-GenAIScreenBitmap.ps1`
- Create: `Private/Copy-GenAIScreenToClipboard.ps1`
- Create: `Public/Save-GenAIScreenshot.ps1`
- Test: `tests/Public.Screenshot.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIScreenshotTarget -Arg <string> -SessionDir <string> -Timestamp <string>` → `@{ Mode; Path }` (Task 1). Reads `$script:genAISessionWorkingDir`.
- Produces: `Save-GenAIScreenshot -CommandInput <string>`; private `Save-GenAIScreenBitmap -Path <string>` and `Copy-GenAIScreenToClipboard` (both throw on failure, caught by the orchestrator). Registered slash command `screenshot` (Action).

- [ ] **Step 1: Write the failing test**

Create `tests/Public.Screenshot.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Save-GenAIScreenshot (/screenshot)' {
    BeforeEach { InModuleScope PowerGenAI { $script:genAISessionWorkingDir = $null } }

    It 'is registered as /screenshot' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('screenshot') | Should -BeTrue }
    }

    It 'clip mode copies to the clipboard and writes no file' {
        InModuleScope PowerGenAI {
            Mock Copy-GenAIScreenToClipboard { }
            Mock Save-GenAIScreenBitmap { }
            Mock Write-Host { }
            Save-GenAIScreenshot -CommandInput 'clip'
            Should -Invoke Copy-GenAIScreenToClipboard -Times 1 -Exactly
            Should -Invoke Save-GenAIScreenBitmap -Times 0 -Exactly
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'copied to the clipboard' }
        }
    }

    It 'file mode captures to the resolved path and creates the parent dir' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $dest = Join-Path $TD 'sub\shot.png'
            Mock Save-GenAIScreenBitmap { }
            Mock Write-Host { }
            Save-GenAIScreenshot -CommandInput $dest
            Should -Invoke Save-GenAIScreenBitmap -Times 1 -Exactly -ParameterFilter { $Path -eq $dest }
            (Test-Path -LiteralPath (Split-Path $dest -Parent)) | Should -BeTrue
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Screenshot saved to' }
        }
    }

    It 'reports failure (red line, no success) when capture throws' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $dest = Join-Path $TD 'shot.png'
            Mock Save-GenAIScreenBitmap { throw 'gdi boom' }
            Mock Write-Host { }
            Save-GenAIScreenshot -CommandInput $dest
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Screenshot failed' }
            Should -Invoke Write-Host -Times 0 -Exactly -ParameterFilter { $Object -match 'Screenshot saved to' }
        }
    }

    It 'defaults to the session working dir when no arg is given' {
        InModuleScope PowerGenAI {
            $dir = (Get-Item $TestDrive).FullName
            $script:genAISessionWorkingDir = $dir
            Mock Save-GenAIScreenBitmap { }
            Mock Write-Host { }
            Save-GenAIScreenshot -CommandInput ''
            Should -Invoke Save-GenAIScreenBitmap -Times 1 -Exactly -ParameterFilter { $Path -like (Join-Path $dir 'shot-*.png') }
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Screenshot.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Save-GenAIScreenshot` / the slash command do not exist.

- [ ] **Step 3: Write the capture glue (file)**

Create `Private/Save-GenAIScreenBitmap.ps1`:

```powershell
function Save-GenAIScreenBitmap {
    <#
    .SYNOPSIS
        Captures the primary monitor to a PNG file (CI-untested GUI glue for /screenshot).
    .DESCRIPTION
        Uses System.Drawing + System.Windows.Forms (Windows). Throws on failure; the /screenshot
        orchestrator catches and reports. Intentionally untested, like Convert-PDFtoMD.
    .PARAMETER Path
        Destination PNG path. The caller ensures the parent directory exists.
    .NOTES
        PowerShell 7.6+ on Windows.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    Add-Type -AssemblyName System.Drawing
    Add-Type -AssemblyName System.Windows.Forms

    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = [System.Drawing.Bitmap]::new($bounds.Width, $bounds.Height)
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $g.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
        } finally {
            $g.Dispose()
        }
        $bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $bmp.Dispose()
    }
}
```

- [ ] **Step 4: Write the capture glue (clipboard)**

Create `Private/Copy-GenAIScreenToClipboard.ps1`:

```powershell
function Copy-GenAIScreenToClipboard {
    <#
    .SYNOPSIS
        Captures the primary monitor and puts the image on the clipboard (CI-untested GUI glue).
    .DESCRIPTION
        [System.Windows.Forms.Clipboard]::SetImage requires an STA thread; pwsh runs MTA, so the
        SetImage call runs in a short-lived STA runspace. Throws on failure; the /screenshot
        orchestrator catches and reports. Intentionally untested, like Convert-PDFtoMD.
    .NOTES
        PowerShell 7.6+ on Windows.
    #>
    [CmdletBinding()]
    param()

    Add-Type -AssemblyName System.Drawing
    Add-Type -AssemblyName System.Windows.Forms

    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = [System.Drawing.Bitmap]::new($bounds.Width, $bounds.Height)
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $g.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
        } finally {
            $g.Dispose()
        }

        $rs = [runspacefactory]::CreateRunspace()
        $rs.ApartmentState = 'STA'
        $rs.ThreadOptions = 'ReuseThread'
        $rs.Open()
        try {
            $ps = [powershell]::Create()
            try {
                $ps.Runspace = $rs
                [void]$ps.AddScript({
                    param($Image)
                    Add-Type -AssemblyName System.Windows.Forms
                    [System.Windows.Forms.Clipboard]::SetImage($Image)
                }).AddArgument($bmp)
                $ps.Invoke()
                if ($ps.HadErrors) { throw $ps.Streams.Error[0].Exception }
            } finally {
                $ps.Dispose()
            }
        } finally {
            $rs.Close()
        }
    } finally {
        $bmp.Dispose()
    }
}
```

- [ ] **Step 5: Write the orchestrator + slash registration**

Create `Public/Save-GenAIScreenshot.ps1`:

```powershell
function Save-GenAIScreenshot {
    <#
    .SYNOPSIS
        Captures the primary monitor to a PNG, or to the clipboard (the /screenshot command).
    .DESCRIPTION
        Bare: writes shot-<timestamp>.png into the active session's working dir (or
        %APPDATA%\PowerGenAI\screenshots when no session) and prints the path. With a path:
        writes there (relative paths resolve under the session dir). 'clip': copies the image to
        the clipboard. Windows-only; failures report a single red line and never throw.
    .PARAMETER CommandInput
        Output path, 'clip', or empty for the default screenshots folder.
    .EXAMPLE
        /screenshot
    .EXAMPLE
        /screenshot C:\reports\evidence.png
    .EXAMPLE
        /screenshot clip
    .NOTES
        PowerShell 7.6+ on Windows. Registered as /screenshot.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $arg = ([string]$CommandInput).Trim().Trim('"')
    $sessionDir = [string]$script:genAISessionWorkingDir
    $ts = Get-Date -Format 'yyyyMMdd-HHmmss'
    $target = Get-GenAIScreenshotTarget -Arg $arg -SessionDir $sessionDir -Timestamp $ts

    if ($target.Mode -eq 'Clip') {
        try {
            Copy-GenAIScreenToClipboard
            Write-Host "`n* Screenshot copied to the clipboard.`n" -ForegroundColor Green
        } catch {
            Write-Host "`n* Screenshot failed: $_`n" -ForegroundColor Red
        }
        return
    }

    try {
        $dir = Split-Path -Path $target.Path -Parent
        if ($dir -and -not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        Save-GenAIScreenBitmap -Path $target.Path
        Write-Host "`n* Screenshot saved to $($target.Path)`n" -ForegroundColor Green
    } catch {
        Write-Host "`n* Screenshot failed: $_`n" -ForegroundColor Red
    }
}

Register-GenAISlashCommand -Name 'screenshot' -Description 'Capture the primary screen to PNG (/screenshot [path|clip])' -Type 'Action' -Action {
    param($CommandInput)
    Save-GenAIScreenshot -CommandInput $CommandInput
}
```

- [ ] **Step 6: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Screenshot.Tests.ps1 -Output Detailed"`
Expected: PASS (5 tests).

- [ ] **Step 7: Verify module load + run the full suite**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"`
Expected: `ok`.

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; `$r = Invoke-Pester -Path ./tests -Output None -PassThru; 'PASSED=' + `$r.PassedCount + ' FAILED=' + `$r.FailedCount"`
Expected: `FAILED=0`.

- [ ] **Step 8: Lint**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Public/Save-GenAIScreenshot.ps1,./Private/Save-GenAIScreenBitmap.ps1,./Private/Copy-GenAIScreenToClipboard.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: 0 Errors.

- [ ] **Step 9: Commit**

```bash
git add Private/Save-GenAIScreenBitmap.ps1 Private/Copy-GenAIScreenToClipboard.ps1 Public/Save-GenAIScreenshot.ps1 tests/Public.Screenshot.Tests.ps1
git commit -m "feat: /screenshot captures the primary monitor to PNG or clipboard" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```
Verify `git show --stat HEAD` lists all four files.

---

## Notes for the implementer

- Do NOT call the real capture glue in any test — mock `Save-GenAIScreenBitmap` and `Copy-GenAIScreenToClipboard` inside `InModuleScope`. A test that grabs the actual screen violates the "never hit the real host" rule.
- `Write-Host` is the deliberate output channel (matches `/export`); do not switch to `Write-Output`/`Write-Information`.
- `New-GenAIFeature`-style JSON envelopes, providers, and models are irrelevant here — this command does no AI call.
- PSScriptAnalyzer may warn that `Save-GenAIScreenshot` is an approved verb but lacks `ShouldProcess`; that is a Warning, not an Error, and the build only fails on Errors. Do not add `-WhatIf`/`-Confirm` plumbing — it does not fit a slash command.
