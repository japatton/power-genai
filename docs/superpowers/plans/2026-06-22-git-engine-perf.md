# Git-Engine Performance Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Cut the pure-PowerShell git engine's redundant disk IO (whole-pack/idx re-reads, per-path `.gitignore` reloads) and fold in byte-identical micro-opts, with no behavior change.

**Architecture:** Add one mtime-keyed byte-cache helper and route the three pack/idx `ReadAllBytes` sites through it; load `.gitignore` rules once per status walk and thread them down with precompiled `IgnoreCase` regex; replace `BitConverter+regex` hex with `[Convert]::ToHexStringLower` and `SHA1.Create()` with static `SHA1.HashData` in the same engine files.

**Tech Stack:** PowerShell 7.6+ (.NET 9), Pester 5, PSScriptAnalyzer. Module loader dot-sources `Private/*.ps1` by glob (no manifest edit for the new file).

## Global Constraints

- PowerShell 7.6+ only; modern syntax allowed.
- All edits are `Private/` engine files + one new `Private/` file + one optional parameter on a private function. No new binaries; ships to IL5.
- File encoding UTF-8; **do not add or strip a BOM** and do not reformat or touch unrelated lines (some engine files may carry a BOM — edit text only).
- ASCII only in source/comments.
- `[Convert]::ToHexStringLower(byte[])` and `[Convert]::ToHexStringLower(byte[], int, int)` are **confirmed available** on this runtime — use them directly (no fallback).
- Behavior must be byte-for-byte preserved: object ids, index bytes, ignore verdicts unchanged. The `.gitignore` regex MUST be compiled with `[System.Text.RegularExpressions.RegexOptions]::IgnoreCase` to preserve the current case-insensitive `-match` behavior.
- Tests never hit the network or a real user repo: use `TestDrive` and existing git fixtures. `Private.GitPackIntegration.Tests.ps1` is skip-if-no-git as today.
- Lint must stay at 0 Error-severity findings (`./build.ps1 -Task Lint`).
- Per-task commits: use the exact message in each task; **no Co-Authored-By trailer** on task commits.
- Run a single test file under pwsh with:
  `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<File>.Tests.ps1 -Output Detailed"`

## Spec reference

`docs/superpowers/specs/2026-06-22-git-engine-perf-design.md` (approved).

## File Structure

- **Create** `Private/GenAIGitByteCache.ps1` — `$script:genAIGitByteCacheMaxBytes`, `$script:genAIGitByteCache`, `Get-GenAIGitFileBytesCached`, `Clear-GenAIGitByteCache`.
- **Create** `tests/Private.GitByteCache.Tests.ps1`.
- **Modify** `Private/GenAIGitPackIndex.ps1` — cached idx reads, `EnumerateFiles`, hex.
- **Modify** `Private/GenAIGitPackReader.ps1` — cached pack reads, `EnumerateFiles`, hoisted type map, hex.
- **Modify** `Private/GenAIGitCodec.ps1` — static SHA-1, hex (object id + tree entry id).
- **Modify** `Private/GenAIGitIndex.ps1` — hex (index entry id), static SHA-1 (index trailer).
- **Modify** `Private/GenAIGitIgnore.ps1` — precompiled `IgnoreCase` regex, `.IsMatch`, optional `-Rules` on `Test-GenAIGitIgnored`.
- **Modify** `Private/GenAIGitStatus.ps1` — load rules once in `Get-GenAIGitWorkingFile`, thread `-Rules`.
- **Modify** `tests/Private.GitIgnore.Tests.ps1` — add a case-insensitivity regression.

---

### Task 1: Byte-cache helper

**Files:**
- Create: `Private/GenAIGitByteCache.ps1`
- Test: `tests/Private.GitByteCache.Tests.ps1`

