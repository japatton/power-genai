# Memory History and Staleness (Sub-project D) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make every memory change recoverable (`/memory undo`, `/memory history`) and surface which facts have gone dead, using the existing pure-PowerShell git engine — no git binary, IL5-safe.

**Architecture:** One git repo at the memory root, auto-committed through a single chokepoint that syncs the index to disk before committing. Recall statistics live in an un-versioned sidecar so recall never writes to a memory file.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer, the in-repo pure-PS git engine (`Private/GenAIGit*.ps1`). Spec: `docs/superpowers/specs/2026-07-27-memory-history-d-design.md`.

## Global Constraints

- **PowerShell 7.6+ only** (`pwsh`). Never invoke `powershell` (5.1). Pester 5, NOT 6.
- **No external git binary, ever.** Everything goes through `Private/GenAIGit*.ps1`. The point is that this works on an IL5 box with no git installed.
- **THE INVARIANT THIS SUB-PROJECT OWNS: recall must never write to a memory file.** Recall runs on *every turn*; touching files would mean a commit per turn — thousands of meaningless commits and file writes on the warm path that Sub-project B deliberately kept cheap. Recall statistics go in `Memory/.recall-stats.json`, which is **never staged**. This needs a test that fails if recall ever starts touching files.
- **History never throws.** `Save-GenAIMemoryHistoryPoint`, `Initialize-GenAIMemoryRepo` and the stats writer swallow their own failures — same rule as C's audit log, same reason: a broken history must not abort or corrupt a memory write the user asked for. A failed commit is reported once and the write stands.
- **`Restore-GenAIGitTree` does NOT prune.** Verified by probe: restoring an older tree rewrites tracked content but leaves files added since in place. Undo must delete them explicitly or it silently appears to do nothing for the most common case.
- **`Add-GenAIGitFile` throws on a missing file** — it calls `[System.IO.File]::ReadAllBytes` with no existence guard — and the engine has **no index-removal helper**. Task 1 adds one.
- **`POWERGENAI_NO_MEMORY_GIT`** disables committing only; reads, `/memory list` and staleness keep working.
- **Cache invalidation:** every path that changes what is on disk must re-run `Import-GenAIMemoryStore` — `CLAUDE.md` states this as a hard rule, and skipping it leaves the standing prompt serving facts that no longer exist.
- **Collection-return convention:** plain `return @(...)`; every call site wraps in `@()`. The leading-comma idiom (`return ,$a`) is BANNED — it makes `@(f).Count` always 1.
- **No `[StringBuilder]::AppendLine()`** in anything written to a file — it emits CRLF on Windows; that bug has already shipped once in this repo.
- **`Write-GenAIOutput -Color` takes a literal `ConsoleColor` NAME, not a theme role.** `Write-Host -ForegroundColor 'notice-dim'` throws. Use `Cyan` / `Gray` / `DarkGray` / `Yellow` / `Green`, as ~200 other call sites do.
- **Never use a `'C:\...'` literal as a path a test joins onto** — `Join-Path` resolves the drive qualifier and throws `DriveNotFoundException` on macOS. Roots come from `$TestDrive`.
- **Never put `<angle brackets>` in a Pester `It` name** — Pester 5.7 parses `<...>` as a data-driven placeholder and throws.
- **Put `BeforeEach`/`AfterEach` INSIDE a `Describe`**, never at file root — Pester 5.7 rejects root-level setup at discovery.
- **Tests: no network, and nothing written outside `$TestDrive`.** Every store call passes `-Root`. `tests/Tests.Hygiene.Tests.ps1` enforces the related `Start-GenAIChat -PersistHistory:$false` rule suite-wide; do not regress it.
- **Lint 0 Errors**, one file per `-Path` (PSScriptAnalyzer 1.25 rejects comma-separated lists).
- **Full suite:** `pwsh -NoProfile -File ./build.ps1 -Task CI`. Baseline at branch start: **1593 passing, 0 lint Errors**.
- **Commits:** one per task; `git add` BOTH implementation and tests. End each message with the repo's co-author trailer naming the executing model.

## Verified engine facts (measured, not assumed — build on these)

- Works on macOS; produces `refs/heads` as proper nested dirs despite the `'refs\heads'` literal in the source.
- **Real git can read its output**: `git log --oneline`, `git status`, `git fsck` all clean.
- 190 ms to commit a 60-file store from scratch; 50 ms incremental.
- `Read-GenAIGitIndex -RepoPath` after a restore returns exactly the restored tree's entries — the authoritative target list for pruning.

## Interfaces you will consume (existing, verified signatures)

```
Initialize-GenAIGitRepo -RepoPath <string> [-DefaultBranch <string>]        # idempotent
Add-GenAIGitFile        -RepoPath <string> -Path <string[]>                 # repo-relative; THROWS if file missing
New-GenAIGitCommit      -RepoPath <string> -Message <string> [-Name] [-Email] [-Date <DateTimeOffset>] -> <string> (sha)
Get-GenAIGitLog         -RepoPath <string> [-Ref <string>] [-Max <int>]     -> [pscustomobject]@{ Id; Tree; Parents; Author; Committer; Message; Date }
Restore-GenAIGitTree    -RepoPath <string> -Id <string>                     # does NOT prune
Read-GenAIGitIndex      -RepoPath <string>                                  -> entries with .Path (forward slashes)
Write-GenAIGitIndex     -RepoPath <string> -Entries <object[]>
Test-GenAIGitRepo       -RepoPath <string>                                  -> @{ Supported; Reason }

Get-GenAIMemoryPath     [-Scope root|global|workspace] [-WorkingDir] [-Root] -> <string>
Save-GenAIMemory        -Memory <hashtable> -Scope global|workspace [-WorkingDir] [-Root] -> <string> (path)
Import-GenAIMemoryStore [-WorkingDir] [-Root]
Get-GenAIMemoryList     [-WorkingDir] [-Root]   -> records with Name/Type/Scope/Source/Description/Triggers/Created/Updated/Body/Path
Update-GenAIRecallBlock [-UserText] [-AssistantText]     # sets $script:GenAIRecalledNames
Read-GenAIPrompt        -Prompt <string> -> <string>
```

---

### Task 1: `Remove-GenAIGitFile` — the engine's missing index-removal

**Files:**
- Modify: `Private/GenAIGitAdd.ps1` (append the new function beside `Add-GenAIGitFile`)
- Test: `tests/Private.GenAIGitRemove.Tests.ps1`

**Interfaces:**
- Consumes: `Read-GenAIGitIndex`, `Write-GenAIGitIndex` (existing).
- Produces: `Remove-GenAIGitFile -RepoPath <string> -Path <string[]>` — drops those repo-relative paths from the index. Idempotent; a path not in the index is a no-op.

