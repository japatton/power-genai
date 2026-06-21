# Git Engine Phase 1b — Packfile Reading — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Extend the pure-PowerShell git engine to read packfiles — `.idx` v2 lookup, `.pack` object decoding, and ofs/ref-delta resolution — so it can read existing real-git repositories (including this one), then wire packs into `Get-GenAIGitObject`/`Resolve-GenAIGitId`.

**Architecture:** New `Private/` functions parse the pack index (big-endian, fanout + binary search) to map an id → byte offset, decode a pack object at an offset (varint type/size header, `ZLibStream` inflate), and resolve ofs-delta/ref-delta chains by recursively reading the base and applying copy/insert instructions. The existing resolver gains a packfile fallback after the loose-store miss. Read-only; we never write packfiles.

**Tech Stack:** PowerShell 7.6+ (.NET 9), `System.IO.Compression.ZLibStream`, Pester 5. Cross-validation tests use the real `git` CLI (present on dev/CI) and auto-skip when it is absent.

## Global Constraints

- PowerShell 7.6+ (pwsh) only; modern syntax welcome.
- **Pure PowerShell + .NET BCL only — no external binary, no DLL, no `git.exe` at RUNTIME.** (`git` is used only by tests as a correctness oracle, never by the engine.)
- SHA-1 object ids only. Read-only: parse `.idx` v2 + `.pack`; resolve ofs-delta and ref-delta. We never write packfiles.
- Every function takes `-RepoPath` (the directory CONTAINING `.git`) or an explicit `.idx`/pack path. Never use `Get-Location`/ambient cwd.
- Functions return structured objects; throw with a clear message on corruption/unsupported input (e.g. idx version ≠ 2).
- All engine code is `Private/` (ships to IL5). Tests are `tests/` (dev-only). No Public functions, no slash commands.
- Tests: Pester 5, `InModuleScope PowerGenAI`, import via `Import-PowerGenAIForTest`. **The engine code must never call `git`/network/host.** Tests MAY invoke the real `git` CLI as an oracle, but every such Describe is `-Skip:(-not $HasGit)` so the suite stays green where git is absent. Test repos are built under `TestDrive` with `git -C <dir>` (never change the host cwd).
- Lint each modified impl `.ps1` with PSScriptAnalyzer → 0 Errors (Warnings OK).
- File encoding UTF-8 (BOM-less is fine).
- One commit per task, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`

## Building on Phase 1a (already merged)

These functions exist and must not be broken:
- `Get-GenAIGitObjectId -Type <string> -Content <byte[]>` → 40-hex id (used by tests as a round-trip oracle).
- `Read-GenAIGitLooseObject -RepoPath <dir> -Id <40hex>` → `@{ Type; Content }` or `$null` (ref-delta base fallback).
- `Resolve-GenAIGitId` / `Get-GenAIGitObject` in `Private/GenAIGitResolve.ps1` — Task 3 extends these (the file currently has a `# Phase 1b extension point: search packfiles here before failing.` comment in `Get-GenAIGitObject`).

## File structure

- `Private/GenAIGitPackIndex.ps1` — Task 1: big-endian readers, `.idx` v2 offset lookup, pack prefix scan.
- `Private/GenAIGitPackReader.ps1` — Task 2: zlib-expand, delta application, pack object decode, `Get-GenAIGitPackObject`.
- `Private/GenAIGitResolve.ps1` — Task 3: MODIFY to add the packfile fallback.

Tests: `tests/Private.GitPackIndex.Tests.ps1`, `tests/Private.GitPackReader.Tests.ps1`, `tests/Private.GitPackIntegration.Tests.ps1`.

## Why this testing approach

Packfiles are produced by real git; the honest correctness oracle is real git. Each test builds a packed repo under `TestDrive`, then asserts engine output against git. The strongest assertion is **content integrity by self-hash**: read a packed object, then `Get-GenAIGitObjectId -Type $o.Type -Content $o.Content` must equal the id git assigned — proving the decompressed/delta-resolved bytes are exact, with no dependency on git's display formatting. These Describes skip when git is absent; on dev/CI (where the suite actually runs) git is always present.

---

### Task 1: Pack index lookup (`.idx` v2)

