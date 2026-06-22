# Git Engine Phase 2b — Commit + Branch — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the pure-PowerShell git engine record history — build tree objects from the index, write commits, and manage branches — so `init → add → commit` produces real commits that git accepts.

**Architecture:** New `Private/` functions. `ConvertTo-GenAIGitTree` recursively turns flat index entries into nested tree objects (matching git's tree sort), writing each via the existing loose-object writer. `Set-GenAIGitRef` writes refs; `Get-/New-/Remove-GenAIGitBranch` manage `refs/heads/*`. `New-GenAIGitCommit` builds the tree, writes the commit object (parent from HEAD, author/committer identity), and advances the current branch.

**Tech Stack:** PowerShell 7.6+ (.NET 9), Pester 5. Cross-validation tests use the real `git` CLI (dev/CI), auto-skip when absent.

## Global Constraints

- PowerShell 7.6+ (pwsh) only; modern syntax welcome.
- **Pure PowerShell + .NET BCL only — no external binary, no DLL, NO `git.exe` at RUNTIME.** (`git` is used only by tests as an oracle.)
- SHA-1 ids; write loose objects + loose refs only. Bytes stored as-is.
- Tree objects: entries serialized `"<mode> <name>\0"` + 20 raw SHA bytes, **sorted in git's tree order** (compare names byte-ordinally, but a subtree's name compares as if it has a trailing `/`). File mode `100644`, subtree mode `40000`.
- Commit object: `tree <id>\n`, `parent <id>\n` (per parent, omitted for a root commit), `author <Name> <<Email>> <epoch> <tz>\n`, `committer …\n`, blank line, message (ensured to end with `\n`).
- Every function takes `-RepoPath` explicitly. Never use `Get-Location`/ambient cwd.
- All engine code is `Private/` (ships to IL5). Tests are `tests/` (dev-only). No Public functions, no slash commands.
- Tests: Pester 5, `InModuleScope PowerGenAI`, `Import-PowerGenAIForTest`. **Engine never calls `git`.** Git-cross-validation Describes are `-Skip:(-not $HasGit)`, build repos under `TestDrive` with `git -C <dir>`. Pass fixed identity + `-Date` to commits for determinism.
- Lint each modified impl `.ps1` → 0 Errors (Warnings OK). UTF-8 (BOM-less ok).
- One commit per task, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`

## Building on earlier phases (already merged)

- `Write-GenAIGitObject -RepoPath -Type -Content` → id (loose writer; for trees + commits).
- `Read-GenAIGitIndex -RepoPath` → `@{ Path; Mode; Id; Size; Stage }[]` (staged entries → tree input).
- `Get-GenAIGitHead -RepoPath` → `@{ Symbolic; Ref; Id }`; `Get-GenAIGitRef -RepoPath -Name` → id|$null (in `GenAIGitRefs.ps1`).
- `Get-GenAIGitObjectId`, `Get-GenAIGitLog`, `Initialize-GenAIGitRepo`, `Add-GenAIGitFile` (tests).

## File structure

- `Private/GenAIGitTree.ps1` — Task 1: `ConvertTo-GenAIGitTree`.
- `Private/GenAIGitRefs.ps1` — Task 2: append `Set-GenAIGitRef`.
- `Private/GenAIGitBranch.ps1` — Task 2: `Get-/New-/Remove-GenAIGitBranch`.
- `Private/GenAIGitCommit.ps1` — Task 3: `New-GenAIGitCommit`.

Tests: `tests/Private.GitTree.Tests.ps1`, `tests/Private.GitBranch.Tests.ps1`, `tests/Private.GitCommit.Tests.ps1`.

---

### Task 1: Tree builder (`ConvertTo-GenAIGitTree`)

**Files:**
- Create: `Private/GenAIGitTree.ps1`
- Test: `tests/Private.GitTree.Tests.ps1`

**Interfaces:**
- Consumes: `Write-GenAIGitObject` (Phase 1a), `Read-GenAIGitIndex` (Phase 2a, tests).
- Produces: `ConvertTo-GenAIGitTree -RepoPath <dir> -Entries <object[]>` → `string` root tree id. `Entries` are `@{ Path (forward-slash, repo-relative); Mode (octal string); Id (40hex blob) }` (extra properties ignored). Writes a tree object for each directory level and returns the root tree's id.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitTree.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'ConvertTo-GenAIGitTree' {
    It 'builds the empty tree id for no entries' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path (Join-Path $repo '.git\objects') -Force | Out-Null
            ConvertTo-GenAIGitTree -RepoPath $repo -Entries @() | Should -Be '4b825dc642cb6eb9a060e54bf8d69288fbee4904'
        }
    }
}

Describe 'ConvertTo-GenAIGitTree matches git write-tree' -Skip:(-not $HasGit) {
    It 'produces the same root tree id as git for nested paths with tricky sort' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            git -C $repo init -q
            git -C $repo config user.email 'a@x' ; git -C $repo config user.name 'A'
            # 'sub.txt' must sort before subtree 'sub/' ('.'=0x2E < '/'=0x2F) — exercises git tree sort
            Set-Content (Join-Path $repo 'a.txt') 'alpha'
            Set-Content (Join-Path $repo 'sub.txt') 'subfile'
            New-Item -ItemType Directory -Path (Join-Path $repo 'sub') -Force | Out-Null
            Set-Content (Join-Path $repo 'sub\b.txt') 'beta'
            Set-Content (Join-Path $repo 'sub\c.txt') 'gamma'
            git -C $repo add -A
            $gitTree = (git -C $repo write-tree).Trim()
            $entries = @(Read-GenAIGitIndex -RepoPath $repo)
            ConvertTo-GenAIGitTree -RepoPath $repo -Entries $entries | Should -Be $gitTree
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitTree.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitTree.ps1`:

```powershell
function ConvertTo-GenAIGitTree {
    <# .SYNOPSIS Build nested git tree objects from flat index entries; return the root tree id. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [object[]]$Entries = @())
    $files = [System.Collections.Generic.List[object]]::new()
    $dirs = [ordered]@{}
    foreach ($e in $Entries) {
        $slash = $e.Path.IndexOf('/')
        if ($slash -lt 0) {
            $files.Add([pscustomobject]@{ Name = $e.Path; Mode = $e.Mode; Id = $e.Id })
        } else {
            $dir = $e.Path.Substring(0, $slash)
            $rest = $e.Path.Substring($slash + 1)
            if (-not $dirs.Contains($dir)) { $dirs[$dir] = [System.Collections.Generic.List[object]]::new() }
            $dirs[$dir].Add([pscustomobject]@{ Path = $rest; Mode = $e.Mode; Id = $e.Id })
        }
    }
    $treeEntries = [System.Collections.Generic.List[object]]::new()
    foreach ($f in $files) {
        $treeEntries.Add([pscustomobject]@{ Name = $f.Name; Mode = $f.Mode; Id = $f.Id; IsDir = $false })
    }
    foreach ($dir in $dirs.Keys) {
        $subId = ConvertTo-GenAIGitTree -RepoPath $RepoPath -Entries @($dirs[$dir])
        $treeEntries.Add([pscustomobject]@{ Name = $dir; Mode = '40000'; Id = $subId; IsDir = $true })
    }
    $treeEntries.Sort([System.Comparison[object]] {
        param($a, $b)
        $an = if ($a.IsDir) { $a.Name + '/' } else { $a.Name }
        $bn = if ($b.IsDir) { $b.Name + '/' } else { $b.Name }
        [string]::CompareOrdinal($an, $bn)
    })
    $ms = [System.IO.MemoryStream]::new()
    try {
        foreach ($t in $treeEntries) {
            $hdr = [System.Text.Encoding]::UTF8.GetBytes("$($t.Mode) $($t.Name)" + [char]0)
            $ms.Write($hdr, 0, $hdr.Length)
            $sha = New-Object byte[] 20
            for ($k = 0; $k -lt 20; $k++) { $sha[$k] = [Convert]::ToByte($t.Id.Substring($k * 2, 2), 16) }
            $ms.Write($sha, 0, 20)
        }
        $content = $ms.ToArray()
    } finally { $ms.Dispose() }
    return Write-GenAIGitObject -RepoPath $RepoPath -Type 'tree' -Content $content
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitTree.Tests.ps1 -Output Detailed"`
Expected: PASS (empty-tree always; the git write-tree match runs where git is present).

- [ ] **Step 5: Lint**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitTree.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: 0 Errors.

- [ ] **Step 6: Commit**