**Why:** `/memory rm` must be committable, but `Add-GenAIGitFile` throws on a missing file and nothing else can drop an index entry. This mirrors `Add-GenAIGitFile` and lives beside it.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.GenAIGitRemove.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Remove-GenAIGitFile' {
    BeforeEach {
        $script:repo = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:repo -Force | Out-Null
        InModuleScope PowerGenAI -Parameters @{ R = $script:repo } {
            param($R)
            Initialize-GenAIGitRepo -RepoPath $R
            'a' | Set-Content -LiteralPath (Join-Path $R 'a.md') -Encoding UTF8
            'b' | Set-Content -LiteralPath (Join-Path $R 'b.md') -Encoding UTF8
            Add-GenAIGitFile -RepoPath $R -Path @('a.md', 'b.md')
        }
    }

    It 'drops the named path from the index and leaves the others' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:repo } {
            param($R)
            Remove-GenAIGitFile -RepoPath $R -Path @('a.md')
            $paths = @(Read-GenAIGitIndex -RepoPath $R | ForEach-Object { $_.Path })
            $paths | Should -Not -Contain 'a.md'
            $paths | Should -Contain 'b.md'
        }
    }
    It 'is a no-op for a path that is not staged' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:repo } {
            param($R)
            { Remove-GenAIGitFile -RepoPath $R -Path @('never-existed.md') } | Should -Not -Throw
            @(Read-GenAIGitIndex -RepoPath $R).Count | Should -Be 2
        }
    }
    It 'accepts backslash-separated paths and matches the stored forward-slash form' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:repo } {
            param($R)
            New-Item -ItemType Directory -Path (Join-Path $R 'sub') -Force | Out-Null
            'c' | Set-Content -LiteralPath (Join-Path $R 'sub\c.md') -Encoding UTF8
            Add-GenAIGitFile -RepoPath $R -Path @('sub\c.md')
            Remove-GenAIGitFile -RepoPath $R -Path @('sub\c.md')
            @(Read-GenAIGitIndex -RepoPath $R | ForEach-Object { $_.Path }) | Should -Not -Contain 'sub/c.md'
        }
    }
    It 'produces a commit that no longer contains the removed file' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:repo } {
            param($R)
            New-GenAIGitCommit -RepoPath $R -Message 'both' | Out-Null
            Remove-Item -LiteralPath (Join-Path $R 'a.md') -Force
            Remove-GenAIGitFile -RepoPath $R -Path @('a.md')
            $id = New-GenAIGitCommit -RepoPath $R -Message 'drop a'
            Restore-GenAIGitTree -RepoPath $R -Id $id | Out-Null
            @(Read-GenAIGitIndex -RepoPath $R | ForEach-Object { $_.Path }) | Should -Be @('b.md')
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GenAIGitRemove.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Remove-GenAIGitFile' is not recognized`.

- [ ] **Step 3: Write the implementation**

Append to `Private/GenAIGitAdd.ps1`:

```powershell
function Remove-GenAIGitFile {
    <#
    .SYNOPSIS
        Unstage path(s): drop their entries from the index.
    .DESCRIPTION
        The counterpart to Add-GenAIGitFile, which cannot help here: it reads the working file to
        hash it, so it throws on a path that has just been deleted. Recording a deletion needs the
        index entry dropped instead, and nothing else in the engine could do that.

        Idempotent - a path that is not staged is silently ignored, so callers do not have to
        distinguish "never tracked" from "already removed". Paths are repo-relative; backslashes are
        normalised to the forward-slash form the index stores.
    .PARAMETER RepoPath
        Repository working-tree root.
    .PARAMETER Path
        Repo-relative path(s) to unstage.
    .EXAMPLE
        Remove-GenAIGitFile -RepoPath $repo -Path @('global/old-fact.md')
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Index bookkeeping mirroring Add-GenAIGitFile.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string[]]$Path
    )
    $drop = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($p in $Path) { [void]$drop.Add(($p -replace '\\', '/')) }
    $kept = @(Read-GenAIGitIndex -RepoPath $RepoPath | Where-Object { -not $drop.Contains($_.Path) })
    Write-GenAIGitIndex -RepoPath $RepoPath -Entries $kept
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GenAIGitRemove.Tests.ps1 -Output Detailed"`
Expected: PASS, 4 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitAdd.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/GenAIGitAdd.ps1 tests/Private.GenAIGitRemove.Tests.ps1
git commit -m "feat(git): unstage path(s) from the index"
```

---

### Task 2: `Initialize-GenAIMemoryRepo`

**Files:**
- Create: `Private/Initialize-GenAIMemoryRepo.ps1`
- Test: `tests/Private.MemoryRepo.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIMemoryPath -Scope root [-Root]`, `Initialize-GenAIGitRepo`, `Test-GenAIGitRepo`.
- Produces: `Initialize-GenAIMemoryRepo [-Root <string>] -> [bool]` — `$true` when the repo is present and usable. Idempotent. **Never throws.**

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryRepo.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Initialize-GenAIMemoryRepo' {
    BeforeEach { $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) }

    It 'creates a usable repo at the memory root and reports true' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Initialize-GenAIMemoryRepo -Root $R | Should -BeTrue
            Test-Path -LiteralPath (Join-Path (Get-GenAIMemoryPath -Scope root -Root $R) '.git\HEAD') | Should -BeTrue
        }
    }
    It 'writes a .gitignore excluding the recall-stats sidecar' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Initialize-GenAIMemoryRepo -Root $R | Out-Null
            $gi = Join-Path (Get-GenAIMemoryPath -Scope root -Root $R) '.gitignore'
            (Get-Content -LiteralPath $gi -Raw) | Should -Match '\.recall-stats\.json'
        }
    }
    It 'is idempotent and does not rewrite an existing .gitignore' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Initialize-GenAIMemoryRepo -Root $R | Out-Null
            $gi = Join-Path (Get-GenAIMemoryPath -Scope root -Root $R) '.gitignore'
            Set-Content -LiteralPath $gi -Value ".recall-stats.json`nmy-own-rule" -Encoding UTF8
            Initialize-GenAIMemoryRepo -Root $R | Should -BeTrue
            (Get-Content -LiteralPath $gi -Raw) | Should -Match 'my-own-rule'
        }
    }
    It 'returns false and does not throw when the repo is unsupported' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Test-GenAIGitRepo { @{ Supported = $false; Reason = 'unsupported object format' } }
            { Initialize-GenAIMemoryRepo -Root $R } | Should -Not -Throw
            Initialize-GenAIMemoryRepo -Root $R | Should -BeFalse
        }
    }
    It 'returns false and does not throw when init fails' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Initialize-GenAIGitRepo { throw 'disk on fire' }
            { Initialize-GenAIMemoryRepo -Root $R } | Should -Not -Throw
            Initialize-GenAIMemoryRepo -Root $R | Should -BeFalse
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryRepo.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Initialize-GenAIMemoryRepo' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Initialize-GenAIMemoryRepo.ps1
function Initialize-GenAIMemoryRepo {
    <#
    .SYNOPSIS
        Ensures the memory store is a git repository, so memory changes have history.
    .DESCRIPTION
        Idempotent. Creates the memory root if absent, git-inits it via the pure-PowerShell engine
        (no git binary - this has to work on an IL5 box), and writes a .gitignore excluding the
        recall-stats sidecar.

        One repo at the memory ROOT covers global/ and workspaces/ in a single history: the user
        thinks of "my memory" as one thing, and a per-scope repo would fragment an undo that spans a
        scope move.

        NEVER throws, and returns $false instead. History is protective, not essential; a store that
        cannot be versioned must still be writable. Callers treat $false as "history off this run".
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .EXAMPLE
        if (Initialize-GenAIMemoryRepo) { ... }
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Idempotent scaffolding; failures are swallowed by design.')]
    [CmdletBinding()]
    [OutputType([bool])]
    param([string]$Root)

    try {
        $repo = Get-GenAIMemoryPath -Scope root -Root $Root
        if (-not (Test-Path -LiteralPath $repo)) { New-Item -ItemType Directory -Path $repo -Force | Out-Null }
        Initialize-GenAIGitRepo -RepoPath $repo

        $state = Test-GenAIGitRepo -RepoPath $repo
        if ($state -and -not $state.Supported) { return $false }

        $ignore = Join-Path $repo '.gitignore'
        if (-not (Test-Path -LiteralPath $ignore)) {
            # The sidecar changes on nearly every turn; versioning it would bury real content
            # changes and defeat /memory undo. Staging is explicit-path anyway - this is here so a
            # user running real `git add -A` in the store gets the same answer.
            Set-Content -LiteralPath $ignore -Value ".recall-stats.json`n" -Encoding UTF8 -NoNewline
        }
        return $true
    } catch {
        return $false
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryRepo.Tests.ps1 -Output Detailed"`
Expected: PASS, 5 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Initialize-GenAIMemoryRepo.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Initialize-GenAIMemoryRepo.ps1 tests/Private.MemoryRepo.Tests.ps1
git commit -m "feat(memory): git-init the memory store for history"
```

---

### Task 3: `Save-GenAIMemoryHistoryPoint` — the commit chokepoint

**Files:**
- Create: `Private/Save-GenAIMemoryHistoryPoint.ps1`
- Test: `tests/Private.MemoryHistoryPoint.Tests.ps1`

**Interfaces:**
- Consumes: `Initialize-GenAIMemoryRepo` (Task 2), `Remove-GenAIGitFile` (Task 1), `Add-GenAIGitFile`, `New-GenAIGitCommit`, `Read-GenAIGitIndex`, `Get-GenAIMemoryPath`.
- Produces: `Save-GenAIMemoryHistoryPoint -Message <string> [-Root <string>] -> [string]` — the commit sha, or `''` when nothing was committed (disabled, unsupported, or no change). **Never throws.**

**It syncs the index to disk rather than staging a caller-supplied path.** The store is explicitly hand-editable (`CLAUDE.md` and `/remember` both invite editing files directly). Staging only our own path would leave a hand edit uncommitted forever — and then silently reverted by the next `/memory undo`. Syncing costs ~200 ms on a 60-fact store versus ~50 ms, and only ever runs on human-initiated actions.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryHistoryPoint.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:origNoGit = $env:POWERGENAI_NO_MEMORY_GIT
}
AfterAll {
    if ($null -eq $script:origNoGit) { Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue }
    else { $env:POWERGENAI_NO_MEMORY_GIT = $script:origNoGit }
}

Describe 'Save-GenAIMemoryHistoryPoint' {
    BeforeEach {
        Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            # Write the file DIRECTLY rather than through Save-GenAIMemory. Task 4 teaches
            # Save-GenAIMemory to commit, and if these fixtures went through it, every commit-count
            # assertion in this file would silently go off by one the moment Task 4 landed.
            $fact = @{
                Name = 'pester-pin'; Description = 'suite needs 5'; Type = 'project'
                Triggers = @('pester'); Source = 'human'
                Created = '2026-01-01T00:00:00'; Updated = '2026-01-01T00:00:00'; Body = 'ORIGINAL-BODY'
            }
            $p = Resolve-GenAIMemoryFilePath -Name 'pester-pin' -Scope workspace -WorkingDir 'wd' -Root $R
            New-Item -ItemType Directory -Path (Split-Path $p -Parent) -Force | Out-Null
            (ConvertTo-GenAIMemoryFile -Memory $fact) | Set-Content -LiteralPath $p -Encoding UTF8
        }
    }

    It 'commits the store and returns a sha' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $sha = Save-GenAIMemoryHistoryPoint -Message 'remember: pester-pin (workspace, human)' -Root $R
            $sha | Should -Match '^[0-9a-f]{40}$'
            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            $log = @(Get-GenAIGitLog -RepoPath $repo)
            $log.Count | Should -Be 1
            $log[0].Message.Trim() | Should -Be 'remember: pester-pin (workspace, human)'
        }
    }
    It 'stages a hand-edited file the caller never mentioned' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemoryHistoryPoint -Message 'first' -Root $R | Out-Null
            $hand = Join-Path (Get-GenAIMemoryPath -Scope global -Root $R) 'hand-written.md'
            New-Item -ItemType Directory -Path (Split-Path $hand -Parent) -Force | Out-Null
            "---`nname: hand-written`ntype: user`nsource: human`n---`nBODY`n" | Set-Content -LiteralPath $hand -Encoding UTF8
            Save-GenAIMemoryHistoryPoint -Message 'second' -Root $R | Out-Null
            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            @(Read-GenAIGitIndex -RepoPath $repo | ForEach-Object { $_.Path }) | Should -Contain 'global/hand-written.md'
        }
    }
    It 'records a deletion, so the file is gone from the committed tree' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemoryHistoryPoint -Message 'first' -Root $R | Out-Null
            $p = Resolve-GenAIMemoryFilePath -Name 'pester-pin' -Scope workspace -WorkingDir 'wd' -Root $R
            Remove-Item -LiteralPath $p -Force
            Save-GenAIMemoryHistoryPoint -Message 'rm: pester-pin (workspace, human)' -Root $R | Out-Null
            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            @(Read-GenAIGitIndex -RepoPath $repo | ForEach-Object { $_.Path }) | Should -Not -Contain 'workspaces/wd/pester-pin.md'
        }
    }
    It 'NEVER stages the recall-stats sidecar' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $side = Join-Path (Get-GenAIMemoryPath -Scope root -Root $R) '.recall-stats.json'
            '{"a":1}' | Set-Content -LiteralPath $side -Encoding UTF8
            Save-GenAIMemoryHistoryPoint -Message 'first' -Root $R | Out-Null
            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            @(Read-GenAIGitIndex -RepoPath $repo | ForEach-Object { $_.Path }) | Should -Not -Contain '.recall-stats.json'
        }
    }
    It 'commits nothing and returns empty when POWERGENAI_NO_MEMORY_GIT is set' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $env:POWERGENAI_NO_MEMORY_GIT = '1'
            Save-GenAIMemoryHistoryPoint -Message 'nope' -Root $R | Should -BeNullOrEmpty
            Test-Path -LiteralPath (Join-Path (Get-GenAIMemoryPath -Scope root -Root $R) '.git') | Should -BeFalse
        }
    }
    It 'never throws when the commit fails, and returns empty' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock New-GenAIGitCommit { throw 'objects unwritable' }
            { Save-GenAIMemoryHistoryPoint -Message 'boom' -Root $R } | Should -Not -Throw
            Save-GenAIMemoryHistoryPoint -Message 'boom' -Root $R | Should -BeNullOrEmpty
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryHistoryPoint.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Save-GenAIMemoryHistoryPoint' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Save-GenAIMemoryHistoryPoint.ps1
function Save-GenAIMemoryHistoryPoint {
    <#
    .SYNOPSIS
        Commits the current state of the memory store, so the change is recoverable.
    .DESCRIPTION
        The single chokepoint every memory mutation goes through. Syncs the index to what is on disk
        - stages every *.md that exists, unstages every tracked path that no longer does - then
        commits.

        It syncs rather than staging a caller-supplied path on purpose. The store is explicitly
        hand-editable, so staging only our own path would leave a hand edit uncommitted forever, and
        the next /memory undo would silently revert it. Syncing costs ~200ms on a 60-fact store vs
        ~50ms, and only ever runs on human-initiated actions - never on the per-turn recall path.

        The recall-stats sidecar is never staged: it changes nearly every turn, and versioning it
        would bury the real content changes that make /memory undo meaningful.

        NEVER throws, and returns '' instead. History is protective, not essential; a failed commit
        must not abort or corrupt a memory write the user already asked for.
    .PARAMETER Message
        Commit subject, e.g. "remember: pester-pin (workspace, human)".
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .EXAMPLE
        Save-GenAIMemoryHistoryPoint -Message "rm: stale-note (global, human)"
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Commits an already-completed memory write; failures are swallowed by design.')]
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][string]$Message,
        [string]$Root
    )

    try {
        if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_MEMORY_GIT)) { return '' }
        if (-not (Initialize-GenAIMemoryRepo -Root $Root)) { return '' }

        $repo = Get-GenAIMemoryPath -Scope root -Root $Root
        $onDisk = @(Get-ChildItem -LiteralPath $repo -Filter '*.md' -File -Recurse -ErrorAction SilentlyContinue |
            ForEach-Object { $_.FullName.Substring($repo.Length).TrimStart('\', '/') -replace '\\', '/' })

        if ($onDisk.Count -gt 0) { Add-GenAIGitFile -RepoPath $repo -Path $onDisk }

        $tracked = @(Read-GenAIGitIndex -RepoPath $repo | ForEach-Object { $_.Path })
        $live = [System.Collections.Generic.HashSet[string]]::new([string[]]$onDisk, [System.StringComparer]::Ordinal)
        $gone = @($tracked | Where-Object { -not $live.Contains($_) })
        if ($gone.Count -gt 0) { Remove-GenAIGitFile -RepoPath $repo -Path $gone }

        return [string](New-GenAIGitCommit -RepoPath $repo -Message $Message)
    } catch {
        return ''
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryHistoryPoint.Tests.ps1 -Output Detailed"`
Expected: PASS, 6 tests.

- [ ] **Step 5: Run the full suite, lint, commit**

```bash
pwsh -NoProfile -File ./build.ps1 -Task Test
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Save-GenAIMemoryHistoryPoint.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Save-GenAIMemoryHistoryPoint.ps1 tests/Private.MemoryHistoryPoint.Tests.ps1
git commit -m "feat(memory): commit chokepoint that syncs the index to disk"
```

---

### Task 4: Wire the three mutation sites

**Files:**
- Modify: `Private/Save-GenAIMemory.ps1` (add an optional `-HistoryNote`; commit after the write)
- Modify: `Public/Set-GenAIMemory.ps1` (the `rm` branch near line 92; the promote/demote branch near line 132)
- Modify: `Private/Invoke-GenAIMemoryDistill.ps1` (pass the note so distilled writes are labelled)
- Modify: `Public/New-GenAIMemory.ps1` (pass the note for `/remember`)
- Test: `tests/Private.MemoryHistoryWiring.Tests.ps1`

**Interfaces:**
- Consumes: `Save-GenAIMemoryHistoryPoint -Message <string> [-Root] -> [string]` (Task 3).
- Produces: `Save-GenAIMemory` gains `[string]$HistoryNote` — when non-empty, a history point is written after the file. Callers that omit it get a generic `update:` message rather than silence, so a new writer can never produce an unlogged change.

**Message format** (greppable; records provenance, the governance-relevant distinction C established):

```
remember: pester-pin (workspace, human)
distill: build-constraint (global, distilled)
rm: stale-note (workspace, human)
promote: api-key-policy (workspace -> global)
```

Promote/demote writes ONE history point after both the copy and the delete, so a scope move is one revertable commit rather than two.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryHistoryWiring.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'memory mutations are committed' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue
    }

    It 'a write with a history note produces a commit naming it' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'pester-pin'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'B' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: pester-pin (workspace, human)' | Out-Null
            $log = @(Get-GenAIGitLog -RepoPath (Get-GenAIMemoryPath -Scope root -Root $R))
            $log.Count | Should -Be 1
            $log[0].Message | Should -Match 'remember: pester-pin \(workspace, human\)'
        }
    }
    It 'a write with NO history note still commits, with a generic subject' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'nameless-op'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'B' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R | Out-Null
            $log = @(Get-GenAIGitLog -RepoPath (Get-GenAIMemoryPath -Scope root -Root $R))
            $log.Count | Should -Be 1
            $log[0].Message | Should -Match 'update: nameless-op'
        }
    }
    It 'a distilled write is labelled distilled in the log' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $script:genAISessionWorkingDir = 'wd'
            $script:GenAIMemory = @(); $script:GenAIMemoryIndex = ''
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'x' })
            Mock Write-GenAIOutput { }; Mock Write-Host { }
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"build-rule","description":"d","type":"project","body":"B"}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $R -AuditPath (Join-Path $R 'a.jsonl') | Out-Null
            $log = @(Get-GenAIGitLog -RepoPath (Get-GenAIMemoryPath -Scope root -Root $R))
            ($log | Where-Object { $_.Message -match 'distill: build-rule' }).Count | Should -BeGreaterThan 0
            $log[0].Message | Should -Match 'distilled'
        }
    }
    It 'a removal is committed' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            Mock Read-GenAIPrompt { 'y' }
            $m = @{ Name = 'doomed'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'B' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: doomed (workspace, human)' | Out-Null
            $script:genAISessionWorkingDir = 'wd'
            Set-GenAIMemory -CommandInput 'rm doomed' -Root $R
            $log = @(Get-GenAIGitLog -RepoPath (Get-GenAIMemoryPath -Scope root -Root $R))
            $log[0].Message | Should -Match 'rm: doomed'
        }
    }
    It 'a scope move is ONE commit, not two' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $m = @{ Name = 'movable'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'B' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: movable (workspace, human)' | Out-Null
            $script:genAISessionWorkingDir = 'wd'
            $before = @(Get-GenAIGitLog -RepoPath (Get-GenAIMemoryPath -Scope root -Root $R)).Count
            Set-GenAIMemory -CommandInput 'promote movable' -Root $R
            $after = @(Get-GenAIGitLog -RepoPath (Get-GenAIMemoryPath -Scope root -Root $R))
            ($after.Count - $before) | Should -Be 1
            $after[0].Message | Should -Match 'promote: movable \(workspace -> global\)'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryHistoryWiring.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Save-GenAIMemory` has no `-HistoryNote`, and no commits exist.

- [ ] **Step 3: Wire the four call sites**

In `Private/Save-GenAIMemory.ps1`, add BOTH of these to `param(...)`:

```powershell
        [string]$HistoryNote,
        [switch]$NoHistory
```

and immediately before the function returns its path, add:

```powershell
    # Commit AFTER the file exists, so a failed commit leaves a good file rather than the reverse.
    # A caller that supplies no note still gets a history point: an unlogged change is worse than a
    # vaguely-labelled one, and it is what stops a future writer slipping through silently.
    # -NoHistory is for a caller that will write ONE history point covering several file operations
    # (the scope move) - an empty -HistoryNote would fall through to the generic subject and produce
    # a second commit, which is why this is a switch and not an empty string.
    if (-not $NoHistory) {
        $note = if ([string]::IsNullOrWhiteSpace($HistoryNote)) { "update: $([string]$Memory.Name) ($Scope, $([string]$Memory.Source))" } else { $HistoryNote }
        Save-GenAIMemoryHistoryPoint -Message $note -Root $Root | Out-Null
    }
```

In `Public/New-GenAIMemory.ps1`, at its `Save-GenAIMemory` call, add:

```powershell
        -HistoryNote "remember: $($memory.Name) ($scope, human)"
```

In `Private/Invoke-GenAIMemoryDistill.ps1`, at its `Save-GenAIMemory` call, add:

```powershell
        -HistoryNote "$(if ($o.Disposition -eq 'update') { 'distill-update' } else { 'distill' }): $($memory.Name) ($scope, distilled)"
```

In `Public/Set-GenAIMemory.ps1`, in the `rm` branch immediately after `Remove-Item` and BEFORE `Import-GenAIMemoryStore`:

```powershell
                Save-GenAIMemoryHistoryPoint -Message "rm: $($m.Name) ($($m.Scope), $($m.Source))" -Root $Root | Out-Null
```

In the promote/demote branch, pass `-NoHistory` to the `Save-GenAIMemory` call so it does not commit the copy on its own, then add ONE history point after the `Remove-Item` so the move is a single revertable commit:

```powershell
            Save-GenAIMemoryHistoryPoint -Message "promote: $($m.Name) ($($m.Scope) -> $target)" -Root $Root | Out-Null
```

Place it AFTER the existing guard that checks whether the original file survived the delete. That guard deliberately refuses to claim success when the copy landed but the delete failed; committing before it would record a move that did not happen.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryHistoryWiring.Tests.ps1 -Output Detailed"`
Expected: PASS, 5 tests.
Then the files this touches: `tests/Public.Memory.Tests.ps1`, `tests/Private.MemoryDistill.Tests.ps1`, `tests/Public.NewGenAIMemory.Tests.ps1` (find with `grep -rl "Save-GenAIMemory\|Set-GenAIMemory" tests/`). They must still pass.

- [ ] **Step 5: Run the full suite, lint each changed file, commit**

```bash
pwsh -NoProfile -File ./build.ps1 -Task Test
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Save-GenAIMemory.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Public/Set-GenAIMemory.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Save-GenAIMemory.ps1 Public/Set-GenAIMemory.ps1 Public/New-GenAIMemory.ps1 Private/Invoke-GenAIMemoryDistill.ps1 tests/Private.MemoryHistoryWiring.Tests.ps1
git commit -m "feat(memory): commit every memory mutation"
```

---

### Task 5: `Get-GenAIMemoryHistory` and `/memory history`

**Files:**
- Create: `Private/Get-GenAIMemoryHistory.ps1`
- Modify: `Public/Set-GenAIMemory.ps1` (new `history` verb before `default`)
- Test: `tests/Private.MemoryHistoryList.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIGitLog -RepoPath [-Max]`, `Get-GenAIMemoryPath -Scope root [-Root]`.
- Produces: `Get-GenAIMemoryHistory [-Max <int>] [-Root <string>] -> <object[]>` of `[pscustomobject]@{ Id; Short; Date; Subject }`. Empty array when there is no repo. **Never throws.**

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryHistoryList.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIMemoryHistory' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            foreach ($n in @('one', 'two', 'three')) {
                $m = @{ Name = $n; Description = 'd'; Type = 'project'; Triggers = @()
                        Source = 'human'; Created = 'c'; Updated = 'u'; Body = "B-$n" }
                Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote "remember: $n (workspace, human)" | Out-Null
            }
        }
    }

    It 'returns newest first with a short sha and the subject' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $h = @(Get-GenAIMemoryHistory -Root $R)
            $h.Count | Should -Be 3
            $h[0].Subject | Should -Match 'remember: three'
            $h[0].Short.Length | Should -Be 7
            $h[0].Id | Should -Match '^[0-9a-f]{40}$'
        }
    }
    It 'honours -Max' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            @(Get-GenAIMemoryHistory -Max 2 -Root $R).Count | Should -Be 2
        }
    }
    It 'returns an empty array and does not throw when there is no repo' {
        InModuleScope PowerGenAI {
            $empty = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            { Get-GenAIMemoryHistory -Root $empty } | Should -Not -Throw
            @(Get-GenAIMemoryHistory -Root $empty).Count | Should -Be 0
        }
    }
    It 'takes only the first line as the subject' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemoryHistoryPoint -Message "subject line`n`nbody line" -Root $R | Out-Null
            (Get-GenAIMemoryHistory -Root $R)[0].Subject | Should -Be 'subject line'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryHistoryList.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Get-GenAIMemoryHistory' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Get-GenAIMemoryHistory.ps1
