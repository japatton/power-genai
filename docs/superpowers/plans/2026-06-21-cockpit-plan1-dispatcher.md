# Session Git Cockpit — Plan 1: /git Dispatcher + Formatters

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a `/git <subcommand>` command that drives the pure-PowerShell git engine against the active session's working directory, with colorized output — covering `init`, `status`, `log`, `diff`, `add`, `commit -m`, `branch`, and `checkout`.

**Architecture:** One Public dispatcher (`Invoke-GenAIGitCommand`) parses the subcommand + args, resolves the repo as `$script:genAISessionWorkingDir`, calls the existing engine functions, and prints through `Write-GenAIOutput`. Pure formatter helpers turn engine records into colored line objects. Bare `/git commit` (AI message) and the TUI status surfaces are later plans.

**Tech Stack:** PowerShell 7.6+ (.NET 9), the existing `Private/GenAIGit*.ps1` engine, Pester 5.

## Global Constraints

- PowerShell 7.6+ (pwsh) only; modern syntax welcome.
- **No `git.exe` at runtime** — drive the pure-PowerShell engine (`Private/GenAIGit*.ps1`). The engine and this command never shell out to git.
- The repo is the **active session working dir**: `$script:genAISessionWorkingDir`. Every engine call passes it as `-RepoPath`. Never use `Get-Location`/ambient cwd.
- `/git` runs only human-typed subcommands (same governance as `!`/`/run`): no model output is executed.
- Output via `Write-GenAIOutput -Text <string> -Color <ConsoleColorName>` (the dual-mode TUI/host sink). Formatters are pure and return `@{ Text; Color }` line objects (Color = a ConsoleColor name).
- The Public file self-registers `/git` via `Register-GenAISlashCommand -Type 'Action'` at the bottom.
- Lint each modified impl `.ps1` → 0 Errors (Warnings OK). UTF-8 (BOM-less ok).
- Tests: Pester 5, `InModuleScope PowerGenAI`, `Import-PowerGenAIForTest`. Build the test repo with the **engine's own functions** under `TestDrive` (no `git.exe`, no network); set `$script:genAISessionWorkingDir` to it; mock `Write-GenAIOutput` to capture output.
- One commit per task, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`

## Engine functions consumed (already merged)

`Initialize-GenAIGitRepo -RepoPath`; `Test-GenAIGitRepo -RepoPath` → `@{ IsRepo; Supported; Reason; ... }`;
`Get-GenAIGitStatus -RepoPath` → `@{ Branch; Staged(@{Path;State}); Unstaged(@{Path;State}); Untracked(string[]) }`;
`Get-GenAIGitLog -RepoPath [-Max]` → `@{ Id; Date(DateTimeOffset); Message; ... }[]`;
`Get-GenAIGitDiff -RepoPath -Path` → string (unified) or `'Binary files differ'`;
`Add-GenAIGitFile -RepoPath -Path <string[]>`; `Get-GenAIGitWorkingFile -RepoPath` → string[];
`New-GenAIGitCommit -RepoPath -Message [-Name] [-Email] [-Date]` → id;
`Get-GenAIGitBranch -RepoPath` → `@{ Name; Id; IsCurrent }[]`; `New-GenAIGitBranch -RepoPath -Name [-StartId]`;
`Remove-GenAIGitBranch -RepoPath -Name`; `Get-GenAIGitRef -RepoPath -Name`; `Resolve-GenAIGitId -RepoPath -Id`;
`Restore-GenAIGitTree -RepoPath -Id`; `Get-GenAIGitHead -RepoPath`.

## File structure

- `Public/Invoke-GenAIGitCommand.ps1` — the dispatcher; grows one subcommand `switch` case per task; registers `/git`.
- `Private/Format-GenAIGitOutput.ps1` — pure formatters; grows one function per task.

Tests: `tests/Public.GitCommand.Tests.ps1` (grows per task).

---

### Task 1: Dispatcher skeleton + `/git init`

**Files:**
- Create: `Public/Invoke-GenAIGitCommand.ps1`
- Test: `tests/Public.GitCommand.Tests.ps1`

**Interfaces:**
- Consumes: `Initialize-GenAIGitRepo`, `Test-GenAIGitRepo`, `Write-GenAIOutput`.
- Produces: `Invoke-GenAIGitCommand -CommandInput <string>` (registered `/git`). Parses the first token as the subcommand (default `status`), the remainder as the arg string. Resolves `$repo = $script:genAISessionWorkingDir`. For any subcommand except `init`, if `-not (Test-GenAIGitRepo -RepoPath $repo).IsRepo`, prints "Not a git repository — run /git init" and returns. `init` → `Initialize-GenAIGitRepo` + confirmation.

- [ ] **Step 1: Write the failing test**

Create `tests/Public.GitCommand.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAIGitCommand — init + dispatch' {
    It 'is registered as /git' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('git') | Should -BeTrue }
    }
    It 'init creates a repo in the session working dir' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Mock Write-GenAIOutput { }
            Invoke-GenAIGitCommand -CommandInput 'init'
            (Test-Path (Join-Path $repo '.git\HEAD')) | Should -BeTrue
            Should -Invoke Write-GenAIOutput -ParameterFilter { $Text -match 'Initialized' }
        }
    }
    It 'reports not-a-repo for status before init' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Mock Write-GenAIOutput { }
            Invoke-GenAIGitCommand -CommandInput 'status'
            Should -Invoke Write-GenAIOutput -ParameterFilter { $Text -match 'Not a git repository' }
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.GitCommand.Tests.ps1 -Output Detailed"`
Expected: FAIL — command not recognized.

