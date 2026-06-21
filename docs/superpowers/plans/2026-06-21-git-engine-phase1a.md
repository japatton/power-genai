# Git Engine Phase 1a — Loose Read Foundation — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the pure-PowerShell git read foundation — object codec, loose object store, refs, object resolver, and a history walk (`Get-GenAIGitLog`) — able to read loose-object repositories with no external git.

**Architecture:** A set of `Private/` functions (prefix `GenAIGit`), grouped by component into a few files, each taking the repo directory explicitly (no ambient cwd). The object codec frames/parses/hashes git objects; the loose store reads/writes zlib-compressed loose objects via .NET `ZLibStream`; refs read `HEAD`/`refs/*`/`packed-refs`; the resolver maps (possibly abbreviated) ids to objects; `Get-GenAIGitLog` walks the commit DAG. Packfile reading is a separate follow-up plan (1b) that extends `Get-GenAIGitObject`/`Resolve-GenAIGitId`; this plan leaves explicit extension points.

**Tech Stack:** PowerShell 7.6+ (.NET 9), `System.Security.Cryptography.SHA1`, `System.IO.Compression.ZLibStream`, Pester 5.

## Global Constraints

- PowerShell 7.6+ (pwsh) only; modern syntax (`??`, `?.`, ternary) welcome.
- **Pure PowerShell + .NET BCL only — no external binary, no DLL, no `git.exe` at runtime.**
- SHA-1 object ids only. Object framing: `"<type> <size>\0<payload>"`.
- Every function takes `-RepoPath` (the directory CONTAINING `.git`) explicitly. Never use `Get-Location`/ambient cwd.
- Functions return structured objects (`pscustomobject`), not formatted strings. Throw with a clear message on corruption/missing/unsupported input.
- All engine code is `Private/` (ships to IL5). Tests are `tests/` (dev-only). No Public functions, no slash commands in this plan.
- Tests: Pester 5, `InModuleScope PowerGenAI`, import via `Import-PowerGenAIForTest` from `tests/_helpers/TestHelpers.psm1`. **No test may require `git.exe`, the network, or the real host** — all fixtures are built in-process with the engine's own writer under `TestDrive`.
- Lint each modified impl `.ps1` with PSScriptAnalyzer → 0 Errors (Warnings OK).
- File encoding UTF-8 (BOM-less is fine).
- One commit per task, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`

## File structure

- `Private/GenAIGitCodec.ps1` — Task 1: framing, hashing, object parsers (pure).
- `Private/GenAIGitLooseStore.ps1` — Task 2: write/read loose objects.
- `Private/GenAIGitRefs.ps1` — Task 3: `HEAD`/`refs/*`/`packed-refs` reading.
- `Private/GenAIGitResolve.ps1` — Task 4: id resolution + object fetch (loose; pack fallback added in 1b).
- `Private/GenAIGitLog.ps1` — Task 5: commit DAG walk.
- `Private/GenAIGitRepo.ps1` — Task 6: repo detection / supported verdict.

Tests: `tests/Private.GitCodec.Tests.ps1`, `tests/Private.GitLooseStore.Tests.ps1`, `tests/Private.GitRefs.Tests.ps1`, `tests/Private.GitResolve.Tests.ps1`, `tests/Private.GitLog.Tests.ps1`, `tests/Private.GitRepo.Tests.ps1`.

---

### Task 1: Object codec (framing, hashing, parsers)

**Files:**
- Create: `Private/GenAIGitCodec.ps1`
- Test: `tests/Private.GitCodec.Tests.ps1`

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `Format-GenAIGitFramedObject -Type <string> -Content <byte[]>` → `byte[]` (`"<type> <size>\0"` header + content).
  - `Get-GenAIGitObjectId -Type <string> -Content <byte[]>` → `string` (40-char lowercase hex SHA-1).
  - `ConvertFrom-GenAIGitFramed -Raw <byte[]>` → `pscustomobject @{ Type<string>; Size<int>; Content<byte[]> }`.
  - `ConvertFrom-GenAIGitTree -Content <byte[]>` → `object[]` of `@{ Mode<string>; Name<string>; Id<string> }`.
  - `ConvertFrom-GenAIGitCommit -Content <byte[]>` → `pscustomobject @{ Tree<string>; Parents<string[]>; Author<string>; Committer<string>; Message<string> }`.
  - `ConvertFrom-GenAIGitIdentity -Line <string>` → `pscustomobject @{ Name<string>; Email<string>; Date<DateTimeOffset> }`.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitCodec.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIGitObjectId — golden SHA-1s' {
    It 'hashes a blob to the canonical git id' {
        InModuleScope PowerGenAI {
            $bytes = [System.Text.Encoding]::ASCII.GetBytes("hello`n")
            Get-GenAIGitObjectId -Type 'blob' -Content $bytes | Should -Be 'ce013625030ba8dba906f756967f9e9ca394464a'
        }
    }
    It 'hashes the empty blob and empty tree to their canonical ids' {
        InModuleScope PowerGenAI {
            Get-GenAIGitObjectId -Type 'blob' -Content ([byte[]]@()) | Should -Be 'e69de29bb2d1d6434b8b29ae775ad8c2e48c5391'
            Get-GenAIGitObjectId -Type 'tree' -Content ([byte[]]@()) | Should -Be '4b825dc642cb6eb9a060e54bf8d69288fbee4904'
        }
    }
}

Describe 'Format/ConvertFrom framing round-trip' {
    It 'frames then parses back to the same type and content' {
        InModuleScope PowerGenAI {
            $c = [System.Text.Encoding]::ASCII.GetBytes('abc')
            $framed = Format-GenAIGitFramedObject -Type 'blob' -Content $c
            [System.Text.Encoding]::ASCII.GetString($framed) | Should -Be "blob 3`0abc"
            $p = ConvertFrom-GenAIGitFramed -Raw $framed
            $p.Type | Should -Be 'blob'
            $p.Size | Should -Be 3
            [System.Text.Encoding]::ASCII.GetString($p.Content) | Should -Be 'abc'
        }
    }
}

Describe 'ConvertFrom-GenAIGitTree' {
    It 'parses a single-entry tree (mode, name, raw sha)' {
        InModuleScope PowerGenAI {
            $sha = 'ce013625030ba8dba906f756967f9e9ca394464a'
            $shaBytes = for ($i = 0; $i -lt 40; $i += 2) { [Convert]::ToByte($sha.Substring($i, 2), 16) }
            $prefix = [System.Text.Encoding]::ASCII.GetBytes("100644 hello`0")
            $content = $prefix + [byte[]]$shaBytes
            $entries = @(ConvertFrom-GenAIGitTree -Content $content)
            $entries.Count | Should -Be 1
            $entries[0].Mode | Should -Be '100644'
            $entries[0].Name | Should -Be 'hello'
            $entries[0].Id   | Should -Be $sha
        }
    }
}

Describe 'ConvertFrom-GenAIGitCommit / Identity' {
    It 'parses header fields and message' {
        InModuleScope PowerGenAI {
            $text = @(
                'tree 4b825dc642cb6eb9a060e54bf8d69288fbee4904'
                'parent 1111111111111111111111111111111111111111'
                'author A U Thor <a@x.com> 1700000000 -0500'
                'committer A U Thor <a@x.com> 1700000000 -0500'
                ''
                'first commit'
            ) -join "`n"
            $c = ConvertFrom-GenAIGitCommit -Content ([System.Text.Encoding]::UTF8.GetBytes($text))
            $c.Tree | Should -Be '4b825dc642cb6eb9a060e54bf8d69288fbee4904'
            @($c.Parents).Count | Should -Be 1
            $c.Parents[0] | Should -Be '1111111111111111111111111111111111111111'
            $c.Message | Should -Be 'first commit'
            $id = ConvertFrom-GenAIGitIdentity -Line $c.Committer
            $id.Name | Should -Be 'A U Thor'
            $id.Email | Should -Be 'a@x.com'
            $id.Date.ToUnixTimeSeconds() | Should -Be 1700000000
            $id.Date.Offset | Should -Be ([TimeSpan]::FromHours(-5))
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitCodec.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitCodec.ps1`:

```powershell
function Format-GenAIGitFramedObject {
    <# .SYNOPSIS Frame an object as "<type> <size>\0<content>" bytes (git loose/hash framing). #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Type, [byte[]]$Content = @())
    $header = [System.Text.Encoding]::ASCII.GetBytes("$Type $($Content.Length)" + [char]0)
    $framed = New-Object byte[] ($header.Length + $Content.Length)
    [Array]::Copy($header, 0, $framed, 0, $header.Length)
    if ($Content.Length) { [Array]::Copy($Content, 0, $framed, $header.Length, $Content.Length) }
    return $framed
}

function Get-GenAIGitObjectId {
    <# .SYNOPSIS Compute the git SHA-1 object id (40-char lowercase hex) for a type+content. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Type, [byte[]]$Content = @())
    $framed = Format-GenAIGitFramedObject -Type $Type -Content $Content
    $sha = [System.Security.Cryptography.SHA1]::Create()
    try { $hash = $sha.ComputeHash($framed) } finally { $sha.Dispose() }
    return ([System.BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
}

function ConvertFrom-GenAIGitFramed {
    <# .SYNOPSIS Split framed bytes into Type/Size/Content. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][byte[]]$Raw)
    $nul = [Array]::IndexOf($Raw, [byte]0)
    if ($nul -lt 0) { throw 'Malformed git object: no NUL header terminator.' }
    $header = [System.Text.Encoding]::ASCII.GetString($Raw, 0, $nul)
    $sp = $header.IndexOf(' ')
    if ($sp -lt 0) { throw "Malformed git object header: '$header'." }
    $type = $header.Substring(0, $sp)
    $size = [int]$header.Substring($sp + 1)
    $content = New-Object byte[] ($Raw.Length - $nul - 1)
    if ($content.Length) { [Array]::Copy($Raw, $nul + 1, $content, 0, $content.Length) }
    return [pscustomobject]@{ Type = $type; Size = $size; Content = $content }
}

function ConvertFrom-GenAIGitTree {
    <# .SYNOPSIS Parse a tree object's bytes into ordered @{ Mode; Name; Id } entries. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][byte[]]$Content)
    $entries = [System.Collections.Generic.List[object]]::new()
    $i = 0
    while ($i -lt $Content.Length) {
        $sp = $i
        while ($sp -lt $Content.Length -and $Content[$sp] -ne 0x20) { $sp++ }
        $mode = [System.Text.Encoding]::ASCII.GetString($Content, $i, $sp - $i)
        $nameStart = $sp + 1
        $nul = $nameStart
        while ($nul -lt $Content.Length -and $Content[$nul] -ne 0) { $nul++ }
        $name = [System.Text.Encoding]::UTF8.GetString($Content, $nameStart, $nul - $nameStart)
        $shaStart = $nul + 1
        $id = ([System.BitConverter]::ToString($Content, $shaStart, 20) -replace '-', '').ToLowerInvariant()
        $entries.Add([pscustomobject]@{ Mode = $mode; Name = $name; Id = $id })
        $i = $shaStart + 20
    }
    return $entries.ToArray()
}

function ConvertFrom-GenAIGitCommit {
    <# .SYNOPSIS Parse a commit object into Tree/Parents/Author/Committer/Message. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][byte[]]$Content)
    $text = [System.Text.Encoding]::UTF8.GetString($Content)
    $sep = $text.IndexOf("`n`n")
    $headerText = if ($sep -ge 0) { $text.Substring(0, $sep) } else { $text }
    $message = if ($sep -ge 0) { $text.Substring($sep + 2) } else { '' }
    $tree = $null; $author = $null; $committer = $null
    $parents = [System.Collections.Generic.List[string]]::new()
    foreach ($line in ($headerText -split "`n")) {
        if ($line.StartsWith('tree '))           { $tree = $line.Substring(5) }
        elseif ($line.StartsWith('parent '))      { $parents.Add($line.Substring(7)) }
        elseif ($line.StartsWith('author '))      { $author = $line.Substring(7) }
        elseif ($line.StartsWith('committer '))   { $committer = $line.Substring(10) }
    }
    return [pscustomobject]@{
        Tree = $tree; Parents = $parents.ToArray(); Author = $author
        Committer = $committer; Message = $message
    }
}

function ConvertFrom-GenAIGitIdentity {
    <# .SYNOPSIS Parse a git identity line "Name <email> <epoch> <tz>" into Name/Email/Date. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Line)
    $lt = $Line.LastIndexOf('<')
    $gt = $Line.IndexOf('>', $lt)
    $name = $Line.Substring(0, $lt).Trim()
    $email = $Line.Substring($lt + 1, $gt - $lt - 1)
    $rest = $Line.Substring($gt + 1).Trim()
    $bits = $rest.Split(' ')
    $epoch = [long]$bits[0]
    $tz = $bits[1]
    $sign = if ($tz[0] -eq '-') { -1 } else { 1 }
    $offset = [TimeSpan]::FromMinutes($sign * ([int]$tz.Substring(1, 2) * 60 + [int]$tz.Substring(3, 2)))
    $date = [System.DateTimeOffset]::FromUnixTimeSeconds($epoch).ToOffset($offset)
    return [pscustomobject]@{ Name = $name; Email = $email; Date = $date }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitCodec.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitCodec.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: 0 Errors.

- [ ] **Step 6: Commit**

```
git add Private/GenAIGitCodec.ps1 tests/Private.GitCodec.Tests.ps1
git commit -m "feat: git object codec (framing, SHA-1 id, blob/tree/commit parsers)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: Loose object store (write + read)

**Files:**
- Create: `Private/GenAIGitLooseStore.ps1`
- Test: `tests/Private.GitLooseStore.Tests.ps1`

**Interfaces:**
- Consumes: `Format-GenAIGitFramedObject`, `Get-GenAIGitObjectId`, `ConvertFrom-GenAIGitFramed` (Task 1).
- Produces:
  - `Write-GenAIGitObject -RepoPath <dir> -Type <string> -Content <byte[]>` → `string` id. Writes the zlib-compressed loose object under `<RepoPath>/.git/objects/xx/yyy…`; idempotent (skips if the id already exists). Creates the `xx` directory as needed.
  - `Read-GenAIGitLooseObject -RepoPath <dir> -Id <40hex>` → `pscustomobject @{ Type; Content<byte[]> }`, or `$null` if the loose object file does not exist.

> Note: `Write-GenAIGitObject` is plumbing used here to build test fixtures and later by Phase 2 porcelain. It writes loose objects only.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitLooseStore.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Loose object store' {
    It 'writes a blob to the canonical path and reads it back' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            New-Item -ItemType Directory -Path (Join-Path $TD '.git\objects') -Force | Out-Null
            $bytes = [System.Text.Encoding]::ASCII.GetBytes("hello`n")
            $id = Write-GenAIGitObject -RepoPath $TD -Type 'blob' -Content $bytes
            $id | Should -Be 'ce013625030ba8dba906f756967f9e9ca394464a'
            (Test-Path (Join-Path $TD '.git\objects\ce\013625030ba8dba906f756967f9e9ca394464a')) | Should -BeTrue
            $o = Read-GenAIGitLooseObject -RepoPath $TD -Id $id
            $o.Type | Should -Be 'blob'
            [System.Text.Encoding]::ASCII.GetString($o.Content) | Should -Be "hello`n"
        }
    }
    It 'is idempotent (second write does not throw and keeps the object)' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            New-Item -ItemType Directory -Path (Join-Path $TD '.git\objects') -Force | Out-Null
            $b = [System.Text.Encoding]::ASCII.GetBytes('abc')
            $id1 = Write-GenAIGitObject -RepoPath $TD -Type 'blob' -Content $b
            $id2 = Write-GenAIGitObject -RepoPath $TD -Type 'blob' -Content $b
            $id1 | Should -Be $id2
            (Read-GenAIGitLooseObject -RepoPath $TD -Id $id1).Content.Length | Should -Be 3
        }
    }
    It 'returns $null for an absent loose object' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            New-Item -ItemType Directory -Path (Join-Path $TD '.git\objects') -Force | Out-Null
            Read-GenAIGitLooseObject -RepoPath $TD -Id ('0' * 40) | Should -BeNullOrEmpty
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitLooseStore.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitLooseStore.ps1`:

```powershell
function Write-GenAIGitObject {
    <# .SYNOPSIS Write a loose, zlib-compressed git object; returns its id (idempotent). #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$Type,
        [byte[]]$Content = @()
    )
    $framed = Format-GenAIGitFramedObject -Type $Type -Content $Content
    $id = Get-GenAIGitObjectId -Type $Type -Content $Content
    $dir = Join-Path $RepoPath ".git\objects\$($id.Substring(0,2))"
    $file = Join-Path $dir $id.Substring(2)
    if (Test-Path -LiteralPath $file) { return $id }
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $ms = [System.IO.MemoryStream]::new()
    $z = [System.IO.Compression.ZLibStream]::new($ms, [System.IO.Compression.CompressionLevel]::Optimal, $true)
    try { $z.Write($framed, 0, $framed.Length) } finally { $z.Dispose() }
    $bytes = $ms.ToArray(); $ms.Dispose()
    [System.IO.File]::WriteAllBytes($file, $bytes)
    return $id
}

function Read-GenAIGitLooseObject {
    <# .SYNOPSIS Read a loose git object by id; returns @{ Type; Content } or $null if absent. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Id)
    $file = Join-Path $RepoPath ".git\objects\$($Id.Substring(0,2))\$($Id.Substring(2))"
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    $bytes = [System.IO.File]::ReadAllBytes($file)
    $in = [System.IO.MemoryStream]::new($bytes)
    $z = [System.IO.Compression.ZLibStream]::new($in, [System.IO.Compression.CompressionMode]::Decompress)
    $out = [System.IO.MemoryStream]::new()
    try { $z.CopyTo($out) } finally { $z.Dispose(); $in.Dispose() }
    $parsed = ConvertFrom-GenAIGitFramed -Raw $out.ToArray()
    $out.Dispose()
    return [pscustomobject]@{ Type = $parsed.Type; Content = $parsed.Content }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitLooseStore.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitLooseStore.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: 0 Errors.

- [ ] **Step 6: Commit**

```
git add Private/GenAIGitLooseStore.ps1 tests/Private.GitLooseStore.Tests.ps1
git commit -m "feat: loose git object store (zlib write/read)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: Refs (HEAD, refs/*, packed-refs)

**Files:**
- Create: `Private/GenAIGitRefs.ps1`
- Test: `tests/Private.GitRefs.Tests.ps1`

**Interfaces:**
- Consumes: nothing (reads files only).
- Produces:
  - `Get-GenAIGitRef -RepoPath <dir> -Name <string>` → `string` id or `$null`. `Name` is a full ref path like `refs/heads/main`. Checks the loose file `<RepoPath>/.git/<Name>`; if absent, scans `<RepoPath>/.git/packed-refs`.
  - `Get-GenAIGitHead -RepoPath <dir>` → `pscustomobject @{ Symbolic<bool>; Ref<string|null>; Id<string|null> }`. Reads `<RepoPath>/.git/HEAD`. If it is `ref: <name>` → `Symbolic=$true`, `Ref=<name>`, `Id` = resolved id (or `$null` for an unborn branch). Otherwise the file holds a detached id → `Symbolic=$false`, `Ref=$null`, `Id=<that id>`.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitRefs.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Refs' {
    BeforeEach {
        $script:RepoRoot = Join-Path $TestDrive ([System.Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $script:RepoRoot '.git\refs\heads') -Force | Out-Null
    }
    It 'reads a loose branch ref' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:RepoRoot } {
            param($Root)
            $id = '1234567890123456789012345678901234567890'
            Set-Content -Path (Join-Path $Root '.git\refs\heads\main') -Value $id -NoNewline
            Get-GenAIGitRef -RepoPath $Root -Name 'refs/heads/main' | Should -Be $id
        }
    }
    It 'falls back to packed-refs when no loose ref exists' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:RepoRoot } {
            param($Root)
            $id = 'abcabcabcabcabcabcabcabcabcabcabcabcabca'
            $packed = "# pack-refs with: peeled fully-peeled sorted`n$id refs/heads/dev`n^deadbeef..."
            Set-Content -Path (Join-Path $Root '.git\packed-refs') -Value $packed
            Get-GenAIGitRef -RepoPath $Root -Name 'refs/heads/dev' | Should -Be $id
        }
    }
    It 'returns $null for a missing ref' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:RepoRoot } {
            param($Root)
            Get-GenAIGitRef -RepoPath $Root -Name 'refs/heads/nope' | Should -BeNullOrEmpty
        }
    }
    It 'reads a symbolic HEAD and resolves it' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:RepoRoot } {
            param($Root)
            $id = '1111111111111111111111111111111111111111'
            Set-Content -Path (Join-Path $Root '.git\refs\heads\main') -Value $id -NoNewline
            Set-Content -Path (Join-Path $Root '.git\HEAD') -Value 'ref: refs/heads/main'
            $h = Get-GenAIGitHead -RepoPath $Root
            $h.Symbolic | Should -BeTrue
            $h.Ref | Should -Be 'refs/heads/main'
            $h.Id | Should -Be $id
        }
    }
    It 'reads a detached HEAD' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:RepoRoot } {
            param($Root)
            $id = '2222222222222222222222222222222222222222'
            Set-Content -Path (Join-Path $Root '.git\HEAD') -Value $id
            $h = Get-GenAIGitHead -RepoPath $Root
            $h.Symbolic | Should -BeFalse
            $h.Id | Should -Be $id
        }
    }
    It 'reports an unborn branch (symbolic HEAD, no ref file) with a null id' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:RepoRoot } {
            param($Root)
            Set-Content -Path (Join-Path $Root '.git\HEAD') -Value 'ref: refs/heads/main'
            $h = Get-GenAIGitHead -RepoPath $Root
            $h.Symbolic | Should -BeTrue
            $h.Id | Should -BeNullOrEmpty
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitRefs.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitRefs.ps1`:

```powershell
function Get-GenAIGitRef {
    <# .SYNOPSIS Resolve a full ref name (e.g. refs/heads/main) to an id via loose then packed-refs. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Name)
    $loose = Join-Path $RepoPath ".git\$($Name -replace '/', '\')"
    if (Test-Path -LiteralPath $loose) {
        return (Get-Content -LiteralPath $loose -Raw).Trim()
    }
    $packed = Join-Path $RepoPath '.git\packed-refs'
    if (Test-Path -LiteralPath $packed) {
        foreach ($line in (Get-Content -LiteralPath $packed)) {
            if ($line.StartsWith('#') -or $line.StartsWith('^') -or -not $line.Trim()) { continue }
            $sp = $line.IndexOf(' ')
            if ($sp -lt 0) { continue }
            if ($line.Substring($sp + 1).Trim() -eq $Name) { return $line.Substring(0, $sp) }
        }
    }
    return $null
}

function Get-GenAIGitHead {
    <# .SYNOPSIS Read HEAD; returns @{ Symbolic; Ref; Id } (Id null for an unborn branch). #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath)
    $headFile = Join-Path $RepoPath '.git\HEAD'
    if (-not (Test-Path -LiteralPath $headFile)) {
        return [pscustomobject]@{ Symbolic = $false; Ref = $null; Id = $null }
    }
    $head = (Get-Content -LiteralPath $headFile -Raw).Trim()
    if ($head.StartsWith('ref: ')) {
        $ref = $head.Substring(5).Trim()
        return [pscustomobject]@{ Symbolic = $true; Ref = $ref; Id = (Get-GenAIGitRef -RepoPath $RepoPath -Name $ref) }
    }
    return [pscustomobject]@{ Symbolic = $false; Ref = $null; Id = $head }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitRefs.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitRefs.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: 0 Errors.

- [ ] **Step 6: Commit**

```
git add Private/GenAIGitRefs.ps1 tests/Private.GitRefs.Tests.ps1
git commit -m "feat: git refs reader (HEAD, refs/*, packed-refs)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 4: Object resolver (id resolution + object fetch, loose)

**Files:**
- Create: `Private/GenAIGitResolve.ps1`
- Test: `tests/Private.GitResolve.Tests.ps1`

**Interfaces:**
- Consumes: `Read-GenAIGitLooseObject` (Task 2).
- Produces:
  - `Resolve-GenAIGitId -RepoPath <dir> -Id <string>` → full 40-hex id or `$null`. A 40-char hex id is returned lowercased as-is. A 4–39 char hex prefix is matched against loose object files; exactly one match → full id, none → `$null`, more than one → throws "ambiguous". (Phase 1b extends this to also search packfiles.)
  - `Get-GenAIGitObject -RepoPath <dir> -Id <string>` → `pscustomobject @{ Type; Content<byte[]> }`. Resolves the (possibly abbreviated) id, then reads the loose object. Throws "object not found" when absent. (Phase 1b inserts a packfile lookup before that throw.)

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitResolve.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Object resolver' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ([System.Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $script:Root '.git\objects') -Force | Out-Null
    }
    It 'returns a full id as-is (lowercased)' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:Root } {
            param($Root)
            $id = Write-GenAIGitObject -RepoPath $Root -Type 'blob' -Content ([System.Text.Encoding]::ASCII.GetBytes('x'))
            Resolve-GenAIGitId -RepoPath $Root -Id $id.ToUpperInvariant() | Should -Be $id
        }
    }
    It 'resolves a unique abbreviated id' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:Root } {
            param($Root)
            $id = Write-GenAIGitObject -RepoPath $Root -Type 'blob' -Content ([System.Text.Encoding]::ASCII.GetBytes('hello'))
            Resolve-GenAIGitId -RepoPath $Root -Id $id.Substring(0, 8) | Should -Be $id
        }
    }
    It 'returns $null for an unknown prefix' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:Root } {
            param($Root)
            Resolve-GenAIGitId -RepoPath $Root -Id 'deadbe' | Should -BeNullOrEmpty
        }
    }
    It 'fetches object content by id' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:Root } {
            param($Root)
            $id = Write-GenAIGitObject -RepoPath $Root -Type 'blob' -Content ([System.Text.Encoding]::ASCII.GetBytes("hello`n"))
            $o = Get-GenAIGitObject -RepoPath $Root -Id $id
            $o.Type | Should -Be 'blob'
            [System.Text.Encoding]::ASCII.GetString($o.Content) | Should -Be "hello`n"
        }
    }
    It 'throws when the object cannot be found' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:Root } {
            param($Root)
            { Get-GenAIGitObject -RepoPath $Root -Id ('0' * 40) } | Should -Throw '*not found*'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitResolve.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitResolve.ps1`:

```powershell
function Resolve-GenAIGitId {
    <# .SYNOPSIS Resolve a full or abbreviated id to a full loose-object id (or $null). #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Id)
    $id = $Id.ToLowerInvariant()
    if ($id -notmatch '^[0-9a-f]{4,40}$') { throw "Invalid object id '$Id'." }
    if ($id.Length -eq 40) { return $id }
    $dir = Join-Path $RepoPath ".git\objects\$($id.Substring(0,2))"
    if (-not (Test-Path -LiteralPath $dir)) { return $null }
    $rest = $id.Substring(2)
    $matches = @(Get-ChildItem -LiteralPath $dir -File | Where-Object { $_.Name.StartsWith($rest) })
    if ($matches.Count -eq 0) { return $null }
    if ($matches.Count -gt 1) { throw "Ambiguous object id '$Id' ($($matches.Count) matches)." }
    return $id.Substring(0, 2) + $matches[0].Name
}

function Get-GenAIGitObject {
    <# .SYNOPSIS Fetch a git object (@{ Type; Content }) by full/abbreviated id from the loose store. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Id)
    $full = Resolve-GenAIGitId -RepoPath $RepoPath -Id $Id
    if ($full) {
        $loose = Read-GenAIGitLooseObject -RepoPath $RepoPath -Id $full
        if ($loose) { return $loose }
    }
    # Phase 1b extension point: search packfiles here before failing.
    throw "Git object not found: '$Id'."
}
```

> Note on `$matches`: PSScriptAnalyzer may warn that `$matches` shadows the automatic `$Matches` variable. This is a Warning, not an Error; if you prefer, rename the local to `$found` consistently. Do not add suppression noise.

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitResolve.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitResolve.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: 0 Errors.

- [ ] **Step 6: Commit**

```
git add Private/GenAIGitResolve.ps1 tests/Private.GitResolve.Tests.ps1
git commit -m "feat: git id resolver + loose object fetch" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 5: Commit history walk (`Get-GenAIGitLog`)

**Files:**
- Create: `Private/GenAIGitLog.ps1`
- Test: `tests/Private.GitLog.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIGitHead`, `Get-GenAIGitRef` (Task 3), `Get-GenAIGitObject` (Task 4), `ConvertFrom-GenAIGitCommit`, `ConvertFrom-GenAIGitIdentity` (Task 1).
- Produces:
  - `Get-GenAIGitLog -RepoPath <dir> [-Ref <string>] [-Max <int>]` → `object[]` of `pscustomobject @{ Id; Tree; Parents<string[]>; Author; Committer; Message; Date<DateTimeOffset> }`, newest first (by committer date desc). Starts from `-Ref` (resolved via `Get-GenAIGitRef`) or HEAD. Returns `@()` for an unborn branch. `-Max` (default 0 = unlimited) caps the count.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitLog.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIGitLog' {
    It 'walks a two-commit chain newest-first' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $Root = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path (Join-Path $Root '.git\refs\heads') -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $Root '.git\objects') -Force | Out-Null
            # Build a real loose object graph: blob -> tree -> c1 -> c2
            $blob = Write-GenAIGitObject -RepoPath $Root -Type 'blob' -Content ([System.Text.Encoding]::ASCII.GetBytes("hi`n"))
            $shaBytes = for ($i = 0; $i -lt 40; $i += 2) { [Convert]::ToByte($blob.Substring($i, 2), 16) }
            $treeContent = [System.Text.Encoding]::ASCII.GetBytes('100644 a.txt') + [byte]0 + [byte[]]$shaBytes
            $tree = Write-GenAIGitObject -RepoPath $Root -Type 'tree' -Content $treeContent
            $c1text = "tree $tree`nauthor A <a@x> 1700000000 +0000`ncommitter A <a@x> 1700000000 +0000`n`nfirst"
            $c1 = Write-GenAIGitObject -RepoPath $Root -Type 'commit' -Content ([System.Text.Encoding]::UTF8.GetBytes($c1text))
            $c2text = "tree $tree`nparent $c1`nauthor A <a@x> 1700000100 +0000`ncommitter A <a@x> 1700000100 +0000`n`nsecond"
            $c2 = Write-GenAIGitObject -RepoPath $Root -Type 'commit' -Content ([System.Text.Encoding]::UTF8.GetBytes($c2text))
            Set-Content -Path (Join-Path $Root '.git\refs\heads\main') -Value $c2 -NoNewline
            Set-Content -Path (Join-Path $Root '.git\HEAD') -Value 'ref: refs/heads/main'

            $log = @(Get-GenAIGitLog -RepoPath $Root)
            $log.Count | Should -Be 2
            $log[0].Id | Should -Be $c2
            $log[0].Message | Should -Be 'second'
            $log[1].Id | Should -Be $c1
            $log[0].Date.ToUnixTimeSeconds() | Should -Be 1700000100
            @(Get-GenAIGitLog -RepoPath $Root -Max 1).Count | Should -Be 1
        }
    }
    It 'returns an empty array for an unborn branch' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $Root = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path (Join-Path $Root '.git') -Force | Out-Null
            Set-Content -Path (Join-Path $Root '.git\HEAD') -Value 'ref: refs/heads/main'
            @(Get-GenAIGitLog -RepoPath $Root).Count | Should -Be 0
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitLog.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitLog.ps1`:

```powershell
function Get-GenAIGitLog {
    <# .SYNOPSIS Walk the commit DAG from a ref/HEAD; returns commit records newest-first. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [string]$Ref,
        [int]$Max = 0
    )
    $start = if ($Ref) { Get-GenAIGitRef -RepoPath $RepoPath -Name $Ref } else { (Get-GenAIGitHead -RepoPath $RepoPath).Id }
    if (-not $start) { return @() }

    $visited = [System.Collections.Generic.HashSet[string]]::new()
    $stack = [System.Collections.Generic.Stack[string]]::new()
    $stack.Push($start)
    $records = [System.Collections.Generic.List[object]]::new()
    while ($stack.Count -gt 0) {
        $id = $stack.Pop()
        if (-not $visited.Add($id)) { continue }
        $obj = Get-GenAIGitObject -RepoPath $RepoPath -Id $id
        if ($obj.Type -ne 'commit') { continue }
        $c = ConvertFrom-GenAIGitCommit -Content $obj.Content
        $date = (ConvertFrom-GenAIGitIdentity -Line $c.Committer).Date
        $records.Add([pscustomobject]@{
            Id = $id; Tree = $c.Tree; Parents = $c.Parents
            Author = $c.Author; Committer = $c.Committer; Message = $c.Message; Date = $date
        })
        foreach ($p in $c.Parents) { $stack.Push($p) }
    }
    $ordered = $records | Sort-Object -Property @{ Expression = { $_.Date }; Descending = $true }
    $ordered = @($ordered)
    if ($Max -gt 0 -and $ordered.Count -gt $Max) { $ordered = $ordered[0..($Max - 1)] }
    return $ordered
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitLog.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitLog.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: 0 Errors.

- [ ] **Step 6: Commit**

```
git add Private/GenAIGitLog.ps1 tests/Private.GitLog.Tests.ps1
git commit -m "feat: git commit history walk (Get-GenAIGitLog)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 6: Repo detection / supported verdict (`Test-GenAIGitRepo`)

**Files:**
- Create: `Private/GenAIGitRepo.ps1`
- Test: `tests/Private.GitRepo.Tests.ps1`

**Interfaces:**
- Consumes: nothing (reads files only).
- Produces:
  - `Test-GenAIGitRepo -RepoPath <dir>` → `pscustomobject @{ IsRepo<bool>; GitDir<string|null>; ObjectFormat<string>; Supported<bool>; Reason<string> }`. `IsRepo` is true when `<RepoPath>/.git/HEAD` exists. `ObjectFormat` reads `extensions.objectformat` from `<RepoPath>/.git/config` (default `sha1`). `Supported` is true only for `sha1`; otherwise `Reason` explains why (e.g. SHA-256 unsupported). For a non-repo, `Supported=$false`, `Reason='not a git repository'`.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitRepo.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Test-GenAIGitRepo' {
    It 'reports a non-repo' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $Root = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $Root -Force | Out-Null
            $v = Test-GenAIGitRepo -RepoPath $Root
            $v.IsRepo | Should -BeFalse
            $v.Supported | Should -BeFalse
            $v.Reason | Should -Match 'not a git repository'
        }
    }
    It 'reports a supported sha1 repo' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $Root = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path (Join-Path $Root '.git') -Force | Out-Null
            Set-Content -Path (Join-Path $Root '.git\HEAD') -Value 'ref: refs/heads/main'
            $v = Test-GenAIGitRepo -RepoPath $Root
            $v.IsRepo | Should -BeTrue
            $v.ObjectFormat | Should -Be 'sha1'
            $v.Supported | Should -BeTrue
        }
    }
    It 'reports a sha256 repo as unsupported' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $Root = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path (Join-Path $Root '.git') -Force | Out-Null
            Set-Content -Path (Join-Path $Root '.git\HEAD') -Value 'ref: refs/heads/main'
            Set-Content -Path (Join-Path $Root '.git\config') -Value "[extensions]`n`tobjectformat = sha256"
            $v = Test-GenAIGitRepo -RepoPath $Root
            $v.IsRepo | Should -BeTrue
            $v.ObjectFormat | Should -Be 'sha256'
            $v.Supported | Should -BeFalse
            $v.Reason | Should -Match 'sha256'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitRepo.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitRepo.ps1`:

```powershell
function Test-GenAIGitRepo {
    <# .SYNOPSIS Detect a git repo at RepoPath and report whether the engine supports it. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath)
    $gitDir = Join-Path $RepoPath '.git'
    $headFile = Join-Path $gitDir 'HEAD'
    if (-not (Test-Path -LiteralPath $headFile)) {
        return [pscustomobject]@{
            IsRepo = $false; GitDir = $null; ObjectFormat = 'sha1'
            Supported = $false; Reason = 'not a git repository'
        }
    }
    $format = 'sha1'
    $configFile = Join-Path $gitDir 'config'
    if (Test-Path -LiteralPath $configFile) {
        foreach ($line in (Get-Content -LiteralPath $configFile)) {
            if ($line -match '^\s*objectformat\s*=\s*(\S+)') { $format = $Matches[1].ToLowerInvariant() }
        }
    }
    if ($format -ne 'sha1') {
        return [pscustomobject]@{
            IsRepo = $true; GitDir = $gitDir; ObjectFormat = $format
            Supported = $false; Reason = "unsupported object format '$format' (only sha1)"
        }
    }
    return [pscustomobject]@{
        IsRepo = $true; GitDir = $gitDir; ObjectFormat = 'sha1'; Supported = $true; Reason = 'ok'
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitRepo.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Verify module load + full suite**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; `$r = Invoke-Pester -Path ./tests -Output None -PassThru; 'PASSED=' + `$r.PassedCount + ' FAILED=' + `$r.FailedCount"` → `FAILED=0`.

- [ ] **Step 6: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitRepo.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/GenAIGitRepo.ps1 tests/Private.GitRepo.Tests.ps1
git commit -m "feat: git repo detection + supported verdict (Test-GenAIGitRepo)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Notes for the implementer

- This is the read foundation; **packfile reading is the next plan (1b)**. Leave the two extension points exactly as written (the comment in `Get-GenAIGitObject`, and the loose-only scan in `Resolve-GenAIGitId`).
- Every function takes `-RepoPath` explicitly — never call `Get-Location` or rely on the process cwd.
- `ZLibStream` is `System.IO.Compression.ZLibStream` (.NET 6+; available on PS 7.6 / .NET 9). Do not hand-roll zlib.
- All fixtures are built with the engine's own `Write-GenAIGitObject` under `TestDrive`; no test invokes `git.exe`, touches the network, or reads the real user's repos.
- Golden ids in Task 1 (`ce0136…` for `blob "hello\n"`, `e69de2…` empty blob, `4b825d…` empty tree) are canonical git constants — they verify byte-exact format fidelity.