function Get-GenAIMemoryHistory {
    <#
    .SYNOPSIS
        Recent commits in the memory store, newest first.
    .DESCRIPTION
        A thin display-shaping wrapper over Get-GenAIGitLog: short sha, date, and the SUBJECT (first
        line) of each commit. Returns an empty array when the store has no repo yet, so a caller can
        render "no history" without special-casing a missing directory.

        NEVER throws - a listing is informational, and a broken repo must not take out /memory.
    .PARAMETER Max
        Maximum commits to return; 0 (default) means all.
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .EXAMPLE
        Get-GenAIMemoryHistory -Max 10
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [int]$Max = 0,
        [string]$Root
    )
    try {
        $repo = Get-GenAIMemoryPath -Scope root -Root $Root
        if (-not (Test-Path -LiteralPath (Join-Path $repo '.git'))) { return @() }
        return @(Get-GenAIGitLog -RepoPath $repo -Max $Max | ForEach-Object {
            [pscustomobject]@{
                Id      = [string]$_.Id
                Short   = ([string]$_.Id).Substring(0, 7)
                Date    = $_.Date
                Subject = (([string]$_.Message) -split "`n")[0].Trim()
            }
        })
    } catch {
        return @()
    }
}
```

- [ ] **Step 4: Add the `history` verb**

In `Public/Set-GenAIMemory.ps1`, immediately before the `default` case:

```powershell
        'history' {
            $n = 0
            if (-not [string]::IsNullOrWhiteSpace($arg)) { [void][int]::TryParse($arg, [ref]$n) }
            if ($n -le 0) { $n = 15 }
            $entries = @(Get-GenAIMemoryHistory -Max $n -Root $Root)
            if ($entries.Count -eq 0) {
                Write-Host "`n• No memory history yet.`n" -ForegroundColor Yellow
                return
            }
            Write-Host "`nMemory history ($($entries.Count))" -ForegroundColor Cyan
            foreach ($e in $entries) {
                Write-Host ("  {0}  {1:yyyy-MM-dd HH:mm}  {2}" -f $e.Short, $e.Date, $e.Subject) -ForegroundColor Gray
            }
            Write-Host "`n  Undo the most recent change with /memory undo.`n" -ForegroundColor DarkGray
            return
        }