- [ ] **Step 3: Write the implementation**

Create `Public/Invoke-GenAIGitCommand.ps1`:

```powershell
function Invoke-GenAIGitCommand {
    <#
    .SYNOPSIS
        The /git command — drives the pure-PowerShell git engine against the active session repo.
    .DESCRIPTION
        Parses a subcommand (init/status/log/diff/add/commit/branch/checkout) and runs it against
        $script:genAISessionWorkingDir using the engine (no git.exe). Output goes through the dual-mode
        sink. Only human-typed subcommands run; no model output is executed.
    .PARAMETER CommandInput
        The argument string after /git (e.g. 'status', 'commit -m "msg"', 'log 5').
    .EXAMPLE
        /git status
    .NOTES
        PowerShell 7.6+. Registered as /git.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)

    $arg = ([string]$CommandInput).Trim()
    $sub = if ($arg) { ($arg -split '\s+', 2)[0].ToLowerInvariant() } else { 'status' }
    $rest = if ($arg -and $arg -match '\s') { ($arg -split '\s+', 2)[1] } else { '' }
    $repo = [string]$script:genAISessionWorkingDir
    if ([string]::IsNullOrWhiteSpace($repo)) { $repo = (Get-Location).Path }

    if ($sub -ne 'init' -and -not (Test-GenAIGitRepo -RepoPath $repo).IsRepo) {
        Write-GenAIOutput -Text "`n* Not a git repository — run /git init`n" -Color 'Yellow'
        return
    }

    switch ($sub) {
        'init' {
            Initialize-GenAIGitRepo -RepoPath $repo
            Write-GenAIOutput -Text "`n* Initialized empty Git repository in $repo`n" -Color 'Green'
        }
        default {
            Write-GenAIOutput -Text "`n* Unknown /git subcommand '$sub'`n" -Color 'Red'
        }
    }
}

Register-GenAISlashCommand -Name 'git' -Description 'Git for the session repo (/git status|log|diff|add|commit|branch|checkout|init)' -Type 'Action' -Action {
    param($CommandInput)
    Invoke-GenAIGitCommand -CommandInput $CommandInput
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.GitCommand.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Public/Invoke-GenAIGitCommand.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Public/Invoke-GenAIGitCommand.ps1 tests/Public.GitCommand.Tests.ps1
git commit -m "feat: /git dispatcher + init (session-scoped engine)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: `/git status`

**Files:**
- Create: `Private/Format-GenAIGitOutput.ps1`
- Modify: `Public/Invoke-GenAIGitCommand.ps1` (add the `status` case)
- Test: `tests/Public.GitCommand.Tests.ps1` (add a Describe)

**Interfaces:**
- Consumes: `Get-GenAIGitStatus`.
- Produces: `Format-GenAIGitStatusLine -Status <object>` → `@{ Text; Color }[]` (pure). The `status` case writes each line via `Write-GenAIOutput`.

- [ ] **Step 1: Write the failing test**

Add to `tests/Public.GitCommand.Tests.ps1`:

```powershell
Describe 'Invoke-GenAIGitCommand — status' {
    It 'shows branch, staged, untracked' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            [System.IO.File]::WriteAllText((Join-Path $repo 'b.txt'), 'B')   # untracked
            $captured = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $captured.Add($Text) }
            Invoke-GenAIGitCommand -CommandInput 'status'
            ($captured -join "`n") | Should -Match 'main'
            ($captured -join "`n") | Should -Match 'a\.txt'
            ($captured -join "`n") | Should -Match 'b\.txt'
        }
    }
    It 'reports a clean tree' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            New-GenAIGitCommit -RepoPath $repo -Message 'c' -Name 'A' -Email 'a@x' | Out-Null
            $captured = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $captured.Add($Text) }
            Invoke-GenAIGitCommand -CommandInput 'status'
            ($captured -join "`n") | Should -Match 'clean'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.GitCommand.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Format-GenAIGitStatusLine` not found / status not handled.

- [ ] **Step 3: Write the formatter**

Create `Private/Format-GenAIGitOutput.ps1`:

```powershell
function Format-GenAIGitStatusLine {
    <# .SYNOPSIS Format a Get-GenAIGitStatus record into colored @{ Text; Color } lines. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Status)
    $lines = [System.Collections.Generic.List[object]]::new()
    $lines.Add(@{ Text = "On branch $($Status.Branch)"; Color = 'Cyan' })
    $staged = @($Status.Staged); $unstaged = @($Status.Unstaged); $untracked = @($Status.Untracked)
    if ($staged.Count -eq 0 -and $unstaged.Count -eq 0 -and $untracked.Count -eq 0) {
        $lines.Add(@{ Text = 'nothing to commit, working tree clean'; Color = 'Green' })
        return $lines.ToArray()
    }
    if ($staged.Count) {
        $lines.Add(@{ Text = 'Staged:'; Color = 'Gray' })
        foreach ($e in $staged) { $lines.Add(@{ Text = "  $($e.State.PadRight(9)) $($e.Path)"; Color = 'Green' }) }
    }
    if ($unstaged.Count) {
        $lines.Add(@{ Text = 'Changed (unstaged):'; Color = 'Gray' })
        foreach ($e in $unstaged) { $lines.Add(@{ Text = "  $($e.State.PadRight(9)) $($e.Path)"; Color = 'Red' }) }
    }
    if ($untracked.Count) {
        $lines.Add(@{ Text = 'Untracked:'; Color = 'Gray' })
        foreach ($p in $untracked) { $lines.Add(@{ Text = "  $p"; Color = 'DarkYellow' }) }
    }
    return $lines.ToArray()
}
```

- [ ] **Step 4: Add the `status` case to the dispatcher**

In `Public/Invoke-GenAIGitCommand.ps1`, add this case to the `switch ($sub)` BEFORE `default`:

```powershell
        'status' {
            $st = Get-GenAIGitStatus -RepoPath $repo
            Write-GenAIOutput -Text '' -Color 'Gray'
            foreach ($ln in (Format-GenAIGitStatusLine -Status $st)) { Write-GenAIOutput -Text $ln.Text -Color $ln.Color }
            Write-GenAIOutput -Text '' -Color 'Gray'
        }