**Interfaces:**
- Produces: `Get-GenAIGitFileBytesCached -Path <string>` -> `byte[]`; `Clear-GenAIGitByteCache` -> `$null`; module-scoped `$script:genAIGitByteCache` (hashtable) and `$script:genAIGitByteCacheMaxBytes` (int). Consumed by Task 2.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitByteCache.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIGitFileBytesCached' {
    BeforeEach { InModuleScope PowerGenAI { Clear-GenAIGitByteCache } }

    It 'returns the file bytes' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'a.bin'
            [System.IO.File]::WriteAllBytes($p, [byte[]](1, 2, 3, 4))
            ((Get-GenAIGitFileBytesCached -Path $p) -join ',') | Should -Be '1,2,3,4'
        }
    }

    It 'returns identical content on a second read and caches the path' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'b.bin'
            [System.IO.File]::WriteAllBytes($p, [byte[]](9, 8, 7))
            $first = Get-GenAIGitFileBytesCached -Path $p
            $second = Get-GenAIGitFileBytesCached -Path $p
            ($second -join ',') | Should -Be ($first -join ',')
            $script:genAIGitByteCache.ContainsKey($p) | Should -BeTrue
        }
    }

    It 'invalidates when length changes' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'c.bin'
            [System.IO.File]::WriteAllBytes($p, [byte[]](1, 1, 1))
            [void](Get-GenAIGitFileBytesCached -Path $p)
            [System.IO.File]::WriteAllBytes($p, [byte[]](2, 2, 2, 2))
            ((Get-GenAIGitFileBytesCached -Path $p) -join ',') | Should -Be '2,2,2,2'
        }
    }

    It 'invalidates when mtime changes at equal length' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'm.bin'
            [System.IO.File]::WriteAllBytes($p, [byte[]](1, 1, 1))
            [void](Get-GenAIGitFileBytesCached -Path $p)
            [System.IO.File]::WriteAllBytes($p, [byte[]](5, 6, 7))   # same length, different bytes
            [System.IO.File]::SetLastWriteTimeUtc($p, ([datetime]'2030-01-01T00:00:00Z'))
            ((Get-GenAIGitFileBytesCached -Path $p) -join ',') | Should -Be '5,6,7'
        }
    }

    It 'returns but does not cache a file larger than the cap' {
        InModuleScope PowerGenAI {
            $saved = $script:genAIGitByteCacheMaxBytes
            try {
                $script:genAIGitByteCacheMaxBytes = 4
                $p = Join-Path $TestDrive 'big.bin'
                [System.IO.File]::WriteAllBytes($p, [byte[]](1, 2, 3, 4, 5, 6, 7, 8))
                (Get-GenAIGitFileBytesCached -Path $p).Length | Should -Be 8
                $script:genAIGitByteCache.ContainsKey($p) | Should -BeFalse
            } finally { $script:genAIGitByteCacheMaxBytes = $saved }
        }
    }

    It 'Clear-GenAIGitByteCache empties the cache' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'd.bin'
            [System.IO.File]::WriteAllBytes($p, [byte[]](5, 5))
            [void](Get-GenAIGitFileBytesCached -Path $p)
            $script:genAIGitByteCache.Count | Should -BeGreaterThan 0
            Clear-GenAIGitByteCache
            $script:genAIGitByteCache.Count | Should -Be 0
        }
    }
}
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitByteCache.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Clear-GenAIGitByteCache` / `Get-GenAIGitFileBytesCached` not recognized.

- [ ] **Step 3: Create the helper**

Create `Private/GenAIGitByteCache.ps1`:

```powershell
# Module-scoped cache of immutable git pack/idx file bytes, keyed by full path. Pack/idx content is
# immutable for a given (mtime, length), so a repack invalidates naturally. Reset on /reload.
$script:genAIGitByteCacheMaxBytes = 256MB
$script:genAIGitByteCache = @{}

function Get-GenAIGitFileBytesCached {
    <# .SYNOPSIS Read a file's bytes, caching by full path + LastWriteTimeUtc + length.
       .DESCRIPTION Returns the cached bytes when the path's mtime and length are unchanged; otherwise
       reads from disk and (if at or under the size cap) stores them. Files over the cap are returned
       uncached - identical to a direct read. No error swallowing: IO exceptions propagate.
       .NOTES PowerShell 7.6+. Private. Used by the pack reader/index to avoid re-reading whole packs. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    $info = [System.IO.FileInfo]::new($Path)
    $mtime = $info.LastWriteTimeUtc.Ticks
    $len = $info.Length
    $hit = $script:genAIGitByteCache[$Path]
    if ($hit -and $hit.Mtime -eq $mtime -and $hit.Length -eq $len) { return $hit.Bytes }
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    if ($len -le $script:genAIGitByteCacheMaxBytes) {
        $script:genAIGitByteCache[$Path] = @{ Mtime = $mtime; Length = $len; Bytes = $bytes }
    }
    return $bytes
}