```

Add `history` to the function's comment-based help, the `Register-GenAISlashCommand -Description` string, and the `default` case's usage line.

- [ ] **Step 5: Run the tests, lint, commit**

```bash
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryHistoryList.Tests.ps1 -Output Detailed"
pwsh -NoProfile -File ./build.ps1 -Task Test
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAIMemoryHistory.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Get-GenAIMemoryHistory.ps1 Public/Set-GenAIMemory.ps1 tests/Private.MemoryHistoryList.Tests.ps1
git commit -m "feat(memory): /memory history"
```

---

### Task 6: `Restore-GenAIMemoryPrevious` and `/memory undo`

**Files:**
- Create: `Private/Restore-GenAIMemoryPrevious.ps1`
- Modify: `Public/Set-GenAIMemory.ps1` (new `undo` verb before `default`)
- Test: `tests/Private.MemoryUndo.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIGitLog`, `Restore-GenAIGitTree`, `Read-GenAIGitIndex`, `Save-GenAIMemoryHistoryPoint` (Task 3), `Import-GenAIMemoryStore`.
- Produces: `Restore-GenAIMemoryPrevious [-Root <string>] -> @{ Undone = <bool>; Subject = <string>; Reason = <string> }`. **Never throws.**

**THE STEP THAT IS EASY TO MISS:** `Restore-GenAIGitTree` does **not** delete files added since the restored commit — verified by probe. Undoing a creation therefore requires an explicit prune, or undo silently appears to do nothing in its most common case. Prune against `Read-GenAIGitIndex`'s post-restore entries, which are authoritative.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryUndo.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Restore-GenAIMemoryPrevious' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $script:genAISessionWorkingDir = 'wd'
            $m = @{ Name = 'first'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'ORIGINAL' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: first (workspace, human)' | Out-Null
        }
    }

    It 'UNDOES A CREATION by deleting the file the restore leaves behind' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            $p = Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second (workspace, human)'
            Test-Path -LiteralPath $p | Should -BeTrue
            $r = Restore-GenAIMemoryPrevious -Root $R
            $r.Undone | Should -BeTrue
            Test-Path -LiteralPath $p | Should -BeFalse
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'wd' | ForEach-Object { $_.Name }) | Should -Not -Contain 'second'
        }
    }
    It 'undoes an edit by restoring the previous body' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'first'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u2'; Body = 'CHANGED' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'update: first' | Out-Null
            Restore-GenAIMemoryPrevious -Root $R | Out-Null
            $back = @(Get-GenAIMemoryList -Root $R -WorkingDir 'wd' | Where-Object { $_.Name -eq 'first' })[0]
            $back.Body.Trim() | Should -Be 'ORIGINAL'
        }
    }
    It 'undoes a deletion by bringing the file back' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $p = Resolve-GenAIMemoryFilePath -Name 'first' -Scope workspace -WorkingDir 'wd' -Root $R
            Remove-Item -LiteralPath $p -Force
            Save-GenAIMemoryHistoryPoint -Message 'rm: first (workspace, human)' -Root $R | Out-Null
            Restore-GenAIMemoryPrevious -Root $R | Out-Null
            Test-Path -LiteralPath $p | Should -BeTrue
        }
    }
    It 'refreshes the store cache so the prompt matches disk' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'ghost'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'B' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: ghost (workspace, human)' | Out-Null
            Import-GenAIMemoryStore -WorkingDir 'wd' -Root $R
            $script:GenAIMemoryIndex | Should -Match 'ghost'
            Restore-GenAIMemoryPrevious -Root $R | Out-Null
            $script:GenAIMemoryIndex | Should -Not -Match 'ghost'
        }
    }
    It 'is itself committed, so undo can be undone' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            $p = Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second (workspace, human)'
            Restore-GenAIMemoryPrevious -Root $R | Out-Null
            (Get-GenAIMemoryHistory -Root $R)[0].Subject | Should -Match '^undo: revert'
            Restore-GenAIMemoryPrevious -Root $R | Out-Null
            Test-Path -LiteralPath $p | Should -BeTrue
        }
    }
    It 'reports nothing to undo when there is a single commit' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $r = Restore-GenAIMemoryPrevious -Root $R
            $r.Undone | Should -BeFalse
            $r.Reason | Should -Match 'nothing to undo'
        }
    }
    It 'never throws when the restore fails' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $m = @{ Name = 'second'; Description = 'd'; Type = 'project'; Triggers = @()
                    Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW' }
            Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: second' | Out-Null
            Mock Restore-GenAIGitTree { throw 'corrupt object' }
            { Restore-GenAIMemoryPrevious -Root $R } | Should -Not -Throw
            (Restore-GenAIMemoryPrevious -Root $R).Undone | Should -BeFalse
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryUndo.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Restore-GenAIMemoryPrevious' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Restore-GenAIMemoryPrevious.ps1
function Restore-GenAIMemoryPrevious {
    <#
    .SYNOPSIS
        Reverts the most recent change to the memory store.
    .DESCRIPTION
        Restores the parent commit's tree, PRUNES files the restore leaves behind, commits the result,
        and refreshes the in-memory store.

        The prune is not optional. Restore-GenAIGitTree rewrites tracked content but does NOT delete
        files added since the restored commit, so without it, undoing a creation would leave the new
        file on disk AND in the listing - undo would silently appear to do nothing in its single most
        common case. Read-GenAIGitIndex after the restore is authoritative for what should survive.

        The undo is itself a commit, so undo-of-undo works and history stays append-only.

        The cache refresh is required by CLAUDE.md: skipping it leaves the standing prompt serving
        facts that no longer exist on disk.

        NEVER throws; reports @{ Undone; Subject; Reason } instead.
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .EXAMPLE
        $r = Restore-GenAIMemoryPrevious
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Confirmed by the caller; failures are swallowed by design.')]
    [CmdletBinding()]
    param([string]$Root)

    $out = @{ Undone = $false; Subject = ''; Reason = '' }
    try {
        $repo = Get-GenAIMemoryPath -Scope root -Root $Root
        $log = @(Get-GenAIGitLog -RepoPath $repo)
        if ($log.Count -lt 2) { $out.Reason = 'nothing to undo'; return $out }

        $target = $log[0]
        $parent = $log[1]
        $out.Subject = (([string]$target.Message) -split "`n")[0].Trim()

        Restore-GenAIGitTree -RepoPath $repo -Id $parent.Id | Out-Null

        # Prune: the engine restores content but never deletes. Anything on disk that the restored
        # index does not know about was added after the commit we are reverting.
        $keep = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        foreach ($e in @(Read-GenAIGitIndex -RepoPath $repo)) { [void]$keep.Add([string]$e.Path) }
        foreach ($f in @(Get-ChildItem -LiteralPath $repo -Filter '*.md' -File -Recurse -ErrorAction SilentlyContinue)) {
            $rel = $f.FullName.Substring($repo.Length).TrimStart('\', '/') -replace '\\', '/'
            if (-not $keep.Contains($rel)) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
        }

        Save-GenAIMemoryHistoryPoint -Message "undo: revert $(([string]$target.Id).Substring(0,7)) ($($out.Subject))" -Root $Root | Out-Null
        Import-GenAIMemoryStore -WorkingDir ([string]$script:genAISessionWorkingDir) -Root $Root
        $out.Undone = $true
        return $out
    } catch {
        $out.Reason = $_.Exception.Message
        return $out
    }
}
```

- [ ] **Step 4: Add the `undo` verb**

In `Public/Set-GenAIMemory.ps1`, immediately before the `default` case:

```powershell
        'undo' {
            $entries = @(Get-GenAIMemoryHistory -Max 1 -Root $Root)
            if ($entries.Count -eq 0) { Write-Host "`n• No memory history yet.`n" -ForegroundColor Yellow; return }
            Write-Host "`nAbout to revert: $($entries[0].Subject)" -ForegroundColor Cyan
            $ans = Read-GenAIPrompt -Prompt 'Undo this memory change? (y/N)'
            if ([string]$ans -notmatch '^(y|yes)$') { Write-Host "`n• Kept.`n" -ForegroundColor Cyan; return }
            $r = Restore-GenAIMemoryPrevious -Root $Root
            if ($r.Undone) { Write-Host "`n• Reverted '$($r.Subject)'.`n" -ForegroundColor Green }
            else { Write-Host "`n• Nothing undone: $($r.Reason)`n" -ForegroundColor Yellow }
            return
        }