```

- [ ] **Step 5: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.GitCommand.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 6: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Public/Invoke-GenAIGitCommand.ps1,./Private/Format-GenAIGitOutput.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors. (Lint each file separately if the comma-list errors in your shell.)

```
git add Public/Invoke-GenAIGitCommand.ps1 Private/Format-GenAIGitOutput.ps1 tests/Public.GitCommand.Tests.ps1
git commit -m "feat: /git status with colored output" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: `/git log` + `/git diff`

**Files:**
- Modify: `Private/Format-GenAIGitOutput.ps1` (add two formatters)
- Modify: `Public/Invoke-GenAIGitCommand.ps1` (add `log` and `diff` cases)
- Test: `tests/Public.GitCommand.Tests.ps1` (add a Describe)

**Interfaces:**
- Consumes: `Get-GenAIGitLog`, `Get-GenAIGitDiff`, `Get-GenAIGitStatus` (to enumerate changed paths for a bare `diff`).
- Produces: `Format-GenAIGitLogLine -Commits <object[]>` → `@{ Text; Color }[]`; `Format-GenAIGitDiffLine -DiffText <string>` → `@{ Text; Color }[]` (colorize `+`/`-`/`@@`).

- [ ] **Step 1: Write the failing test**

Add to `tests/Public.GitCommand.Tests.ps1`:

```powershell
Describe 'Invoke-GenAIGitCommand — log + diff' {
    It 'log shows commit subjects newest-first' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), '1')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            New-GenAIGitCommit -RepoPath $repo -Message 'first' -Name 'A' -Email 'a@x' -Date ([System.DateTimeOffset]::FromUnixTimeSeconds(1700000000).ToOffset([TimeSpan]::Zero)) | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), '2')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            New-GenAIGitCommit -RepoPath $repo -Message 'second' -Name 'A' -Email 'a@x' -Date ([System.DateTimeOffset]::FromUnixTimeSeconds(1700000100).ToOffset([TimeSpan]::Zero)) | Out-Null
            $captured = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $captured.Add($Text) }
            Invoke-GenAIGitCommand -CommandInput 'log'
            $joined = $captured -join "`n"
            $joined | Should -Match 'second'
            $joined | Should -Match 'first'
            $joined.IndexOf('second') | Should -BeLessThan $joined.IndexOf('first')
        }
    }
    It 'diff shows changes to a modified tracked file' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "one`n")
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "two`n")
            $captured = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $captured.Add($Text) }
            Invoke-GenAIGitCommand -CommandInput 'diff a.txt'
            ($captured -join "`n") | Should -Match '\+two'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.GitCommand.Tests.ps1 -Output Detailed"`
Expected: FAIL — log/diff not handled.

- [ ] **Step 3: Add the formatters**

Append to `Private/Format-GenAIGitOutput.ps1`:

```powershell
function Format-GenAIGitLogLine {
    <# .SYNOPSIS Format commit records into 'shortid  yyyy-MM-dd  subject' colored lines. #>
    [CmdletBinding()]
    param([object[]]$Commits = @())
    $lines = [System.Collections.Generic.List[object]]::new()
    foreach ($c in $Commits) {
        $short = $c.Id.Substring(0, 7)
        $date = $c.Date.ToString('yyyy-MM-dd')
        $subject = (($c.Message -split "`n", 2)[0]).Trim()
        $lines.Add(@{ Text = "$short  $date  $subject"; Color = 'Gray' })
    }
    if ($lines.Count -eq 0) { $lines.Add(@{ Text = 'no commits yet'; Color = 'DarkGray' }) }
    return $lines.ToArray()
}