```
git add Private/GenAIGitTree.ps1 tests/Private.GitTree.Tests.ps1
git commit -m "feat: build git tree objects from the index" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: Refs writer + branch ops

**Files:**
- Modify: `Private/GenAIGitRefs.ps1` (append `Set-GenAIGitRef`)
- Create: `Private/GenAIGitBranch.ps1`
- Test: `tests/Private.GitBranch.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIGitHead` (Phase 1a).
- Produces:
  - `Set-GenAIGitRef -RepoPath <dir> -Name <full ref e.g. refs/heads/main> -Id <40hex>` → `$null` (writes a loose ref file, creating parent dirs).
  - `Get-GenAIGitBranch -RepoPath <dir>` → `object[]` of `@{ Name; Id; IsCurrent }` (from `refs/heads/*` loose + `packed-refs`), sorted by Name.
  - `New-GenAIGitBranch -RepoPath <dir> -Name <name> [-StartId <40hex>]` → `$null` (StartId defaults to current HEAD; throws if branch exists or no commit to point at).
  - `Remove-GenAIGitBranch -RepoPath <dir> -Name <name>` → `$null` (throws on the current branch or a missing branch).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitBranch.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Set-GenAIGitRef + branch ops' -Skip:(-not $HasGit) {
    BeforeEach {
        $script:Repo = Join-Path $TestDrive ([System.Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:Repo -Force | Out-Null
        git -C $script:Repo init -q
        git -C $script:Repo config user.email 'a@x' ; git -C $script:Repo config user.name 'A'
        Set-Content (Join-Path $script:Repo 'a.txt') 'x'
        git -C $script:Repo add -A ; git -C $script:Repo commit -qm first
        $script:Head = (git -C $script:Repo rev-parse HEAD).Trim()
    }
    It 'Set-GenAIGitRef writes a ref git can resolve' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo; Head = $script:Head } {
            param($Repo, $Head)
            Set-GenAIGitRef -RepoPath $Repo -Name 'refs/heads/feature' -Id $Head
            (git -C $Repo rev-parse feature).Trim() | Should -Be $Head
        }
    }
    It 'New/Get/Remove branch round-trip and match git' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo; Head = $script:Head } {
            param($Repo, $Head)
            New-GenAIGitBranch -RepoPath $Repo -Name 'dev'
            $names = @(Get-GenAIGitBranch -RepoPath $Repo | ForEach-Object Name)
            $names | Should -Contain 'dev'
            $gitNames = @(git -C $Repo for-each-ref --format='%(refname:short)' refs/heads)
            ($names | Sort-Object) | Should -Be ($gitNames | Sort-Object)
            $cur = (Get-GenAIGitBranch -RepoPath $Repo | Where-Object IsCurrent).Name
            $cur | Should -Be (git -C $Repo rev-parse --abbrev-ref HEAD).Trim()
            Remove-GenAIGitBranch -RepoPath $Repo -Name 'dev'
            (@(Get-GenAIGitBranch -RepoPath $Repo | ForEach-Object Name)) | Should -Not -Contain 'dev'
        }
    }
    It 'refuses to delete the current branch' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo } {
            param($Repo)
            $cur = (git -C $Repo rev-parse --abbrev-ref HEAD).Trim()
            { Remove-GenAIGitBranch -RepoPath $Repo -Name $cur } | Should -Throw '*current branch*'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitBranch.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not recognized.

- [ ] **Step 3a: Append `Set-GenAIGitRef` to `Private/GenAIGitRefs.ps1`**

Add to the END of `Private/GenAIGitRefs.ps1`:

```powershell
function Set-GenAIGitRef {
    <# .SYNOPSIS Write a loose ref file (e.g. refs/heads/main) with an id. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Id)
    $file = Join-Path $RepoPath ".git\$($Name -replace '/', '\')"
    $dir = Split-Path -Path $file -Parent
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllText($file, "$Id`n")
}
```

- [ ] **Step 3b: Create `Private/GenAIGitBranch.ps1`**

```powershell
function Get-GenAIGitBranch {
    <# .SYNOPSIS List local branches (@{ Name; Id; IsCurrent }) from refs/heads + packed-refs. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath)
    $head = Get-GenAIGitHead -RepoPath $RepoPath
    $current = if ($head.Symbolic) { $head.Ref -replace '^refs/heads/', '' } else { $null }
    $result = [System.Collections.Generic.List[object]]::new()
    $headsDir = Join-Path $RepoPath '.git\refs\heads'
    if (Test-Path -LiteralPath $headsDir) {
        foreach ($f in (Get-ChildItem -LiteralPath $headsDir -File -Recurse)) {
            $name = ($f.FullName.Substring($headsDir.Length + 1) -replace '\\', '/')
            $result.Add([pscustomobject]@{ Name = $name; Id = (Get-Content -LiteralPath $f.FullName -Raw).Trim(); IsCurrent = ($name -eq $current) })
        }
    }
    $packed = Join-Path $RepoPath '.git\packed-refs'
    if (Test-Path -LiteralPath $packed) {
        foreach ($line in (Get-Content -LiteralPath $packed)) {
            if ($line.StartsWith('#') -or $line.StartsWith('^') -or -not $line.Trim()) { continue }
            $sp = $line.IndexOf(' ')
            if ($sp -lt 0) { continue }
            $ref = $line.Substring($sp + 1).Trim()
            if ($ref.StartsWith('refs/heads/')) {
                $name = $ref.Substring(11)
                if (-not ($result | Where-Object { $_.Name -eq $name })) {
                    $result.Add([pscustomobject]@{ Name = $name; Id = $line.Substring(0, $sp); IsCurrent = ($name -eq $current) })
                }
            }
        }
    }
    return @($result | Sort-Object Name)
}

function New-GenAIGitBranch {
    <# .SYNOPSIS Create a branch ref pointing at StartId (defaults to HEAD). #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Name, [string]$StartId)
    if (-not $StartId) { $StartId = (Get-GenAIGitHead -RepoPath $RepoPath).Id }
    if (-not $StartId) { throw "Cannot create branch '$Name': no commit to point at." }
    $file = Join-Path $RepoPath ".git\refs\heads\$($Name -replace '/', '\')"
    if (Test-Path -LiteralPath $file) { throw "Branch '$Name' already exists." }
    Set-GenAIGitRef -RepoPath $RepoPath -Name "refs/heads/$Name" -Id $StartId
}

function Remove-GenAIGitBranch {
    <# .SYNOPSIS Delete a local branch ref (refuses the current branch). #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Name)
    $head = Get-GenAIGitHead -RepoPath $RepoPath
    if ($head.Symbolic -and $head.Ref -eq "refs/heads/$Name") { throw "Cannot delete the current branch '$Name'." }
    $file = Join-Path $RepoPath ".git\refs\heads\$($Name -replace '/', '\')"
    if (-not (Test-Path -LiteralPath $file)) { throw "Branch '$Name' not found." }
    Remove-Item -LiteralPath $file -Force
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitBranch.Tests.ps1 -Output Detailed"`
Expected: PASS (run with git available).

- [ ] **Step 5: Lint**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitRefs.ps1,./Private/GenAIGitBranch.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"`
Expected: 0 Errors. (If the comma-list errors in your shell, lint each file separately.)

- [ ] **Step 6: Commit**

```
git add Private/GenAIGitRefs.ps1 Private/GenAIGitBranch.ps1 tests/Private.GitBranch.Tests.ps1
git commit -m "feat: git ref writer + branch list/create/delete" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: Commit (`New-GenAIGitCommit`)

**Files:**
- Create: `Private/GenAIGitCommit.ps1`
- Test: `tests/Private.GitCommit.Tests.ps1`

**Interfaces:**
- Consumes: `Read-GenAIGitIndex` (2a), `ConvertTo-GenAIGitTree` (Task 1), `Get-GenAIGitHead` (1a), `Set-GenAIGitRef` (Task 2), `Write-GenAIGitObject` (1a).
- Produces: `New-GenAIGitCommit -RepoPath <dir> -Message <string> [-Name <string='PowerGenAI'>] [-Email <string='powergenai@localhost'>] [-Date <DateTimeOffset>]` → `string` commit id. Builds a tree from the index, writes a commit object (parent = current HEAD id, omitted for a root commit), and advances the current branch (or detached HEAD). `-Date` defaults to now.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitCommit.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'New-GenAIGitCommit' {
    It 'creates a root commit whose content hashes to its id and advances HEAD' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "hello`n")
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            $date = [System.DateTimeOffset]::FromUnixTimeSeconds(1700000000).ToOffset([TimeSpan]::Zero)
            $id = New-GenAIGitCommit -RepoPath $repo -Message 'first' -Name 'A' -Email 'a@x' -Date $date
            $o = Get-GenAIGitObject -RepoPath $repo -Id $id
            $o.Type | Should -Be 'commit'
            (Get-GenAIGitObjectId -Type 'commit' -Content $o.Content) | Should -Be $id
            (Get-GenAIGitHead -RepoPath $repo).Id | Should -Be $id
            @(Get-GenAIGitLog -RepoPath $repo).Id | Should -Contain $id
        }
    }
    It 'sets the parent of a second commit to the first' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'one')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            $d1 = [System.DateTimeOffset]::FromUnixTimeSeconds(1700000000).ToOffset([TimeSpan]::Zero)
            $c1 = New-GenAIGitCommit -RepoPath $repo -Message 'one' -Name 'A' -Email 'a@x' -Date $d1
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'two')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            $d2 = [System.DateTimeOffset]::FromUnixTimeSeconds(1700000100).ToOffset([TimeSpan]::Zero)
            $c2 = New-GenAIGitCommit -RepoPath $repo -Message 'two' -Name 'A' -Email 'a@x' -Date $d2
            $commit = ConvertFrom-GenAIGitCommit -Content (Get-GenAIGitObject -RepoPath $repo -Id $c2).Content
            @($commit.Parents) | Should -Be @($c1)
        }
    }
}

Describe 'New-GenAIGitCommit cross-checks with git' -Skip:(-not $HasGit) {
    It 'produces a commit git reads, with a clean status afterwards' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "hello`n")
            New-Item -ItemType Directory -Path (Join-Path $repo 'sub') -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $repo 'sub\b.txt'), "beta`n")
            Add-GenAIGitFile -RepoPath $repo -Path @('a.txt', 'sub/b.txt')
            $date = [System.DateTimeOffset]::FromUnixTimeSeconds(1700000000).ToOffset([TimeSpan]::Zero)
            $id = New-GenAIGitCommit -RepoPath $repo -Message 'engine commit' -Name 'A' -Email 'a@x' -Date $date
            (git -C $repo cat-file -t $id).Trim() | Should -Be 'commit'
            (git -C $repo log --format='%s') | Should -Contain 'engine commit'
            git -C $repo fsck *>$null; $LASTEXITCODE | Should -Be 0
            (git -C $repo status --porcelain) | Should -BeNullOrEmpty
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitCommit.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitCommit.ps1`:

```powershell
function New-GenAIGitCommit {
    <# .SYNOPSIS Build a tree from the index, write a commit object, and advance the current branch. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$Message,
        [string]$Name = 'PowerGenAI',
        [string]$Email = 'powergenai@localhost',
        [System.DateTimeOffset]$Date = [System.DateTimeOffset]::Now
    )
    $entries = Read-GenAIGitIndex -RepoPath $RepoPath
    $tree = ConvertTo-GenAIGitTree -RepoPath $RepoPath -Entries $entries
    $head = Get-GenAIGitHead -RepoPath $RepoPath
    $epoch = $Date.ToUnixTimeSeconds()
    $off = $Date.Offset
    $sign = if ($off.Ticks -lt 0) { '-' } else { '+' }
    $tz = '{0}{1:00}{2:00}' -f $sign, [Math]::Abs($off.Hours), [Math]::Abs($off.Minutes)
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append("tree $tree`n")
    if ($head.Id) { [void]$sb.Append("parent $($head.Id)`n") }
    [void]$sb.Append("author $Name <$Email> $epoch $tz`n")
    [void]$sb.Append("committer $Name <$Email> $epoch $tz`n")
    [void]$sb.Append("`n")
    $msg = if ($Message.EndsWith("`n")) { $Message } else { "$Message`n" }
    [void]$sb.Append($msg)
    $content = [System.Text.Encoding]::UTF8.GetBytes($sb.ToString())
    $commitId = Write-GenAIGitObject -RepoPath $RepoPath -Type 'commit' -Content $content
    if ($head.Symbolic) {
        Set-GenAIGitRef -RepoPath $RepoPath -Name $head.Ref -Id $commitId
    } else {
        [System.IO.File]::WriteAllText((Join-Path $RepoPath '.git\HEAD'), "$commitId`n")
    }
    return $commitId
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitCommit.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Verify module load + full suite**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; `$r = Invoke-Pester -Path ./tests -Output None -PassThru; 'PASSED=' + `$r.PassedCount + ' FAILED=' + `$r.FailedCount"` → `FAILED=0`.

- [ ] **Step 6: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitCommit.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/GenAIGitCommit.ps1 tests/Private.GitCommit.Tests.ps1
git commit -m "feat: git commit (tree from index + commit object + ref advance)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Notes for the implementer

- Run on a machine WITH git so the cross-validation Describes execute; the empty-tree, hash-back, and parent tests run regardless.
- The engine code must NEVER call `git` — only tests do.
- **Tree sort is the subtle part:** a subtree sorts as if its name has a trailing `/`. The `ConvertTo-GenAIGitTree` comparator appends `/` to directory names before `CompareOrdinal`. The `git write-tree` equality test is the proof — if it fails, the sort or serialization is wrong.
- Tree modes: files `100644` (from the index mode), subtrees `40000` (no leading zero).
- `New-GenAIGitCommit` ensures the message ends with `\n`; a root commit omits the `parent` line; identity line is `Name <Email> <epoch> <tz>` with `tz` like `+0000`.
- Do not touch files other than those named per task.
