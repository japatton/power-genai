# Git Engine Phase 2a — Init + Index + Add — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add the staging foundation to the pure-PowerShell git engine — `init` (repo scaffold), the git index (DIRC v2/v3 read, v2 write), and `add` (stage a working file as a blob + index entry).

**Architecture:** New `Private/` functions. `Initialize-GenAIGitRepo` writes the `.git` scaffold; `Read-GenAIGitIndex`/`Write-GenAIGitIndex` parse and emit the binary DIRC index (big-endian, 8-byte-aligned entries, SHA-1 trailer); `Add-GenAIGitFile` hashes a working file into a loose blob (via the existing `Write-GenAIGitObject`) and upserts its index entry. Loose-only writes; real git reads everything we produce.

**Tech Stack:** PowerShell 7.6+ (.NET 9), `System.Security.Cryptography.SHA1`, Pester 5. Cross-validation tests use the real `git` CLI (dev/CI) and auto-skip when absent.

## Global Constraints

- PowerShell 7.6+ (pwsh) only; modern syntax welcome.
- **Pure PowerShell + .NET BCL only — no external binary, no DLL, NO `git.exe` at RUNTIME.** (`git` is used only by tests as an oracle, never by the engine.)
- SHA-1 ids; big-endian on-disk integers (use the existing `Read-GenAIGitUInt32BE`; write via the new `Write-GenAIGitBE32`). Bytes stored as-is (no CRLF translation).
- Write only DIRC **v2**; read DIRC **v2 and v3** (v4 path-compression → clear "unsupported" throw). Index entries are sorted by path (ordinal) and 8-byte aligned with a trailing SHA-1 of the content.
- Every function takes `-RepoPath` (directory CONTAINING `.git`) explicitly. Never use `Get-Location`/ambient cwd.
- Functions return structured objects; throw clear messages on corruption/unsupported input.
- All engine code is `Private/` (ships to IL5). Tests are `tests/` (dev-only). No Public functions, no slash commands.
- Tests: Pester 5, `InModuleScope PowerGenAI`, `Import-PowerGenAIForTest`. **The engine must never call `git`/network/host.** Round-trip tests (write index → read index) run with no git. Git-cross-validation Describes are `-Skip:(-not $HasGit)` and build repos under `TestDrive` with `git -C <dir>` (never change host cwd).
- Lint each modified impl `.ps1` with PSScriptAnalyzer → 0 Errors (Warnings OK).
- File encoding UTF-8 (BOM-less is fine).
- One commit per task, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`

## Building on earlier phases (already merged)

- `Write-GenAIGitObject -RepoPath -Type -Content` → id (loose blob writer; used by `add`).
- `Read-GenAIGitUInt32BE -Bytes -Offset` → uint32 (big-endian reader; used by index read).
- `Get-GenAIGitObjectId -Type -Content` → id (tests).

## File structure

- `Private/GenAIGitInit.ps1` — Task 1: `Initialize-GenAIGitRepo`.
- `Private/GenAIGitIndex.ps1` — Task 2 (read) then Task 3 (write helpers appended).
- `Private/GenAIGitAdd.ps1` — Task 4: `Add-GenAIGitFile`.

Tests: `tests/Private.GitInit.Tests.ps1`, `tests/Private.GitIndexRead.Tests.ps1`, `tests/Private.GitIndexWrite.Tests.ps1`, `tests/Private.GitAdd.Tests.ps1`.

---

### Task 1: `Initialize-GenAIGitRepo` (init)

**Files:**
- Create: `Private/GenAIGitInit.ps1`
- Test: `tests/Private.GitInit.Tests.ps1`

**Interfaces:**
- Consumes: nothing.
- Produces: `Initialize-GenAIGitRepo -RepoPath <dir> [-DefaultBranch <name='main'>]` → `$null`. Creates `<RepoPath>/.git/{objects,refs/heads,refs/tags}`, `HEAD` = `ref: refs/heads/<DefaultBranch>\n`, and a minimal `config`. Idempotent: returns without change if `.git/HEAD` already exists.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitInit.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Initialize-GenAIGitRepo' {
    It 'creates the .git scaffold with a symbolic HEAD' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            (Test-Path (Join-Path $repo '.git\objects')) | Should -BeTrue
            (Test-Path (Join-Path $repo '.git\refs\heads')) | Should -BeTrue
            (Get-Content -LiteralPath (Join-Path $repo '.git\HEAD') -Raw).Trim() | Should -Be 'ref: refs/heads/main'
        }
    }
    It 'is idempotent (does not clobber an existing HEAD)' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            Set-Content -Path (Join-Path $repo '.git\HEAD') -Value 'ref: refs/heads/custom' -NoNewline
            Initialize-GenAIGitRepo -RepoPath $repo
            (Get-Content -LiteralPath (Join-Path $repo '.git\HEAD') -Raw).Trim() | Should -Be 'ref: refs/heads/custom'
        }
    }
}

Describe 'Initialize-GenAIGitRepo cross-checks with git' -Skip:(-not $HasGit) {
    It 'produces a repo real git accepts' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            (git -C $repo rev-parse --is-inside-work-tree 2>$null) | Should -Be 'true'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitInit.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitInit.ps1`:

```powershell
function Initialize-GenAIGitRepo {
    <# .SYNOPSIS Create a minimal .git scaffold (objects, refs, symbolic HEAD, config). Idempotent. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [string]$DefaultBranch = 'main')
    $git = Join-Path $RepoPath '.git'
    if (Test-Path -LiteralPath (Join-Path $git 'HEAD')) { return }
    New-Item -ItemType Directory -Path (Join-Path $git 'objects') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $git 'refs\heads') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $git 'refs\tags') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $git 'HEAD'), "ref: refs/heads/$DefaultBranch`n")
    $config = "[core]`n`trepositoryformatversion = 0`n`tfilemode = false`n`tbare = false`n"
    [System.IO.File]::WriteAllText((Join-Path $git 'config'), $config)
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitInit.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitInit.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: 0 Errors.

- [ ] **Step 6: Commit**

```
git add Private/GenAIGitInit.ps1 tests/Private.GitInit.Tests.ps1
git commit -m "feat: git repo init (.git scaffold)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: Index read (`Read-GenAIGitIndex`)

**Files:**
- Create: `Private/GenAIGitIndex.ps1`
- Test: `tests/Private.GitIndexRead.Tests.ps1`

**Interfaces:**
- Consumes: `Read-GenAIGitUInt32BE` (Phase 1b).
- Produces: `Read-GenAIGitIndex -RepoPath <dir>` → `object[]` of `pscustomobject @{ Path<string>; Mode<string octal e.g. '100644'>; Id<40hex>; Size<int>; Stage<int> }`, in file order. Returns `@()` if no index file. Throws on a non-DIRC file or index version ≠ 2/3.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitIndexRead.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Read-GenAIGitIndex' {
    It 'returns @() when there is no index' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path (Join-Path $repo '.git') -Force | Out-Null
            @(Read-GenAIGitIndex -RepoPath $repo).Count | Should -Be 0
        }
    }
}

Describe 'Read-GenAIGitIndex cross-checks with git' -Skip:(-not $HasGit) {
    It 'parses a git-written index matching git ls-files --stage' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            git -C $repo init -q
            git -C $repo config user.email 'a@x' ; git -C $repo config user.name 'A'
            Set-Content (Join-Path $repo 'a.txt') 'alpha'
            New-Item -ItemType Directory -Path (Join-Path $repo 'sub') -Force | Out-Null
            Set-Content (Join-Path $repo 'sub\b.txt') 'beta beta beta'
            git -C $repo add -A
            # git ls-files --stage -> "<mode> <sha> <stage>\t<path>"
            $expected = @{}
            foreach ($line in (git -C $repo ls-files --stage)) {
                if ($line -match '^(\d+)\s+([0-9a-f]{40})\s+(\d)\t(.+)$') {
                    $expected[$Matches[4]] = @{ Mode = $Matches[1]; Id = $Matches[2]; Stage = [int]$Matches[3] }
                }
            }
            $entries = @(Read-GenAIGitIndex -RepoPath $repo)
            $entries.Count | Should -Be $expected.Count
            foreach ($e in $entries) {
                $exp = $expected[$e.Path]
                $exp | Should -Not -BeNullOrEmpty
                $e.Mode | Should -Be $exp.Mode
                $e.Id | Should -Be $exp.Id
                $e.Stage | Should -Be $exp.Stage
            }
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitIndexRead.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitIndex.ps1`:

```powershell
function Read-GenAIGitIndex {
    <# .SYNOPSIS Parse the git index (DIRC v2/v3) into @{ Path; Mode; Id; Size; Stage } entries. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath)
    $file = Join-Path $RepoPath '.git\index'
    if (-not (Test-Path -LiteralPath $file)) { return @() }
    $b = [System.IO.File]::ReadAllBytes($file)
    if (-not ($b[0] -eq 0x44 -and $b[1] -eq 0x49 -and $b[2] -eq 0x52 -and $b[3] -eq 0x43)) {
        throw "Not a git index (missing DIRC signature): $file"
    }
    $version = Read-GenAIGitUInt32BE -Bytes $b -Offset 4
    if ($version -ne 2 -and $version -ne 3) { throw "Unsupported index version $version (only v2/v3)." }
    $count = Read-GenAIGitUInt32BE -Bytes $b -Offset 8
    $p = 12
    $entries = [System.Collections.Generic.List[object]]::new()
    for ($e = 0; $e -lt $count; $e++) {
        $start = $p
        $mode = Read-GenAIGitUInt32BE -Bytes $b -Offset ($p + 24)
        $size = Read-GenAIGitUInt32BE -Bytes $b -Offset ($p + 36)
        $id = ([System.BitConverter]::ToString($b, $p + 40, 20) -replace '-', '').ToLowerInvariant()
        $flags = ([int]$b[$p + 60] -shl 8) -bor [int]$b[$p + 61]
        $stage = ($flags -shr 12) -band 3
        $pathStart = $p + 62
        if ($version -ge 3 -and ($flags -band 0x4000)) { $pathStart += 2 }   # extended flags (v3)
        $nul = $pathStart
        while ($nul -lt $b.Length -and $b[$nul] -ne 0) { $nul++ }
        $path = [System.Text.Encoding]::UTF8.GetString($b, $pathStart, $nul - $pathStart)
        $contentLen = $nul - $start
        $p = $start + $contentLen + (8 - ($contentLen % 8))   # 8-byte align (>=1 NUL pad)
        $entries.Add([pscustomobject]@{
            Path = $path; Mode = [System.Convert]::ToString($mode, 8); Id = $id; Size = [int]$size; Stage = $stage
        })
    }
    return $entries.ToArray()
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitIndexRead.Tests.ps1 -Output Detailed"`
Expected: PASS (run where git is available so the cross-check executes).

- [ ] **Step 5: Lint**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitIndex.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: 0 Errors.

- [ ] **Step 6: Commit**

```
git add Private/GenAIGitIndex.ps1 tests/Private.GitIndexRead.Tests.ps1
git commit -m "feat: git index reader (DIRC v2/v3)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: Index write (`Write-GenAIGitIndex`)

**Files:**
- Modify: `Private/GenAIGitIndex.ps1` (append two functions)
- Test: `tests/Private.GitIndexWrite.Tests.ps1`

**Interfaces:**
- Consumes: `Read-GenAIGitIndex` (Task 2, for round-trip tests).
- Produces:
  - `Write-GenAIGitBE32 -Writer <BinaryWriter> -Value <uint32>` → writes 4 big-endian bytes.
  - `Write-GenAIGitIndex -RepoPath <dir> -Entries <object[]>` → `$null`. Writes a DIRC v2 index from entries `@{ Path; Mode<octal string>; Id<40hex>; Size<int> }` (Stage assumed 0; ctime/mtime/dev/ino/uid/gid written as 0). Entries are sorted by `Path` ordinal, 8-byte aligned, with a trailing SHA-1 over the content. A read-back via `Read-GenAIGitIndex` returns the same Path/Mode/Id/Size set.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitIndexWrite.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Write-GenAIGitIndex round-trip (no git)' {
    It 'writes entries that read back identically' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path (Join-Path $repo '.git') -Force | Out-Null
            $entries = @(
                [pscustomobject]@{ Path = 'sub/b.txt'; Mode = '100644'; Id = ('1' * 40); Size = 14 }
                [pscustomobject]@{ Path = 'a.txt';     Mode = '100644'; Id = ('2' * 40); Size = 5 }
            )
            Write-GenAIGitIndex -RepoPath $repo -Entries $entries
            $read = @(Read-GenAIGitIndex -RepoPath $repo)
            $read.Count | Should -Be 2
            # sorted by path ordinal: 'a.txt' before 'sub/b.txt'
            $read[0].Path | Should -Be 'a.txt'
            $read[0].Id | Should -Be ('2' * 40)
            $read[0].Size | Should -Be 5
            $read[1].Path | Should -Be 'sub/b.txt'
            $read[1].Mode | Should -Be '100644'
        }
    }
}

Describe 'Write-GenAIGitIndex cross-checks with git' -Skip:(-not $HasGit) {
    It 'writes an index git ls-files can read' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            git -C $repo init -q
            git -C $repo config user.email 'a@x' ; git -C $repo config user.name 'A'
            Set-Content (Join-Path $repo 'a.txt') 'alpha'
            $blob = git -C $repo hash-object -w (Join-Path $repo 'a.txt')
            $entries = @([pscustomobject]@{ Path = 'a.txt'; Mode = '100644'; Id = $blob.Trim(); Size = 5 })
            Write-GenAIGitIndex -RepoPath $repo -Entries $entries
            (git -C $repo ls-files) | Should -Contain 'a.txt'
            (git -C $repo ls-files --stage) | Should -Match "100644 $($blob.Trim()) 0\s+a\.txt"
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitIndexWrite.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not recognized.

- [ ] **Step 3: Append the implementation to `Private/GenAIGitIndex.ps1`**

Add these two functions to the END of `Private/GenAIGitIndex.ps1`:

```powershell
function Write-GenAIGitBE32 {
    <# .SYNOPSIS Write a uint32 as 4 big-endian bytes to a BinaryWriter. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][System.IO.BinaryWriter]$Writer, [Parameter(Mandatory)][uint32]$Value)
    $Writer.Write([byte](($Value -shr 24) -band 0xFF))
    $Writer.Write([byte](($Value -shr 16) -band 0xFF))
    $Writer.Write([byte](($Value -shr 8) -band 0xFF))
    $Writer.Write([byte]($Value -band 0xFF))
}