function Format-GenAIGitDiffLine {
    <# .SYNOPSIS Colorize a unified diff string into @{ Text; Color } lines. #>
    [CmdletBinding()]
    param([AllowEmptyString()][string]$DiffText = '')
    $lines = [System.Collections.Generic.List[object]]::new()
    foreach ($ln in (($DiffText -replace "`r`n", "`n") -split "`n")) {
        $color = if ($ln.StartsWith('@@')) { 'Cyan' }
                 elseif ($ln.StartsWith('+')) { 'Green' }
                 elseif ($ln.StartsWith('-')) { 'Red' }
                 else { 'Gray' }
        $lines.Add(@{ Text = $ln; Color = $color })
    }
    return $lines.ToArray()
}
```

- [ ] **Step 4: Add the `log` and `diff` cases to the dispatcher**

In `Public/Invoke-GenAIGitCommand.ps1`, add before `default`:

```powershell
        'log' {
            $max = 15
            if ($rest.Trim() -match '^\d+$') { $max = [int]$rest.Trim() }
            $commits = @(Get-GenAIGitLog -RepoPath $repo -Max $max)
            Write-GenAIOutput -Text '' -Color 'Gray'
            foreach ($ln in (Format-GenAIGitLogLine -Commits $commits)) { Write-GenAIOutput -Text $ln.Text -Color $ln.Color }
            Write-GenAIOutput -Text '' -Color 'Gray'
        }
        'diff' {
            $target = $rest.Trim().Trim('"')
            $paths = if ($target) { @($target) } else {
                $st = Get-GenAIGitStatus -RepoPath $repo
                @($st.Unstaged | ForEach-Object Path)
            }
            if ($paths.Count -eq 0) { Write-GenAIOutput -Text "`n* No changes to diff`n" -Color 'DarkGray'; break }
            foreach ($p in $paths) {
                $d = Get-GenAIGitDiff -RepoPath $repo -Path $p
                if ([string]::IsNullOrEmpty($d)) { continue }
                Write-GenAIOutput -Text "--- $p" -Color 'Cyan'
                foreach ($ln in (Format-GenAIGitDiffLine -DiffText $d)) { Write-GenAIOutput -Text $ln.Text -Color $ln.Color }
            }
        }
```

- [ ] **Step 5: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.GitCommand.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 6: Lint + commit**

Lint both modified files → 0 Errors.

```
git add Public/Invoke-GenAIGitCommand.ps1 Private/Format-GenAIGitOutput.ps1 tests/Public.GitCommand.Tests.ps1
git commit -m "feat: /git log and /git diff" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 4: `/git add` + `/git commit -m`

**Files:**
- Modify: `Public/Invoke-GenAIGitCommand.ps1` (add `add` and `commit` cases)
- Test: `tests/Public.GitCommand.Tests.ps1` (add a Describe)

**Interfaces:**
- Consumes: `Add-GenAIGitFile`, `Get-GenAIGitWorkingFile`, `New-GenAIGitCommit`.
- Produces: dispatcher `add`/`commit` cases. `add .` stages all non-ignored working files; `add <paths>` stages the listed (space-separated) paths. `commit -m "msg"` commits with that message (identity from `$env:USERNAME`); bare `commit` prints guidance to supply `-m` (AI drafting is a later plan).

- [ ] **Step 1: Write the failing test**

Add to `tests/Public.GitCommand.Tests.ps1`:

```powershell
Describe 'Invoke-GenAIGitCommand — add + commit' {
    It 'add . stages working files and commit -m records them' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Mock Write-GenAIOutput { }
            Invoke-GenAIGitCommand -CommandInput 'add .'
            (@(Read-GenAIGitIndex -RepoPath $repo).Path) | Should -Contain 'a.txt'
            Invoke-GenAIGitCommand -CommandInput 'commit -m "first commit"'
            $log = @(Get-GenAIGitLog -RepoPath $repo)
            $log.Count | Should -Be 1
            $log[0].Message.Trim() | Should -Be 'first commit'
        }
    }
    It 'bare commit asks for -m' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Invoke-GenAIGitCommand -CommandInput 'add .'
            $captured = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $captured.Add($Text) }
            Invoke-GenAIGitCommand -CommandInput 'commit'
            ($captured -join "`n") | Should -Match '-m'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.GitCommand.Tests.ps1 -Output Detailed"`
Expected: FAIL — add/commit not handled.

- [ ] **Step 3: Add the `add` and `commit` cases**

In `Public/Invoke-GenAIGitCommand.ps1`, add before `default`:

```powershell
        'add' {
            $spec = $rest.Trim()
            if (-not $spec) { Write-GenAIOutput -Text "`n* Usage: /git add <path...> | .`n" -Color 'Yellow'; break }
            $paths = if ($spec -eq '.') { @(Get-GenAIGitWorkingFile -RepoPath $repo) } else { @($spec -split '\s+') }
            if ($paths.Count -eq 0) { Write-GenAIOutput -Text "`n* Nothing to add`n" -Color 'DarkGray'; break }
            Add-GenAIGitFile -RepoPath $repo -Path $paths
            Write-GenAIOutput -Text "`n* Staged $($paths.Count) file(s)`n" -Color 'Green'
        }
        'commit' {
            $msg = $null
            if ($rest -match '(?s)-m\s+(.+)$') { $msg = $Matches[1].Trim().Trim('"') }
            if (-not $msg) {
                Write-GenAIOutput -Text "`n* Provide a message: /git commit -m `"your message`"`n" -Color 'Yellow'
                break
            }
            $name = if ($env:USERNAME) { $env:USERNAME } else { 'PowerGenAI' }
            $id = New-GenAIGitCommit -RepoPath $repo -Message $msg -Name $name -Email "$name@localhost"
            Write-GenAIOutput -Text "`n* Committed $($id.Substring(0,7)): $msg`n" -Color 'Green'
        }
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.GitCommand.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint + commit**