function Clear-GenAIGitByteCache {
    <# .SYNOPSIS Empty the git byte cache (tests / future repo-switch hook).
       .NOTES PowerShell 7.6+. Private. #>
    [CmdletBinding()]
    param()
    $script:genAIGitByteCache = @{}
}
```

- [ ] **Step 4: Run the test and confirm it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitByteCache.Tests.ps1 -Output Detailed"`
Expected: PASS (6/6).

- [ ] **Step 5: Commit**

```bash
git add Private/GenAIGitByteCache.ps1 tests/Private.GitByteCache.Tests.ps1
git commit -m "feat: add mtime-keyed git pack/idx byte cache"
```

---

### Task 2: Route pack/idx reads through the cache (+ EnumerateFiles, type-map hoist, hex)

**Files:**
- Modify: `Private/GenAIGitPackIndex.ps1`
- Modify: `Private/GenAIGitPackReader.ps1`
- Test (run, keep green): `tests/Private.GitPackIndex.Tests.ps1`, `tests/Private.GitPackReader.Tests.ps1`, `tests/Private.GitResolve.Tests.ps1`, `tests/Private.GitPackIntegration.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIGitFileBytesCached -Path <string>` (Task 1).
- Produces: no signature changes (internal-only edits).

This is a behavior-preserving refactor; verify by keeping the covering suites green.

- [ ] **Step 1: Baseline — run the covering tests and confirm they pass**

Run each:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitPackIndex.Tests.ps1 -Output Detailed"`
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitPackReader.Tests.ps1 -Output Detailed"`
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitResolve.Tests.ps1 -Output Detailed"`
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitPackIntegration.Tests.ps1 -Output Detailed"`
Expected: PASS (GitPackIntegration may report skipped if `git` is not installed — that is acceptable).

- [ ] **Step 2: `GenAIGitPackIndex.ps1` — cache the idx read in `Find-GenAIGitPackOffset`**

Replace (line 22):

```powershell
    $idx = [System.IO.File]::ReadAllBytes($IdxPath)
```

with:

```powershell
    $idx = Get-GenAIGitFileBytesCached -Path $IdxPath
```

- [ ] **Step 3: `GenAIGitPackIndex.ps1` — `EnumerateFiles` + cached idx + hex in `Resolve-GenAIGitPackId`**

Replace (lines 65-66):

```powershell
    foreach ($idxFile in (Get-ChildItem -LiteralPath $packDir -Filter '*.idx' -File)) {
        $idx = [System.IO.File]::ReadAllBytes($idxFile.FullName)
```

with:

```powershell
    foreach ($idxPath in [System.IO.Directory]::EnumerateFiles($packDir, '*.idx')) {
        $idx = Get-GenAIGitFileBytesCached -Path $idxPath
```

Then replace (line 72):

```powershell
            $name = ([System.BitConverter]::ToString($idx, $namesStart + $m * 20, 20) -replace '-', '').ToLowerInvariant()
```

with:

```powershell
            $name = [Convert]::ToHexStringLower($idx, $namesStart + $m * 20, 20)
```

- [ ] **Step 4: `GenAIGitPackReader.ps1` — hoist the type-name map**

At the top of the file, BEFORE `function Expand-GenAIGitZlib {`, add:

```powershell
$script:genAIGitPackTypeNames = @{ 1 = 'commit'; 2 = 'tree'; 3 = 'blob'; 4 = 'tag' }

```

In `Get-GenAIGitPackObjectAt`, delete the per-call definition (line 60):

```powershell
    $typeNames = @{ 1 = 'commit'; 2 = 'tree'; 3 = 'blob'; 4 = 'tag' }
```

and replace its only use (line 70):

```powershell
        return [pscustomobject]@{ Type = $typeNames[$type]; Content = $content }
```

with:

```powershell
        return [pscustomobject]@{ Type = $script:genAIGitPackTypeNames[$type]; Content = $content }
```

- [ ] **Step 5: `GenAIGitPackReader.ps1` — hex for the ref-delta base id**

Replace (line 81):

```powershell
        $baseId = ([System.BitConverter]::ToString($Pack, $p, 20) -replace '-', '').ToLowerInvariant()
```

with:

```powershell
        $baseId = [Convert]::ToHexStringLower($Pack, $p, 20)
```