function Write-GenAIGitIndex {
    <# .SYNOPSIS Write a DIRC v2 index from @{ Path; Mode; Id; Size } entries (sorted, aligned, SHA-1 trailer). #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [object[]]$Entries = @())
    $sorted = [System.Collections.Generic.List[object]]::new()
    foreach ($en in $Entries) { $sorted.Add($en) }
    $sorted.Sort([System.Comparison[object]] { param($a, $b) [string]::CompareOrdinal($a.Path, $b.Path) })

    $ms = [System.IO.MemoryStream]::new()
    $bw = [System.IO.BinaryWriter]::new($ms)
    try {
        $bw.Write([byte[]]@(0x44, 0x49, 0x52, 0x43))   # 'DIRC'
        Write-GenAIGitBE32 -Writer $bw -Value 2
        Write-GenAIGitBE32 -Writer $bw -Value ([uint32]$sorted.Count)
        foreach ($en in $sorted) {
            $pathBytes = [System.Text.Encoding]::UTF8.GetBytes($en.Path)
            Write-GenAIGitBE32 -Writer $bw -Value 0   # ctime sec
            Write-GenAIGitBE32 -Writer $bw -Value 0   # ctime nsec
            Write-GenAIGitBE32 -Writer $bw -Value 0   # mtime sec
            Write-GenAIGitBE32 -Writer $bw -Value 0   # mtime nsec
            Write-GenAIGitBE32 -Writer $bw -Value 0   # dev
            Write-GenAIGitBE32 -Writer $bw -Value 0   # ino
            Write-GenAIGitBE32 -Writer $bw -Value ([uint32][System.Convert]::ToInt32($en.Mode, 8))   # mode
            Write-GenAIGitBE32 -Writer $bw -Value 0   # uid
            Write-GenAIGitBE32 -Writer $bw -Value 0   # gid
            Write-GenAIGitBE32 -Writer $bw -Value ([uint32]$en.Size)   # size
            $sha = New-Object byte[] 20
            for ($k = 0; $k -lt 20; $k++) { $sha[$k] = [Convert]::ToByte($en.Id.Substring($k * 2, 2), 16) }
            $bw.Write($sha)
            $nameLen = [Math]::Min($pathBytes.Length, 0x0FFF)
            $bw.Write([byte](($nameLen -shr 8) -band 0xFF))
            $bw.Write([byte]($nameLen -band 0xFF))
            $bw.Write($pathBytes)
            $contentLen = 62 + $pathBytes.Length
            $bw.Write((New-Object byte[] (8 - ($contentLen % 8))))   # 8-byte align (>=1 NUL)
        }
        $bw.Flush()
        $body = $ms.ToArray()
    } finally { $bw.Dispose(); $ms.Dispose() }

    $shaAlg = [System.Security.Cryptography.SHA1]::Create()
    try { $trailer = $shaAlg.ComputeHash($body) } finally { $shaAlg.Dispose() }
    $all = New-Object byte[] ($body.Length + 20)
    [Array]::Copy($body, 0, $all, 0, $body.Length)
    [Array]::Copy($trailer, 0, $all, $body.Length, 20)
    [System.IO.File]::WriteAllBytes((Join-Path $RepoPath '.git\index'), $all)
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitIndexWrite.Tests.ps1 -Output Detailed"`
Expected: PASS (round-trip always; git cross-check where git present).

- [ ] **Step 5: Lint**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitIndex.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: 0 Errors.

- [ ] **Step 6: Commit**

```
git add Private/GenAIGitIndex.ps1 tests/Private.GitIndexWrite.Tests.ps1
git commit -m "feat: git index writer (DIRC v2)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 4: `Add-GenAIGitFile` (stage)

**Files:**
- Create: `Private/GenAIGitAdd.ps1`
- Test: `tests/Private.GitAdd.Tests.ps1`

**Interfaces:**
- Consumes: `Write-GenAIGitObject` (Phase 1a), `Read-GenAIGitIndex`/`Write-GenAIGitIndex` (Tasks 2-3).
- Produces: `Add-GenAIGitFile -RepoPath <dir> -Path <string[]>` → `$null`. For each relative path: read the working file bytes, write a loose blob, and upsert an index entry `@{ Path; Mode='100644'; Id; Size }` (path stored with forward slashes). Other existing entries are preserved. Writes the index once.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitAdd.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Add-GenAIGitFile' {
    It 'stages a working file as a blob + index entry' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "hello`n")
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            $entries = @(Read-GenAIGitIndex -RepoPath $repo)
            $entries.Count | Should -Be 1
            $entries[0].Path | Should -Be 'a.txt'
            $entries[0].Mode | Should -Be '100644'
            $entries[0].Id | Should -Be 'ce013625030ba8dba906f756967f9e9ca394464a'
            (Test-Path (Join-Path $repo '.git\objects\ce\013625030ba8dba906f756967f9e9ca394464a')) | Should -BeTrue
        }
    }
    It 'preserves earlier entries when adding another file' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'aaa')
            [System.IO.File]::WriteAllText((Join-Path $repo 'b.txt'), 'bbb')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            Add-GenAIGitFile -RepoPath $repo -Path 'b.txt'
            (@(Read-GenAIGitIndex -RepoPath $repo).Path | Sort-Object) | Should -Be @('a.txt', 'b.txt')
        }
    }
}