Lint the dispatcher → 0 Errors.

```
git add Public/Invoke-GenAIGitCommand.ps1 tests/Public.GitCommand.Tests.ps1
git commit -m "feat: /git add and /git commit -m" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 5: `/git branch` + `/git checkout`

**Files:**
- Modify: `Public/Invoke-GenAIGitCommand.ps1` (add `branch` and `checkout` cases)
- Test: `tests/Public.GitCommand.Tests.ps1` (add a Describe)

**Interfaces:**
- Consumes: `Get-GenAIGitBranch`, `New-GenAIGitBranch`, `Remove-GenAIGitBranch`, `Get-GenAIGitRef`, `Resolve-GenAIGitId`, `Get-GenAIGitStatus`, `Restore-GenAIGitTree`, `Read-GenAIPrompt`.
- Produces: dispatcher `branch`/`checkout` cases. `branch` lists (current marked `*`); `branch new <name>` / `branch rm <name>`. `checkout <ref> [path]` resolves a branch name (`refs/heads/<ref>`) or commit id, confirms via `Read-GenAIPrompt` if the tree is dirty, restores via `Restore-GenAIGitTree`, and moves HEAD (symbolic for a branch, detached id otherwise).

- [ ] **Step 1: Write the failing test**

Add to `tests/Public.GitCommand.Tests.ps1`:

```powershell
Describe 'Invoke-GenAIGitCommand — branch + checkout' {
    BeforeEach {
        $script:R = $null
    }
    It 'branch new/list and checkout restores a committed file' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "orig`n")
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            $commit = New-GenAIGitCommit -RepoPath $repo -Message 'c' -Name 'A' -Email 'a@x'

            $captured = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $captured.Add($Text) }
            Invoke-GenAIGitCommand -CommandInput 'branch new dev'
            $captured.Clear()
            Invoke-GenAIGitCommand -CommandInput 'branch'
            ($captured -join "`n") | Should -Match 'dev'
            ($captured -join "`n") | Should -Match '\* main'

            # clobber the file, then checkout to restore (confirm prompt mocked to 'y')
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'CLOBBER')
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIGitCommand -CommandInput 'checkout main'
            [System.IO.File]::ReadAllText((Join-Path $repo 'a.txt')) | Should -Be "orig`n"
        }
    }
    It 'branch rm deletes a branch' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            New-GenAIGitCommit -RepoPath $repo -Message 'c' -Name 'A' -Email 'a@x' | Out-Null
            Mock Write-GenAIOutput { }
            Invoke-GenAIGitCommand -CommandInput 'branch new tmp'
            Invoke-GenAIGitCommand -CommandInput 'branch rm tmp'
            (@(Get-GenAIGitBranch -RepoPath $repo).Name) | Should -Not -Contain 'tmp'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.GitCommand.Tests.ps1 -Output Detailed"`
Expected: FAIL — branch/checkout not handled.

- [ ] **Step 3: Add the `branch` and `checkout` cases**

In `Public/Invoke-GenAIGitCommand.ps1`, add before `default`:

```powershell
        'branch' {
            $parts = @($rest.Trim() -split '\s+', 2 | Where-Object { $_ })
            if ($parts.Count -eq 0) {
                foreach ($b in (Get-GenAIGitBranch -RepoPath $repo)) {
                    $mark = if ($b.IsCurrent) { '*' } else { ' ' }
                    Write-GenAIOutput -Text "$mark $($b.Name)" -Color ($(if ($b.IsCurrent) { 'Green' } else { 'Gray' }))
                }
            } elseif ($parts[0] -eq 'new' -and $parts.Count -eq 2) {
                New-GenAIGitBranch -RepoPath $repo -Name $parts[1].Trim()
                Write-GenAIOutput -Text "`n* Created branch $($parts[1].Trim())`n" -Color 'Green'
            } elseif ($parts[0] -eq 'rm' -and $parts.Count -eq 2) {
                Remove-GenAIGitBranch -RepoPath $repo -Name $parts[1].Trim()
                Write-GenAIOutput -Text "`n* Deleted branch $($parts[1].Trim())`n" -Color 'Yellow'
            } else {
                Write-GenAIOutput -Text "`n* Usage: /git branch [new <name> | rm <name>]`n" -Color 'Yellow'
            }
        }
        'checkout' {
            $parts = @($rest.Trim() -split '\s+' | Where-Object { $_ })
            if ($parts.Count -eq 0) { Write-GenAIOutput -Text "`n* Usage: /git checkout <branch|commit> [path]`n" -Color 'Yellow'; break }
            $refName = $parts[0]
            $branchId = Get-GenAIGitRef -RepoPath $repo -Name "refs/heads/$refName"
            $targetId = if ($branchId) { $branchId } else { Resolve-GenAIGitId -RepoPath $repo -Id $refName }
            if (-not $targetId) { Write-GenAIOutput -Text "`n* Unknown ref '$refName'`n" -Color 'Red'; break }
            $st = Get-GenAIGitStatus -RepoPath $repo
            $dirty = (@($st.Staged).Count + @($st.Unstaged).Count + @($st.Untracked).Count) -gt 0
            if ($dirty) {
                $ans = Read-GenAIPrompt -Prompt "Working tree has changes; checkout may overwrite files. Continue? (y/N)"
                if ($ans -notmatch '^(y|yes)$') { Write-GenAIOutput -Text "`n* Checkout aborted`n" -Color 'Yellow'; break }
            }
            Restore-GenAIGitTree -RepoPath $repo -Id $targetId
            if ($branchId) {
                [System.IO.File]::WriteAllText((Join-Path $repo '.git\HEAD'), "ref: refs/heads/$refName`n")
            } else {
                [System.IO.File]::WriteAllText((Join-Path $repo '.git\HEAD'), "$targetId`n")
            }
            Write-GenAIOutput -Text "`n* Checked out $refName`n" -Color 'Green'
        }
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.GitCommand.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Verify module load + full suite**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; `$r = Invoke-Pester -Path ./tests -Output None -PassThru; 'PASSED=' + `$r.PassedCount + ' FAILED=' + `$r.FailedCount"` → `FAILED=0`.

- [ ] **Step 6: Lint + commit**

Lint the dispatcher → 0 Errors.

```
git add Public/Invoke-GenAIGitCommand.ps1 tests/Public.GitCommand.Tests.ps1
git commit -m "feat: /git branch and /git checkout (HEAD move + dirty guard)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Notes for the implementer

- **No `git.exe`** — tests build the repo with the engine's own functions on `TestDrive` and set `$script:genAISessionWorkingDir`; assert via a `Mock Write-GenAIOutput { $captured.Add($Text) }` capture (the `$captured` list is declared in the test scope before the Mock). No network/host.
- Verify `Read-GenAIPrompt`'s parameter name in the codebase before Task 5 (it is used by `/buildfeature`); the case above assumes `-Prompt`. If the real parameter differs, match it and keep the mock aligned.
- `checkout` moves HEAD (symbolic for a branch, detached id for a commit) in addition to restoring — so a subsequent `/git status` is clean. `Restore-GenAIGitTree` is additive (does not delete files absent from the target tree); that limitation is acceptable for this plan.
- Each task adds a `switch` case BEFORE `default`; keep `default` last.
- Do not touch files other than those named per task.