- [ ] **Step 6: `GenAIGitPackReader.ps1` — `EnumerateFiles` + cached pack in `Get-GenAIGitPackObject`**

Replace (lines 102-108):

```powershell
    foreach ($idxFile in (Get-ChildItem -LiteralPath $packDir -Filter '*.idx' -File)) {
        $offset = Find-GenAIGitPackOffset -IdxPath $idxFile.FullName -Id $Id
        if ($null -ne $offset) {
            $packPath = [System.IO.Path]::ChangeExtension($idxFile.FullName, '.pack')
            $pack = [System.IO.File]::ReadAllBytes($packPath)
            return Get-GenAIGitPackObjectAt -Pack $pack -Offset $offset -RepoPath $RepoPath -IdxPath $idxFile.FullName
        }
    }
```

with:

```powershell
    foreach ($idxPath in [System.IO.Directory]::EnumerateFiles($packDir, '*.idx')) {
        $offset = Find-GenAIGitPackOffset -IdxPath $idxPath -Id $Id
        if ($null -ne $offset) {
            $packPath = [System.IO.Path]::ChangeExtension($idxPath, '.pack')
            $pack = Get-GenAIGitFileBytesCached -Path $packPath
            return Get-GenAIGitPackObjectAt -Pack $pack -Offset $offset -RepoPath $RepoPath -IdxPath $idxPath
        }
    }
```

- [ ] **Step 7: Re-run the covering tests and confirm still green**

Run the same four commands from Step 1.
Expected: PASS (same counts; GitPackIntegration green if `git` present, else skipped). If GitPackIntegration is skipped in this environment, note it in the report — the self-hash oracle there is the strongest validation and should be run wherever `git` is available.

- [ ] **Step 8: Commit**

```bash
git add Private/GenAIGitPackIndex.ps1 Private/GenAIGitPackReader.ps1
git commit -m "perf: cache pack/idx reads; EnumerateFiles, hoisted type map, ToHexStringLower"
```

---

### Task 3: Codec + index hex / static SHA-1

**Files:**
- Modify: `Private/GenAIGitCodec.ps1`
- Modify: `Private/GenAIGitIndex.ps1`
- Test (run, keep green): `tests/Private.GitCodec.Tests.ps1`, `tests/Private.GitIndexRead.Tests.ps1`, `tests/Private.GitIndexWrite.Tests.ps1`

**Interfaces:**
- Consumes/Produces: none (internal byte-identical edits).

- [ ] **Step 1: Baseline — run the covering tests and confirm they pass**

Run:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitCodec.Tests.ps1 -Output Detailed"`
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitIndexRead.Tests.ps1 -Output Detailed"`
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitIndexWrite.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 2: `GenAIGitCodec.ps1` — static SHA-1 in `Get-GenAIGitObjectId`**

Replace (lines 17-18):

```powershell
    $sha = [System.Security.Cryptography.SHA1]::Create()
    try { $hash = $sha.ComputeHash($framed) } finally { $sha.Dispose() }
```

with:

```powershell
    $hash = [System.Security.Cryptography.SHA1]::HashData($framed)
```

- [ ] **Step 3: `GenAIGitCodec.ps1` — hex for object id and tree entry id**

Replace (line 19):

```powershell
    return ([System.BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
```

with:

```powershell
    return [Convert]::ToHexStringLower($hash)
```

Replace (line 53, in `ConvertFrom-GenAIGitTree`):

```powershell
        $id = ([System.BitConverter]::ToString($Content, $shaStart, 20) -replace '-', '').ToLowerInvariant()
```

with:

```powershell
        $id = [Convert]::ToHexStringLower($Content, $shaStart, 20)
```

- [ ] **Step 4: `GenAIGitIndex.ps1` — hex for index entry id**

Replace (line 20, in `Read-GenAIGitIndex`):

```powershell
        $id = ([System.BitConverter]::ToString($b, $p + 40, 20) -replace '-', '').ToLowerInvariant()
```

with:

```powershell
        $id = [Convert]::ToHexStringLower($b, $p + 40, 20)
```

- [ ] **Step 5: `GenAIGitIndex.ps1` — static SHA-1 for the index trailer**

In `Write-GenAIGitIndex`, the trailer hash is a one-shot `ComputeHash($body)` over a complete buffer, so it converts cleanly. Replace:

```powershell
    $shaAlg = [System.Security.Cryptography.SHA1]::Create()
    try { $trailer = $shaAlg.ComputeHash($body) } finally { $shaAlg.Dispose() }
```

with:

```powershell
    $trailer = [System.Security.Cryptography.SHA1]::HashData($body)
```

- [ ] **Step 6: Re-run the covering tests and confirm still green**

Run the three commands from Step 1.
Expected: PASS, identical counts. (These assert real object-id / index bytes, so any non-byte-identical change fails here.)

- [ ] **Step 7: Commit**

```bash
git add Private/GenAIGitCodec.ps1 Private/GenAIGitIndex.ps1
git commit -m "perf: static SHA-1 HashData and ToHexStringLower in codec/index"
```

---

### Task 4: gitignore rule-hoist + precompiled IgnoreCase regex

**Files:**
- Modify: `Private/GenAIGitIgnore.ps1`
- Modify: `Private/GenAIGitStatus.ps1`
- Test: `tests/Private.GitIgnore.Tests.ps1` (add a case), `tests/Private.GitStatus.Tests.ps1` (run, keep green)

**Interfaces:**
- Produces: `Test-GenAIGitIgnored` gains an optional `[AllowEmptyCollection()][object[]]$Rules` parameter (falls back to loading rules when not bound). `Get-GenAIGitIgnoreRule` now stores `Regex` as a compiled `[regex]` instance instead of a pattern string.

- [ ] **Step 1: Add a case-insensitivity regression test (locks current behavior)**

Append this `Describe` to `tests/Private.GitIgnore.Tests.ps1` (it passes on the current `-match` code; it must stay green through the refactor — if `IgnoreCase` is dropped it goes red):

```powershell
Describe 'Test-GenAIGitIgnored case-insensitivity (regression)' {
    It 'matches ignore patterns case-insensitively' {
        InModuleScope PowerGenAI {
            $repo = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $repo '.git') -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $repo '.gitignore') -Value 'FOO' -NoNewline
            Test-GenAIGitIgnored -RepoPath $repo -RelPath 'foo' | Should -BeTrue
            Test-GenAIGitIgnored -RepoPath $repo -RelPath 'FOO' | Should -BeTrue
        }
    }
}
```

- [ ] **Step 2: Run the gitignore tests and confirm all pass (incl. the new case)**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitIgnore.Tests.ps1 -Output Detailed"`
Expected: PASS, including the new "case-insensitivity (regression)" case (the current `-match` is case-insensitive).

- [ ] **Step 3: `GenAIGitIgnore.ps1` — store a compiled IgnoreCase regex**

In `Get-GenAIGitIgnoreRule`, replace (line 56):

```powershell
                Regex = (Convert-GenAIGitIgnoreGlob -Glob $line -Anchored:$anchored)
```

with:

```powershell
                Regex = [regex]::new((Convert-GenAIGitIgnoreGlob -Glob $line -Anchored:$anchored), [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
```

- [ ] **Step 4: `GenAIGitIgnore.ps1` — use `.IsMatch` in `Get-GenAIGitIgnoreMatch`**

Replace (line 90):

```powershell
                if ($candidate -match $r.Regex) { $matched = $true; break }
```

with:

```powershell
                if ($r.Regex.IsMatch($candidate)) { $matched = $true; break }
```

Replace (line 94):

```powershell
        elseif ($sub -match $r.Regex) { $state = -not $r.Negation }
```

with:

```powershell
        elseif ($r.Regex.IsMatch($sub)) { $state = -not $r.Negation }
```

- [ ] **Step 5: `GenAIGitIgnore.ps1` — optional `-Rules` on `Test-GenAIGitIgnored`**

Replace the param block (line 102):

```powershell
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$RelPath, [switch]$IsDir)
```

with:

```powershell
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$RelPath,
        [switch]$IsDir,
        [AllowEmptyCollection()][object[]]$Rules
    )
```

Replace (line 104):

```powershell
    $rules = Get-GenAIGitIgnoreRule -RepoPath $RepoPath
```

with:

```powershell
    $rules = if ($PSBoundParameters.ContainsKey('Rules')) { $Rules } else { Get-GenAIGitIgnoreRule -RepoPath $RepoPath }
```