```

Add `undo` to the comment-based help, the `Register-GenAISlashCommand -Description` string, and the usage line.

- [ ] **Step 5: Run the tests, lint, commit**

```bash
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryUndo.Tests.ps1 -Output Detailed"
pwsh -NoProfile -File ./build.ps1 -Task Test
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Restore-GenAIMemoryPrevious.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Restore-GenAIMemoryPrevious.ps1 Public/Set-GenAIMemory.ps1 tests/Private.MemoryUndo.Tests.ps1
git commit -m "feat(memory): /memory undo, with the prune the engine does not do"
```

---

### Task 7: The recall-stats sidecar

**Files:**
- Create: `Private/GenAIMemoryRecallStat.ps1` (three small functions in one file — they share the file format)
- Modify: `Private/Update-GenAIRecallBlock.ps1` (touch after names are chosen)
- Modify: `Private/Invoke-GenAITuiLoop.ps1` (flush in the `finally`)
- Test: `tests/Private.MemoryRecallStat.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIMemoryPath -Scope root [-Root]`.
- Produces:
  - `Get-GenAIMemoryRecallStat [-Root <string>] -> <hashtable>` — name → `@{ LastRecalled; RecallCount }`, loaded once into `$script:GenAIRecallStats`.
  - `Update-GenAIMemoryRecallStat -Name <string[]>` — in-memory only, no IO.
  - `Save-GenAIMemoryRecallStat [-Root <string>]` — flush to `.recall-stats.json`. **Never throws.**

**This task owns the sub-project's invariant.** Recall must not write to a memory file, and must not commit. `Update-GenAIMemoryRecallStat` therefore does no IO at all; the flush happens at session close and before `/memory list`.

Unlike Sub-project C's distillation offer, flushing in the TUI loop's `finally` is correct: it is a silent, non-interactive write that should also happen when the loop unwinds from an exception.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryRecallStat.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'recall statistics' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue
        InModuleScope PowerGenAI { $script:GenAIRecallStats = $null }
    }

    It 'counts a recall in memory and persists it on flush' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Get-GenAIMemoryRecallStat -Root $R | Out-Null
            Update-GenAIMemoryRecallStat -Name @('pester-pin')
            Update-GenAIMemoryRecallStat -Name @('pester-pin')
            Save-GenAIMemoryRecallStat -Root $R
            $script:GenAIRecallStats = $null
            $reloaded = Get-GenAIMemoryRecallStat -Root $R
            $reloaded['pester-pin'].RecallCount | Should -Be 2
            $reloaded['pester-pin'].LastRecalled | Should -Not -BeNullOrEmpty
        }
    }
    It 'writes NO file until flushed' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Get-GenAIMemoryRecallStat -Root $R | Out-Null
            Update-GenAIMemoryRecallStat -Name @('pester-pin')
            $side = Join-Path (Get-GenAIMemoryPath -Scope root -Root $R) '.recall-stats.json'
            Test-Path -LiteralPath $side | Should -BeFalse
            Save-GenAIMemoryRecallStat -Root $R
            Test-Path -LiteralPath $side | Should -BeTrue
        }
    }
    It 'returns an empty table and does not throw on a corrupt sidecar' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $dir = Get-GenAIMemoryPath -Scope root -Root $R
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            'not json {{{' | Set-Content -LiteralPath (Join-Path $dir '.recall-stats.json') -Encoding UTF8
            { Get-GenAIMemoryRecallStat -Root $R } | Should -Not -Throw
            (Get-GenAIMemoryRecallStat -Root $R).Keys.Count | Should -Be 0
        }
    }
    It 'never throws when the flush fails' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Get-GenAIMemoryRecallStat -Root $R | Out-Null
            Update-GenAIMemoryRecallStat -Name @('x')
            Mock Set-Content { throw 'read-only volume' }
            { Save-GenAIMemoryRecallStat -Root $R } | Should -Not -Throw
        }
    }
}

Describe 'THE INVARIANT: recall never writes to a memory file and never commits' {
    It 'a recall changes no memory file and produces no commit' {
        InModuleScope PowerGenAI {
            $R = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $script:genAISessionWorkingDir = 'wd'
            $m = @{ Name = 'pester-pin'; Description = 'the suite needs pester five'; Type = 'project'
                    Triggers = @('pester', 'suite'); Source = 'human'
                    Created = 'c'; Updated = 'u'; Body = 'bootstrap installs pester six' }
            $p = Save-GenAIMemory -Memory $m -Scope workspace -WorkingDir 'wd' -Root $R -HistoryNote 'remember: pester-pin (workspace, human)'
            Import-GenAIMemoryStore -WorkingDir 'wd' -Root $R

            $repo = Get-GenAIMemoryPath -Scope root -Root $R
            $before = @(Get-GenAIGitLog -RepoPath $repo).Count
            $hashBefore = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash
            $mtimeBefore = (Get-Item -LiteralPath $p).LastWriteTimeUtc

            Update-GenAIRecallBlock -UserText 'what about pester and the suite?' -AssistantText ''

            (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash | Should -Be $hashBefore
            (Get-Item -LiteralPath $p).LastWriteTimeUtc | Should -Be $mtimeBefore
            @(Get-GenAIGitLog -RepoPath $repo).Count | Should -Be $before
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryRecallStat.Tests.ps1 -Output Detailed"`
Expected: FAIL — the stat functions do not exist.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/GenAIMemoryRecallStat.ps1
function Get-GenAIMemoryRecallStat {
    <#
    .SYNOPSIS
        Loads (once) the un-versioned recall statistics for the memory store.
    .DESCRIPTION
        Maps a fact name to @{ LastRecalled; RecallCount }, cached in $script:GenAIRecallStats.

        These live OUTSIDE git, in .recall-stats.json, and that is the decision the whole sub-project
        turns on: recall runs on every turn, so recording it inside the memory files would mean a
        commit per turn - thousands of meaningless commits burying the real ones, plus writes on a
        warm path Sub-project B deliberately kept cheap.

        A corrupt sidecar yields an empty table rather than an error: the stats are advisory, and a
        bad hand-edit must not break recall or /memory list.
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .EXAMPLE
        $stats = Get-GenAIMemoryRecallStat
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([string]$Root)

    if ($null -ne $script:GenAIRecallStats) { return $script:GenAIRecallStats }
    $script:GenAIRecallStats = @{}
    try {
        $p = Join-Path (Get-GenAIMemoryPath -Scope root -Root $Root) '.recall-stats.json'
        if (Test-Path -LiteralPath $p) {
            $raw = Get-Content -LiteralPath $p -Raw
            $obj = $raw | ConvertFrom-Json
            foreach ($prop in @($obj.PSObject.Properties)) {
                $script:GenAIRecallStats[$prop.Name] = @{
                    LastRecalled = [string]$prop.Value.LastRecalled
                    RecallCount  = [int]$prop.Value.RecallCount
                }
            }
        }
    } catch {
        $script:GenAIRecallStats = @{}
    }
    return $script:GenAIRecallStats
}