**Files:**
- Create: `Private/GenAIGitPackIndex.ps1`
- Test: `tests/Private.GitPackIndex.Tests.ps1`

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `Read-GenAIGitUInt32BE -Bytes <byte[]> -Offset <int>` → `[uint32]` (big-endian).
  - `Read-GenAIGitUInt64BE -Bytes <byte[]> -Offset <int>` → `[uint64]` (big-endian).
  - `Find-GenAIGitPackOffset -IdxPath <path> -Id <40hex>` → `[long]` byte offset of the object in the `.pack`, or `$null` if not in this index. Throws on a non-v2 idx.
  - `Resolve-GenAIGitPackId -RepoPath <dir> -Prefix <hex 4-40>` → `string[]` of full ids in any pack index whose names start with `Prefix` (possibly empty).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitPackIndex.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Pack idx offset lookup' -Skip:(-not $HasGit) {
    BeforeAll {
        $repo = Join-Path $TestDrive 'idxrepo'
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        git -C $repo init -q
        git -C $repo config user.email 'a@x' ; git -C $repo config user.name 'A'
        Set-Content (Join-Path $repo 'a.txt') 'hello world'
        git -C $repo add -A ; git -C $repo commit -qm first
        git -C $repo repack -adq
        $script:Repo = $repo
        $script:Idx = (Get-ChildItem (Join-Path $repo '.git\objects\pack') -Filter '*.idx')[0].FullName
        $script:Ids = @(git -C $repo cat-file --batch-all-objects --batch-check='%(objectname)')
    }
    It 'finds a non-null offset for every packed object id' {
        InModuleScope PowerGenAI -Parameters @{ Idx = $script:Idx; Ids = $script:Ids } {
            param($Idx, $Ids)
            $Ids.Count | Should -BeGreaterThan 0
            foreach ($id in $Ids) {
                Find-GenAIGitPackOffset -IdxPath $Idx -Id $id | Should -Not -BeNullOrEmpty
            }
        }
    }
    It 'returns $null for an absent id' {
        InModuleScope PowerGenAI -Parameters @{ Idx = $script:Idx } {
            param($Idx)
            Find-GenAIGitPackOffset -IdxPath $Idx -Id ('f' * 40) | Should -BeNullOrEmpty
        }
    }
    It 'resolves an abbreviated packed id to its full id' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo; Ids = $script:Ids } {
            param($Repo, $Ids)
            $full = $Ids[0]
            @(Resolve-GenAIGitPackId -RepoPath $Repo -Prefix $full.Substring(0, 10)) | Should -Contain $full
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitPackIndex.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not recognized (or all skipped if git is unavailable; the implementer must run where git IS available so these execute).

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitPackIndex.ps1`:

```powershell
function Read-GenAIGitUInt32BE {
    <# .SYNOPSIS Read a big-endian uint32 from a byte array. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][byte[]]$Bytes, [Parameter(Mandatory)][int]$Offset)
    return ([uint32]$Bytes[$Offset] -shl 24) -bor ([uint32]$Bytes[$Offset + 1] -shl 16) -bor `
           ([uint32]$Bytes[$Offset + 2] -shl 8) -bor [uint32]$Bytes[$Offset + 3]
}

function Read-GenAIGitUInt64BE {
    <# .SYNOPSIS Read a big-endian uint64 from a byte array. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][byte[]]$Bytes, [Parameter(Mandatory)][int]$Offset)
    $hi = Read-GenAIGitUInt32BE -Bytes $Bytes -Offset $Offset
    $lo = Read-GenAIGitUInt32BE -Bytes $Bytes -Offset ($Offset + 4)
    return ([uint64]$hi -shl 32) -bor [uint64]$lo
}

function Find-GenAIGitPackOffset {
    <# .SYNOPSIS Look up an object id in a pack .idx (v2); return its .pack byte offset or $null. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$IdxPath, [Parameter(Mandatory)][string]$Id)
    $idx = [System.IO.File]::ReadAllBytes($IdxPath)
    if (-not ($idx[0] -eq 0xFF -and $idx[1] -eq 0x74 -and $idx[2] -eq 0x4F -and $idx[3] -eq 0x63)) {
        throw "Unsupported pack index (expected v2 magic): $IdxPath"
    }
    if ((Read-GenAIGitUInt32BE -Bytes $idx -Offset 4) -ne 2) {
        throw "Unsupported pack index version (only v2): $IdxPath"
    }
    $id = $Id.ToLowerInvariant()
    $fanoutStart = 8
    $namesStart = $fanoutStart + 256 * 4
    $n = Read-GenAIGitUInt32BE -Bytes $idx -Offset ($fanoutStart + 255 * 4)
    $first = [Convert]::ToByte($id.Substring(0, 2), 16)
    $lo = if ($first -eq 0) { 0 } else { Read-GenAIGitUInt32BE -Bytes $idx -Offset ($fanoutStart + ($first - 1) * 4) }
    $hi = Read-GenAIGitUInt32BE -Bytes $idx -Offset ($fanoutStart + $first * 4)
    $target = New-Object byte[] 20
    for ($k = 0; $k -lt 20; $k++) { $target[$k] = [Convert]::ToByte($id.Substring($k * 2, 2), 16) }
    $found = -1
    while ($lo -lt $hi) {
        $mid = [int](($lo + $hi) / 2)
        $p = $namesStart + $mid * 20
        $cmp = 0
        for ($k = 0; $k -lt 20; $k++) { $d = $idx[$p + $k] - $target[$k]; if ($d -ne 0) { $cmp = $d; break } }
        if ($cmp -eq 0) { $found = $mid; break }
        elseif ($cmp -lt 0) { $lo = $mid + 1 } else { $hi = $mid }
    }
    if ($found -lt 0) { return $null }
    $offTableStart = $namesStart + $n * 20 + $n * 4   # after 20-byte names + 4-byte CRCs
    $offRaw = Read-GenAIGitUInt32BE -Bytes $idx -Offset ($offTableStart + $found * 4)
    if (($offRaw -band 0x80000000) -eq 0) { return [long]$offRaw }
    $largeStart = $offTableStart + $n * 4
    $largeIdx = $offRaw -band 0x7FFFFFFF
    return [long](Read-GenAIGitUInt64BE -Bytes $idx -Offset ($largeStart + $largeIdx * 8))
}

function Resolve-GenAIGitPackId {
    <# .SYNOPSIS Return all full ids in any pack index whose names start with Prefix. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Prefix)
    $prefix = $Prefix.ToLowerInvariant()
    $packDir = Join-Path $RepoPath '.git\objects\pack'
    if (-not (Test-Path -LiteralPath $packDir)) { return @() }
    $first = [Convert]::ToByte($prefix.Substring(0, 2), 16)
    $found = [System.Collections.Generic.List[string]]::new()
    foreach ($idxFile in (Get-ChildItem -LiteralPath $packDir -Filter '*.idx' -File)) {
        $idx = [System.IO.File]::ReadAllBytes($idxFile.FullName)
        if (-not ($idx[0] -eq 0xFF -and (Read-GenAIGitUInt32BE -Bytes $idx -Offset 4) -eq 2)) { continue }
        $fanoutStart = 8; $namesStart = $fanoutStart + 256 * 4
        $lo = if ($first -eq 0) { 0 } else { Read-GenAIGitUInt32BE -Bytes $idx -Offset ($fanoutStart + ($first - 1) * 4) }
        $hi = Read-GenAIGitUInt32BE -Bytes $idx -Offset ($fanoutStart + $first * 4)
        for ($m = $lo; $m -lt $hi; $m++) {
            $name = ([System.BitConverter]::ToString($idx, $namesStart + $m * 20, 20) -replace '-', '').ToLowerInvariant()
            if ($name.StartsWith($prefix)) { $found.Add($name) }
        }
    }
    return $found.ToArray()
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitPackIndex.Tests.ps1 -Output Detailed"`
Expected: PASS (3 tests; run on a machine WITH git so they execute, not skip).

- [ ] **Step 5: Lint**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitPackIndex.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: 0 Errors.

- [ ] **Step 6: Commit**

```
git add Private/GenAIGitPackIndex.ps1 tests/Private.GitPackIndex.Tests.ps1
git commit -m "feat: pack index (.idx v2) offset lookup + prefix scan" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: Pack object decode + delta resolution

**Files:**
- Create: `Private/GenAIGitPackReader.ps1`
- Test: `tests/Private.GitPackReader.Tests.ps1`

**Interfaces:**
- Consumes: `Find-GenAIGitPackOffset` (Task 1), `Read-GenAIGitLooseObject` (Phase 1a, ref-delta base fallback), `Get-GenAIGitObjectId` (Phase 1a, used by tests).
- Produces:
  - `Expand-GenAIGitZlib -Buffer <byte[]> -Offset <int> -ExpectedSize <int>` → `[byte[]]` (inflate exactly `ExpectedSize` bytes from a zlib stream starting at `Offset`).
  - `Invoke-GenAIGitDelta -Base <byte[]> -Delta <byte[]>` → `[byte[]]` (apply a git delta; throws on a 0x00 opcode or size mismatch).
  - `Get-GenAIGitPackObjectAt -Pack <byte[]> -Offset <long> -RepoPath <dir> -IdxPath <path>` → `pscustomobject @{ Type; Content }` (decode the object at a pack offset, resolving ofs/ref deltas recursively).
  - `Get-GenAIGitPackObject -RepoPath <dir> -Id <40hex>` → `pscustomobject @{ Type; Content }` or `$null` (search every pack in the repo).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitPackReader.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Packfile object reading' -Skip:(-not $HasGit) {
    BeforeAll {
        $repo = Join-Path $TestDrive 'packrepo'
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        git -C $repo init -q
        git -C $repo config user.email 'a@x' ; git -C $repo config user.name 'A'
        Set-Content (Join-Path $repo 'big.txt') (1..200 | ForEach-Object { "line $_" })
        git -C $repo add -A ; git -C $repo commit -qm first
        Add-Content (Join-Path $repo 'big.txt') (1..60 | ForEach-Object { "extra $_" })
        git -C $repo add -A ; git -C $repo commit -qm second
        git -C $repo repack -adfq --window=250 --depth=250
        $script:Repo = $repo
        $script:Idx = (Get-ChildItem (Join-Path $repo '.git\objects\pack') -Filter '*.idx')[0].FullName
        $script:Ids = @(git -C $repo cat-file --batch-all-objects --batch-check='%(objectname)')
        $script:VP = @(git verify-pack -v $script:Idx)
    }
    It 'round-trips every packed object (content hashes back to its id)' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo; Ids = $script:Ids } {
            param($Repo, $Ids)
            $Ids.Count | Should -BeGreaterThan 0
            foreach ($id in $Ids) {
                $o = Get-GenAIGitPackObject -RepoPath $Repo -Id $id
                $o | Should -Not -BeNullOrEmpty
                (Get-GenAIGitObjectId -Type $o.Type -Content $o.Content) | Should -Be $id
            }
        }
    }
    It 'the fixture actually contains a delta object (so the delta path is exercised)' {
        ($script:VP | Where-Object {
            $_ -match '^[0-9a-f]{40}\s+\w+\s+\d+\s+\d+\s+\d+\s+\d+\s+[0-9a-f]{40}'
        }).Count | Should -BeGreaterThan 0
    }
    It 'returns $null for an id absent from all packs' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo } {
            param($Repo)
            Get-GenAIGitPackObject -RepoPath $Repo -Id ('f' * 40) | Should -BeNullOrEmpty
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitPackReader.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitPackReader.ps1`:

```powershell
function Expand-GenAIGitZlib {
    <# .SYNOPSIS Inflate exactly ExpectedSize bytes from a zlib stream at Buffer[Offset..]. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][byte[]]$Buffer, [Parameter(Mandatory)][int]$Offset, [Parameter(Mandatory)][int]$ExpectedSize)
    $ms = [System.IO.MemoryStream]::new($Buffer, $Offset, $Buffer.Length - $Offset)
    $z = [System.IO.Compression.ZLibStream]::new($ms, [System.IO.Compression.CompressionMode]::Decompress)
    $out = New-Object byte[] $ExpectedSize
    $read = 0
    try {
        while ($read -lt $ExpectedSize) {
            $n = $z.Read($out, $read, $ExpectedSize - $read)
            if ($n -le 0) { break }
            $read += $n
        }
    } finally { $z.Dispose(); $ms.Dispose() }
    if ($read -ne $ExpectedSize) { throw "Zlib underflow: expected $ExpectedSize bytes, got $read." }
    return $out
}

function Invoke-GenAIGitDelta {
    <# .SYNOPSIS Apply a git delta (base-size, result-size, copy/insert ops) to Base. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][byte[]]$Base, [Parameter(Mandatory)][byte[]]$Delta)
    $i = 0
    do { $b = $Delta[$i]; $i++ } while ($b -band 0x80)                # consume base-size varint
    $shift = 0; $rsize = [long]0
    do { $b = $Delta[$i]; $i++; $rsize = $rsize -bor ([long]($b -band 0x7f) -shl $shift); $shift += 7 } while ($b -band 0x80)
    $out = [System.IO.MemoryStream]::new()
    while ($i -lt $Delta.Length) {
        $op = $Delta[$i]; $i++
        if ($op -band 0x80) {
            $cpOff = [long]0; $cpSize = [long]0
            if ($op -band 0x01) { $cpOff = $cpOff -bor [long]$Delta[$i]; $i++ }
            if ($op -band 0x02) { $cpOff = $cpOff -bor ([long]$Delta[$i] -shl 8);  $i++ }
            if ($op -band 0x04) { $cpOff = $cpOff -bor ([long]$Delta[$i] -shl 16); $i++ }
            if ($op -band 0x08) { $cpOff = $cpOff -bor ([long]$Delta[$i] -shl 24); $i++ }
            if ($op -band 0x10) { $cpSize = $cpSize -bor [long]$Delta[$i]; $i++ }
            if ($op -band 0x20) { $cpSize = $cpSize -bor ([long]$Delta[$i] -shl 8);  $i++ }
            if ($op -band 0x40) { $cpSize = $cpSize -bor ([long]$Delta[$i] -shl 16); $i++ }
            if ($cpSize -eq 0) { $cpSize = 0x10000 }
            $out.Write($Base, [int]$cpOff, [int]$cpSize)
        } elseif ($op -ne 0) {
            $out.Write($Delta, $i, $op); $i += $op
        } else {
            throw 'Invalid delta opcode 0x00.'
        }
    }
    $result = $out.ToArray(); $out.Dispose()
    if ($result.Length -ne [int]$rsize) { throw "Delta result size mismatch: expected $rsize, got $($result.Length)." }
    return $result
}

function Get-GenAIGitPackObjectAt {
    <# .SYNOPSIS Decode the pack object at a byte offset, resolving ofs/ref deltas. Returns @{Type;Content}. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][byte[]]$Pack, [Parameter(Mandatory)][long]$Offset,
        [Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$IdxPath
    )
    $typeNames = @{ 1 = 'commit'; 2 = 'tree'; 3 = 'blob'; 4 = 'tag' }
    $p = [int]$Offset
    $c = $Pack[$p]; $p++
    $type = ($c -shr 4) -band 7
    $size = [long]($c -band 0x0f)
    $shift = 4
    while ($c -band 0x80) { $c = $Pack[$p]; $p++; $size = $size -bor ([long]($c -band 0x7f) -shl $shift); $shift += 7 }

    if ($type -ge 1 -and $type -le 4) {
        $content = Expand-GenAIGitZlib -Buffer $Pack -Offset $p -ExpectedSize ([int]$size)
        return [pscustomobject]@{ Type = $typeNames[$type]; Content = $content }
    }
    if ($type -eq 6) {                                   # ofs-delta
        $c = $Pack[$p]; $p++
        $baseRel = [long]($c -band 0x7f)
        while ($c -band 0x80) { $c = $Pack[$p]; $p++; $baseRel = (($baseRel + 1) -shl 7) -bor ($c -band 0x7f) }
        $base = Get-GenAIGitPackObjectAt -Pack $Pack -Offset ($Offset - $baseRel) -RepoPath $RepoPath -IdxPath $IdxPath
        $delta = Expand-GenAIGitZlib -Buffer $Pack -Offset $p -ExpectedSize ([int]$size)
        return [pscustomobject]@{ Type = $base.Type; Content = (Invoke-GenAIGitDelta -Base $base.Content -Delta $delta) }
    }
    if ($type -eq 7) {                                   # ref-delta
        $baseId = ([System.BitConverter]::ToString($Pack, $p, 20) -replace '-', '').ToLowerInvariant()
        $p += 20
        $delta = Expand-GenAIGitZlib -Buffer $Pack -Offset $p -ExpectedSize ([int]$size)
        $baseOff = Find-GenAIGitPackOffset -IdxPath $IdxPath -Id $baseId
        if ($null -ne $baseOff) {
            $base = Get-GenAIGitPackObjectAt -Pack $Pack -Offset $baseOff -RepoPath $RepoPath -IdxPath $IdxPath
        } else {
            $base = Read-GenAIGitLooseObject -RepoPath $RepoPath -Id $baseId
        }
        if (-not $base) { throw "ref-delta base $baseId not found (cross-pack thin packs unsupported)." }
        return [pscustomobject]@{ Type = $base.Type; Content = (Invoke-GenAIGitDelta -Base $base.Content -Delta $delta) }
    }
    throw "Unknown pack object type $type at offset $Offset."
}

function Get-GenAIGitPackObject {
    <# .SYNOPSIS Find an object by id across all repo packs; returns @{Type;Content} or $null. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Id)
    $packDir = Join-Path $RepoPath '.git\objects\pack'
    if (-not (Test-Path -LiteralPath $packDir)) { return $null }
    foreach ($idxFile in (Get-ChildItem -LiteralPath $packDir -Filter '*.idx' -File)) {
        $offset = Find-GenAIGitPackOffset -IdxPath $idxFile.FullName -Id $Id
        if ($null -ne $offset) {
            $packPath = [System.IO.Path]::ChangeExtension($idxFile.FullName, '.pack')
            $pack = [System.IO.File]::ReadAllBytes($packPath)
            return Get-GenAIGitPackObjectAt -Pack $pack -Offset $offset -RepoPath $RepoPath -IdxPath $idxFile.FullName
        }
    }
    return $null
}
```

> Note: reading the whole `.pack` into memory per call is intentional simplicity for this phase.

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitPackReader.Tests.ps1 -Output Detailed"`
Expected: PASS (3 tests, run with git available). The round-trip test exercises the delta path (deltas are among the ids and must hash back correctly).

- [ ] **Step 5: Lint**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitPackReader.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: 0 Errors.

- [ ] **Step 6: Commit**

```
git add Private/GenAIGitPackReader.ps1 tests/Private.GitPackReader.Tests.ps1
git commit -m "feat: pack object decode + ofs/ref-delta resolution" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: Wire packs into the resolver + fetch

**Files:**
- Modify: `Private/GenAIGitResolve.ps1` (both functions)
- Test: `tests/Private.GitPackIntegration.Tests.ps1`

**Interfaces:**
- Consumes: `Resolve-GenAIGitPackId` (Task 1), `Get-GenAIGitPackObject` (Task 2), `Read-GenAIGitLooseObject` (Phase 1a).
- Produces (modified): `Resolve-GenAIGitId` now also matches abbreviated ids in packs; `Get-GenAIGitObject` now falls back to packs after a loose miss. Signatures unchanged. After this task, `Get-GenAIGitObject` and `Get-GenAIGitLog` work on packed repos.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitPackIntegration.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Resolver/log over a fully packed repo' -Skip:(-not $HasGit) {
    BeforeAll {
        $repo = Join-Path $TestDrive 'integ'
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        git -C $repo init -q
        git -C $repo config user.email 'a@x' ; git -C $repo config user.name 'A'
        foreach ($i in 1..3) {
            Set-Content (Join-Path $repo 'f.txt') ("v$i`n" * 20)
            git -C $repo add -A
            $env:GIT_COMMITTER_DATE = "2020-01-0$i 00:00:00 +0000"
            $env:GIT_AUTHOR_DATE = "2020-01-0$i 00:00:00 +0000"
            git -C $repo commit -qm "c$i"
        }
        Remove-Item Env:GIT_COMMITTER_DATE, Env:GIT_AUTHOR_DATE -ErrorAction SilentlyContinue
        git -C $repo repack -adq
        git -C $repo prune-packed -q       # remove loose objects now in the pack
        $script:Repo = $repo
        $script:Head = (git -C $repo rev-parse HEAD).Trim()
        $script:LogIds = @(git -C $repo log --format='%H')   # newest-first
    }
    It 'Get-GenAIGitObject reads a packed commit via the pack fallback' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo; Head = $script:Head } {
            param($Repo, $Head)
            $o = Get-GenAIGitObject -RepoPath $Repo -Id $Head
            $o.Type | Should -Be 'commit'
            (Get-GenAIGitObjectId -Type $o.Type -Content $o.Content) | Should -Be $Head
        }
    }
    It 'resolves an abbreviated packed id' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo; Head = $script:Head } {
            param($Repo, $Head)
            Resolve-GenAIGitId -RepoPath $Repo -Id $Head.Substring(0, 10) | Should -Be $Head
        }
    }
    It 'Get-GenAIGitLog over a packed repo matches git log order' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo; LogIds = $script:LogIds } {
            param($Repo, $LogIds)
            @(Get-GenAIGitLog -RepoPath $Repo | ForEach-Object Id) | Should -Be $LogIds
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitPackIntegration.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Get-GenAIGitObject` does not yet read packs (the commit is only in a pack), so it throws "not found".

- [ ] **Step 3: Modify the implementation**

Replace the entire contents of `Private/GenAIGitResolve.ps1` with:

```powershell
function Resolve-GenAIGitId {
    <# .SYNOPSIS Resolve a full or abbreviated id to a full id, searching loose objects and packs. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Id)
    $id = $Id.ToLowerInvariant()
    if ($id -notmatch '^[0-9a-f]{4,40}$') { throw "Invalid object id '$Id'." }
    if ($id.Length -eq 40) { return $id }
    $found = [System.Collections.Generic.HashSet[string]]::new()
    $dir = Join-Path $RepoPath ".git\objects\$($id.Substring(0,2))"
    if (Test-Path -LiteralPath $dir) {
        $rest = $id.Substring(2)
        foreach ($f in (Get-ChildItem -LiteralPath $dir -File | Where-Object { $_.Name.StartsWith($rest) })) {
            [void]$found.Add($id.Substring(0, 2) + $f.Name)
        }
    }
    foreach ($packId in (Resolve-GenAIGitPackId -RepoPath $RepoPath -Prefix $id)) { [void]$found.Add($packId) }
    if ($found.Count -eq 0) { return $null }
    if ($found.Count -gt 1) { throw "Ambiguous object id '$Id' ($($found.Count) matches)." }
    return @($found)[0]
}

function Get-GenAIGitObject {
    <# .SYNOPSIS Fetch a git object (@{Type;Content}) by full/abbreviated id from loose objects or packs. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Id)
    $full = Resolve-GenAIGitId -RepoPath $RepoPath -Id $Id
    if ($full) {
        $loose = Read-GenAIGitLooseObject -RepoPath $RepoPath -Id $full
        if ($loose) { return $loose }
        $packed = Get-GenAIGitPackObject -RepoPath $RepoPath -Id $full
        if ($packed) { return $packed }
    }
    throw "Git object not found: '$Id'."
}
```

- [ ] **Step 4: Run the new test + the Phase 1a resolver/log tests to verify they pass**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitPackIntegration.Tests.ps1,./tests/Private.GitResolve.Tests.ps1,./tests/Private.GitLog.Tests.ps1 -Output Detailed"`
Expected: PASS (the integration tests run with git; the 1a loose-only resolver/log tests still pass unchanged).

- [ ] **Step 5: Verify module load + full suite**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; `$r = Invoke-Pester -Path ./tests -Output None -PassThru; 'PASSED=' + `$r.PassedCount + ' FAILED=' + `$r.FailedCount"` → `FAILED=0`.

- [ ] **Step 6: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitResolve.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/GenAIGitResolve.ps1 tests/Private.GitPackIntegration.Tests.ps1
git commit -m "feat: resolve and fetch git objects from packfiles" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Notes for the implementer

- **Run on a machine WITH git** so the cross-validation Describes execute (they `-Skip` when git is absent). Confirm they are not silently all-skipped: the Pester summary must show passed tests, not just skipped.
- The engine code itself must NEVER call `git` — only the tests do. Do not add any `git` shell-out to the `Private/GenAIGit*.ps1` files.
- Big-endian matters: use the provided `Read-GenAIGitUInt32BE`/`Read-GenAIGitUInt64BE`; do not use `[BitConverter]::ToUInt32` (little-endian on x86).
- The round-trip assertion (`Get-GenAIGitObjectId -Type $o.Type -Content $o.Content -eq $id`) is the correctness oracle — it proves byte-exact inflate + delta resolution without depending on git's display formatting.
- Task 3 REPLACES `Private/GenAIGitResolve.ps1` wholesale with the version shown; the previous `# Phase 1b extension point` comment is gone because the fallback is now implemented.
- Do not touch any files other than those named per task.