Describe 'Add-GenAIGitFile cross-checks with git' -Skip:(-not $HasGit) {
    It 'stages a file git status sees, with git-identical blob id' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "hello world`n")
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            $gitId = (git -C $repo hash-object (Join-Path $repo 'a.txt')).Trim()
            (@(Read-GenAIGitIndex -RepoPath $repo)[0].Id) | Should -Be $gitId
            (git -C $repo status --porcelain) | Should -Match 'A  a\.txt'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitAdd.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitAdd.ps1`:

```powershell
function Add-GenAIGitFile {
    <# .SYNOPSIS Stage working file(s): write a loose blob and upsert the index entry (mode 100644). #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string[]]$Path)
    $byPath = [ordered]@{}
    foreach ($existing in (Read-GenAIGitIndex -RepoPath $RepoPath)) { $byPath[$existing.Path] = $existing }
    foreach ($rel in $Path) {
        $full = Join-Path $RepoPath $rel
        $bytes = [System.IO.File]::ReadAllBytes($full)
        $id = Write-GenAIGitObject -RepoPath $RepoPath -Type 'blob' -Content $bytes
        $key = ($rel -replace '\\', '/')
        $byPath[$key] = [pscustomobject]@{ Path = $key; Mode = '100644'; Id = $id; Size = $bytes.Length }
    }
    Write-GenAIGitIndex -RepoPath $RepoPath -Entries @($byPath.Values)
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitAdd.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Verify module load + full suite**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; `$r = Invoke-Pester -Path ./tests -Output None -PassThru; 'PASSED=' + `$r.PassedCount + ' FAILED=' + `$r.FailedCount"` → `FAILED=0`.

- [ ] **Step 6: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitAdd.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/GenAIGitAdd.ps1 tests/Private.GitAdd.Tests.ps1
git commit -m "feat: git add (stage a working file as blob + index entry)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Notes for the implementer

- Run on a machine WITH git so the cross-validation Describes execute; the round-trip index test runs regardless.
- The engine code must NEVER call `git` — only tests do.
- DIRC entry alignment: content length (from the entry start through the path, no trailing NUL) is `62 + pathBytes` (no extended flags); pad with `8 - (contentLen % 8)` NUL bytes (always 1-8, keeping the name NUL-terminated and the entry 8-aligned). Use big-endian for every multi-byte integer.
- Write index ids are stored as raw 20 bytes; modes are octal strings (`'100644'`) in our object model, converted with `[Convert]::ToInt32($mode, 8)` / `[Convert]::ToString($mode, 8)`.
- `Add-GenAIGitFile` stores paths with forward slashes (git's on-disk convention) even though `Join-Path` uses backslashes to read the file.
- Do not touch files other than those named per task.