function Update-GenAIMemoryRecallStat {
    <#
    .SYNOPSIS
        Records that facts were recalled - IN MEMORY ONLY, no file IO.
    .DESCRIPTION
        Deliberately does no IO. This runs on the per-turn recall path, and the sub-project's
        invariant is that recall never writes to a memory file and never commits. The flush happens
        at session close and before /memory list (Save-GenAIMemoryRecallStat).
    .PARAMETER Name
        Names of the facts recalled this turn.
    .EXAMPLE
        Update-GenAIMemoryRecallStat -Name @('pester-pin')
    .NOTES
        PowerShell 7.6+. Private (not exported). No IO.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Updates in-memory module state only.')]
    [CmdletBinding()]
    param([AllowEmptyCollection()][string[]]$Name = @())

    if (@($Name).Count -eq 0) { return }
    if ($null -eq $script:GenAIRecallStats) { $script:GenAIRecallStats = @{} }
    $now = (Get-Date).ToString('s')
    foreach ($n in $Name) {
        if ([string]::IsNullOrWhiteSpace($n)) { continue }
        if (-not $script:GenAIRecallStats.ContainsKey($n)) {
            $script:GenAIRecallStats[$n] = @{ LastRecalled = $now; RecallCount = 0 }
        }
        $script:GenAIRecallStats[$n].LastRecalled = $now
        $script:GenAIRecallStats[$n].RecallCount = [int]$script:GenAIRecallStats[$n].RecallCount + 1
    }
}