- [ ] **Step 6: `GenAIGitStatus.ps1` — load rules once and thread `-Rules`**

In `Get-GenAIGitWorkingFile`, replace (line 8):

```powershell
    $hasRules = @(Get-GenAIGitIgnoreRule -RepoPath $RepoPath).Count -gt 0
```

with:

```powershell
    $rules = Get-GenAIGitIgnoreRule -RepoPath $RepoPath
    $hasRules = $rules.Count -gt 0
```

Replace (line 18):

```powershell
                if (-not $hasRules -or -not (Test-GenAIGitIgnored -RepoPath $RepoPath -RelPath $rel -IsDir)) { $stack.Push($rel) }
```

with:

```powershell
                if (-not $hasRules -or -not (Test-GenAIGitIgnored -RepoPath $RepoPath -RelPath $rel -IsDir -Rules $rules)) { $stack.Push($rel) }
```

Replace (line 20):

```powershell
                if (-not $hasRules -or -not (Test-GenAIGitIgnored -RepoPath $RepoPath -RelPath $rel)) { $result.Add($rel) }
```

with:

```powershell
                if (-not $hasRules -or -not (Test-GenAIGitIgnored -RepoPath $RepoPath -RelPath $rel -Rules $rules)) { $result.Add($rel) }
```

- [ ] **Step 7: Re-run the gitignore + status tests and confirm green**

Run:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitIgnore.Tests.ps1 -Output Detailed"`
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitStatus.Tests.ps1 -Output Detailed"`
Expected: PASS (the case-insensitivity regression still green — proving `IgnoreCase` preserved; the parity matrix unchanged).

- [ ] **Step 8: Run the FULL suite + lint (branch-wide verification)**

Run: `./build.ps1 -Task Test`
Expected: 0 failures (suite count = prior baseline + the new GitByteCache file's 6 cases + the new gitignore case).

Run: `./build.ps1 -Task Lint`
Expected: 0 Error-severity findings (pre-existing Warnings acceptable).

- [ ] **Step 9: Commit**

```bash
git add Private/GenAIGitIgnore.ps1 Private/GenAIGitStatus.ps1 tests/Private.GitIgnore.Tests.ps1
git commit -m "perf: load gitignore rules once per walk; precompiled IgnoreCase regex"
```

---

## Self-Review

**1. Spec coverage:**
- Byte cache helper (per-path, mtime+length, 256MB cap, Clear) → Task 1. ✅
- Three pack/idx read sites routed through the cache → Task 2 (Steps 2, 3, 6). ✅
- EnumerateFiles (two sites) + hoisted type map → Task 2 (Steps 3, 4, 6). ✅
- Hex via ToHexStringLower (all 5 sites: PackIndex:72, PackReader:81, Codec:19, Codec:53, Index:20) → Tasks 2-3. ✅
- Static SHA-1 (Codec object id + Index trailer, both one-shot) → Task 3 (Steps 2, 5). ✅
- gitignore precompiled IgnoreCase regex + `.IsMatch` → Task 4 (Steps 3, 4). ✅
- Optional `-Rules` on `Test-GenAIGitIgnored` + thread from `Get-GenAIGitWorkingFile` → Task 4 (Steps 5, 6). ✅
- New byte-cache tests + case-insensitivity regression → Tasks 1, 4. ✅
- Keep existing git suites green + full suite + lint → each task's verify steps + Task 4 Step 8. ✅

**2. Placeholder scan:** No TBD/"handle errors"/"similar to". Every code step shows exact before/after. ✅

**3. Type/name consistency:** `Get-GenAIGitFileBytesCached -Path` and `Clear-GenAIGitByteCache` defined in Task 1, consumed identically in Task 2. `$script:genAIGitByteCache` / `$script:genAIGitByteCacheMaxBytes` named identically across Task 1 code + tests. `$script:genAIGitPackTypeNames` defined and used in Task 2. `Test-GenAIGitIgnored -Rules` produced in Task 4 Step 5 and consumed in Step 6. `[Convert]::ToHexStringLower` form identical across all sites. ✅

## Execution Handoff

Plan complete and saved to `docs/superpowers/plans/2026-06-22-git-engine-perf.md`. Two execution options:

1. **Subagent-Driven (recommended)** — fresh subagent per task, review between tasks.
2. **Inline Execution** — execute in this session with checkpoints.

Which approach?