function Save-GenAIMemoryRecallStat {
    <#
    .SYNOPSIS
        Flushes recall statistics to the un-versioned sidecar.
    .DESCRIPTION
        Called at session close and before /memory list renders - never on the per-turn path. The
        stats are advisory, so losing the last few on a crash is acceptable and preferable to a write
        on every turn.

        NEVER throws: failing to record a nudge statistic must not disturb an exit.
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .EXAMPLE
        Save-GenAIMemoryRecallStat
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes an advisory sidecar; failures are swallowed by design.')]
    [CmdletBinding()]
    param([string]$Root)

    try {
        if ($null -eq $script:GenAIRecallStats -or $script:GenAIRecallStats.Keys.Count -eq 0) { return }
        $dir = Get-GenAIMemoryPath -Scope root -Root $Root
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        ($script:GenAIRecallStats | ConvertTo-Json -Depth 4) |
            Set-Content -LiteralPath (Join-Path $dir '.recall-stats.json') -Encoding UTF8
    } catch {
        # An advisory statistic must never disturb an exit.
    }
}
```

- [ ] **Step 4: Wire the touch and the flush**

In `Private/Update-GenAIRecallBlock.ps1`, immediately after `$script:GenAIRecalledNames` is assigned:

```powershell
    # In-memory only - see Update-GenAIMemoryRecallStat. Recall must not write to a memory file.
    Update-GenAIMemoryRecallStat -Name @($script:GenAIRecalledNames)
```

In `Private/Invoke-GenAITuiLoop.ps1`, in the `finally` block beside `Exit-GenAITui`:

```powershell
        Save-GenAIMemoryRecallStat
```

Unlike Sub-project C's distillation offer — which had to go at the `^(exit|quit)$` branch because an interactive prompt must not fire while unwinding from an exception — this is a silent write that should happen on a crash too, so the `finally` is the right home.

- [ ] **Step 5: Run the tests, lint, commit**

```bash
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryRecallStat.Tests.ps1 -Output Detailed"
pwsh -NoProfile -File ./build.ps1 -Task Test
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIMemoryRecallStat.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/GenAIMemoryRecallStat.ps1 Private/Update-GenAIRecallBlock.ps1 Private/Invoke-GenAITuiLoop.ps1 tests/Private.MemoryRecallStat.Tests.ps1
git commit -m "feat(memory): un-versioned recall statistics"
```

---

### Task 8: Staleness in `/memory list`

**Files:**
- Create: `Private/Format-GenAIMemoryStaleness.ps1`
- Modify: `Public/Set-GenAIMemory.ps1` (the `list` branch, around lines 47-62)
- Test: `tests/Private.MemoryStaleness.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIMemoryRecallStat`, `Save-GenAIMemoryRecallStat` (Task 7).
- Produces: `Format-GenAIMemoryStaleness -Memory <hashtable> -Stats <hashtable> [-Now <datetime>] [-StaleDays <int>] -> @{ AgeText = <string>; RecallText = <string>; IsStale = <bool> }`. Pure. Default `StaleDays = 90`.

**Stale = never recalled AND not updated in 90 days.** Both conditions must hold, so a rarely-needed but occasionally-used fact is never flagged. `-Now` is injected so the tests are not time-dependent.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryStaleness.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:now = [datetime]'2026-07-27T12:00:00'
}

Describe 'Format-GenAIMemoryStaleness' {
    It 'flags a fact never recalled and older than the threshold' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            $m = @{ Name = 'old'; Updated = '2026-01-01T00:00:00' }
            $r = Format-GenAIMemoryStaleness -Memory $m -Stats @{} -Now $N
            $r.IsStale | Should -BeTrue
            $r.RecallText | Should -Match 'never'
        }
    }
    It 'does NOT flag an old fact that has been recalled' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            $m = @{ Name = 'old-but-used'; Updated = '2026-01-01T00:00:00' }
            $stats = @{ 'old-but-used' = @{ LastRecalled = '2026-07-20T00:00:00'; RecallCount = 3 } }
            (Format-GenAIMemoryStaleness -Memory $m -Stats $stats -Now $N).IsStale | Should -BeFalse
        }
    }
    It 'does NOT flag a recent fact that has never been recalled' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            $m = @{ Name = 'fresh'; Updated = '2026-07-25T00:00:00' }
            (Format-GenAIMemoryStaleness -Memory $m -Stats @{} -Now $N).IsStale | Should -BeFalse
        }
    }
    It 'reports age in days' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            $m = @{ Name = 'x'; Updated = '2026-07-17T12:00:00' }
            (Format-GenAIMemoryStaleness -Memory $m -Stats @{} -Now $N).AgeText | Should -Match '10d'
        }
    }
    It 'does not throw and is not stale when Updated is unparseable' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            $m = @{ Name = 'bad'; Updated = 'not-a-date' }
            $r = Format-GenAIMemoryStaleness -Memory $m -Stats @{} -Now $N
            $r.IsStale | Should -BeFalse
            $r.AgeText | Should -Be '?'
        }
    }
    It 'honours a custom threshold' {
        InModuleScope PowerGenAI -Parameters @{ N = $script:now } {
            param($N)
            $m = @{ Name = 'x'; Updated = '2026-07-17T12:00:00' }
            (Format-GenAIMemoryStaleness -Memory $m -Stats @{} -Now $N -StaleDays 5).IsStale | Should -BeTrue
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryStaleness.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Format-GenAIMemoryStaleness' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Format-GenAIMemoryStaleness.ps1
function Format-GenAIMemoryStaleness {
    <#
    .SYNOPSIS
        Age, last-recalled and a stale flag for one memory, for /memory list.
    .DESCRIPTION
        Pure helper (no IO). Stale means NEVER RECALLED **and** not updated within -StaleDays.

        Both conditions must hold on purpose: a fact that is rarely relevant but does get recalled is
        earning its place, and flagging it would train the user to ignore the marker. -Now is injected
        so the tests are not time-dependent.

        An unparseable Updated yields '?' and is never stale - a hand-edited date must not make a
        fact look prunable.
    .PARAMETER Memory
        A memory record (needs Name and Updated).
    .PARAMETER Stats
        The recall-statistics table from Get-GenAIMemoryRecallStat.
    .PARAMETER Now
        Reference time (defaults to now).
    .PARAMETER StaleDays
        Age threshold in days (default 90). Expected to be tuned after real use.
    .EXAMPLE
        Format-GenAIMemoryStaleness -Memory $m -Stats (Get-GenAIMemoryRecallStat)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Memory,
        [Parameter(Mandatory = $true)][hashtable]$Stats,
        [datetime]$Now = (Get-Date),
        [int]$StaleDays = 90
    )

    $updated = [datetime]::MinValue
    $parsed = [datetime]::TryParse([string]$Memory.Updated, [ref]$updated)
    $ageText = if ($parsed) { "{0}d" -f [int]($Now - $updated).TotalDays } else { '?' }

    $name = [string]$Memory.Name
    $stat = if ($Stats.ContainsKey($name)) { $Stats[$name] } else { $null }
    $count = if ($stat) { [int]$stat.RecallCount } else { 0 }
    $recallText = if ($count -gt 0) { "x$count" } else { 'never' }

    $isStale = $parsed -and $count -eq 0 -and ($Now - $updated).TotalDays -gt $StaleDays
    return @{ AgeText = $ageText; RecallText = $recallText; IsStale = [bool]$isStale }
}
```

- [ ] **Step 4: Extend the `list` branch**

In `Public/Set-GenAIMemory.ps1`, replace the `list` rendering loop with:

```powershell
            Save-GenAIMemoryRecallStat -Root $Root
            $stats = Get-GenAIMemoryRecallStat -Root $Root
            $staleCount = 0
            Write-Host "`nMemories ($($all.Count))" -ForegroundColor Cyan
            foreach ($m in $all) {
                $h = @{}
                foreach ($p in @($m.PSObject.Properties)) { $h[$p.Name] = $p.Value }
                $s = Format-GenAIMemoryStaleness -Memory $h -Stats $stats
                if ($s.IsStale) { $staleCount++ }
                $mark = if ($s.IsStale) { ' stale' } else { '' }
                Write-Host ("  {0,-28} {1,-10} {2,-10} {3,-10} {4,5} {5,-6}{6}" -f `
                    $m.Name, $m.Type, $m.Scope, $m.Source, $s.AgeText, $s.RecallText, $mark) -ForegroundColor Gray
                if (-not [string]::IsNullOrWhiteSpace([string]$m.Description)) {
                    Write-Host ("      " + [string]$m.Description) -ForegroundColor DarkGray
                }
            }
            if ($staleCount -gt 0) {
                Write-Host "`n  $staleCount never recalled and over 90 days old - review with /memory show <name>, remove with /memory rm <name>." -ForegroundColor DarkGray
            }
            Write-Host ''
            return
```

Note the `Save-` before the `Get-`: flushing first means the listing reflects this session's recalls, which is the whole point of the column.

- [ ] **Step 5: Run the tests, lint, commit**

```bash
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryStaleness.Tests.ps1 -Output Detailed"
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Memory.Tests.ps1 -Output Detailed"
pwsh -NoProfile -File ./build.ps1 -Task Test
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Format-GenAIMemoryStaleness.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Format-GenAIMemoryStaleness.ps1 Public/Set-GenAIMemory.ps1 tests/Private.MemoryStaleness.Tests.ps1
git commit -m "feat(memory): age, recall count and stale hints in /memory list"
```

---

### Task 9: Docs

**Files:**
- Modify: `README.md`, `CLAUDE.md`
- Test: the existing `tests/Docs.ReadmeCoverage.Tests.ps1` and `tests/Docs.HelpCoverage.Tests.ps1` must still pass

**Interfaces:** none (documentation only).

**Verify every claim against the shipped code**, not against this plan's prose. Where they disagree, the code wins — fix the text and report what you corrected. As in Sub-project C, `history` and `undo` are `/memory` SUBCOMMANDS, so no new slash command is registered and **the docs drift guards will NOT fire**. Nothing but diligence catches an error here.

- [ ] **Step 1: Update the `/memory` row and Memory section in `README.md`**

Add `history` and `undo` to the `/memory` row's subcommand list, and add:

```markdown
**History and undo.** Every change to the memory store is committed to a git repository at the store
root — created automatically, using PowerGenAI's own pure-PowerShell git engine, so no `git` binary
is required. `/memory history [n]` lists recent changes; `/memory undo` reverts the most recent one
after a confirm, and is itself committed so it can be undone in turn.

The repository is ordinary git: if you have the real `git` installed you can `git log`, `git diff`
or `git checkout` inside the store yourself. Set `POWERGENAI_NO_MEMORY_GIT` to turn committing off.

**Staleness.** `/memory list` shows each fact's age and how often it has been recalled, and marks a
fact `stale` when it has **never** been recalled *and* has not been updated in 90 days. Both
conditions must hold, so a fact you rarely need but do use is never flagged. Nothing is ever deleted
for you — the marker is a prompt to run `/memory rm` yourself. Recall counts are kept in
`.recall-stats.json` beside the store and are deliberately not versioned.
```

- [ ] **Step 2: Add the env var row**

```markdown
| `POWERGENAI_NO_MEMORY_GIT` | Disable committing memory changes (history/undo stop recording; reads and `/memory list` still work) |
```

- [ ] **Step 3: Update `CLAUDE.md`**

Append to the `Private/` memory paragraph:

```markdown
  History (Sub-project D): `Initialize-GenAIMemoryRepo` (idempotent git-init of the memory ROOT - one
  repo covers global/ and workspaces/, because a per-scope repo would fragment an undo spanning a
  scope move; writes a `.gitignore` for the stats sidecar) + `Save-GenAIMemoryHistoryPoint` (**the**
  commit chokepoint; SYNCS the index to disk rather than staging a caller path, because the store is
  hand-editable and a hand edit staged by nobody would be silently reverted by the next undo;
  ~200ms on a 60-fact store, human-initiated paths only) + `Get-GenAIMemoryHistory` +
  `Restore-GenAIMemoryPrevious` (undo: restore the parent tree, **PRUNE** - `Restore-GenAIGitTree`
  does NOT delete files added since, so without this undoing a creation silently does nothing - then
  commit the undo and re-run `Import-GenAIMemoryStore`) + `Remove-GenAIGitFile` (new engine helper:
  `Add-GenAIGitFile` throws on a missing file, so a deletion could not otherwise be staged).
  Recall stats: `Get-/Update-/Save-GenAIMemoryRecallStat` over an UN-VERSIONED
  `Memory\.recall-stats.json`. **Recall must never write to a memory file** - it runs every turn, so
  touching files would mean a commit per turn plus writes on the warm path B kept cheap;
  `Update-GenAIMemoryRecallStat` therefore does no IO and the flush happens in the TUI loop's
  `finally` and before `/memory list`. (Contrast C's distillation offer, which had to sit at the
  `^(exit|quit)$` branch instead because an interactive prompt must not fire while unwinding from an
  exception; a silent write should.) `Format-GenAIMemoryStaleness` (pure; stale = never recalled AND
  older than 90 days - both, so a rarely-used-but-used fact is never flagged).
```

And to the `Public/` list:

```markdown
- Memory history: `/memory history [n]` and `/memory undo` (Set-GenAIMemory) over a git repo at the
  memory store root, written by the in-repo pure-PS git engine - no git binary, IL5-safe, and the
  result is readable by real git. `POWERGENAI_NO_MEMORY_GIT` disables committing.
  Spec: `docs/superpowers/specs/2026-07-27-memory-history-d-design.md`.
```

- [ ] **Step 4: Run the guards and the full gate**

```bash
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Docs.ReadmeCoverage.Tests.ps1 -Output Detailed"
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Docs.HelpCoverage.Tests.ps1 -Output Detailed"
pwsh -NoProfile -File ./build.ps1 -Task CI
```

Expected: fully green — 0 test failures, 0 lint Errors.

- [ ] **Step 5: Commit**

```bash
git add README.md CLAUDE.md
git commit -m "docs(memory): history, undo and staleness"
```

---

## Definition of done

- `pwsh -NoProfile -File ./build.ps1 -Task CI` fully green.
- Every memory write, removal and scope move produces exactly one commit with a message naming the fact, its scope and its source.
- `/memory undo` reverses a creation (**file gone**), an edit (**body restored**) and a deletion (**file back**), refreshes the store cache, and is itself committed.
- A recall changes no memory file's hash or mtime and produces no commit.
- `.recall-stats.json` is never staged.
- `POWERGENAI_NO_MEMORY_GIT` stops committing while `/memory list` keeps working.
- Stale requires both conditions; a recalled-but-old fact is not flagged.
- No `git` binary is invoked anywhere.

## Not in this sub-project

- `/memory restore <sha>`, branches, remotes.
- Automatic pruning of stale facts — the hint is the whole feature; deletion stays a human act.
- Garbage-collecting loose objects.
- Surfacing history in the TUI beyond `/memory history`.
