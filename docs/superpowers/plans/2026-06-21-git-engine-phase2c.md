# Git Engine Phase 2c — Status + Diff + Checkout — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Complete the engine's read-side inspection and restore — flatten trees, a git-parity `.gitignore` matcher, `Get-GenAIGitStatus`, a unified line `diff`, and `checkout`/restore.

**Architecture:** New `Private/` functions. `Expand-GenAIGitTree` flattens a tree to paths. `Test-GenAIGitIgnored` evaluates git ignore rules (full semantics). `Get-GenAIGitStatus` compares HEAD tree / index / working tree (pruning ignored dirs) into staged/unstaged/untracked. `Get-GenAIGitDiff` produces a unified line diff (shortest edit script via LCS). `Restore-GenAIGitTree` writes a commit/tree into the working dir + index.

**Tech Stack:** PowerShell 7.6+ (.NET 9), Pester 5. Cross-validation tests use the real `git` CLI (dev/CI), auto-skip when absent.

## Global Constraints

- PowerShell 7.6+ (pwsh) only; modern syntax welcome.
- **Pure PowerShell + .NET BCL only — no external binary, no DLL, NO `git.exe` at RUNTIME.** (`git` is used only by tests as an oracle.)
- SHA-1 ids; explicit `-RepoPath` (no ambient cwd / `Get-Location`). Bytes as-is.
- All engine code is `Private/` (ships to IL5). Tests `tests/` (dev-only). No Public functions, no slash commands.
- Tests: Pester 5, `InModuleScope PowerGenAI`, `Import-PowerGenAIForTest`. **Engine never calls `git`.** Pure-logic tests (diff, tree-flatten via engine commits) run without git; git-cross-validation Describes are `-Skip:(-not $HasGit)`, build repos under `TestDrive` with `git -C <dir>`.
- Lint each modified impl `.ps1` → 0 Errors (Warnings OK). UTF-8 (BOM-less ok).
- One commit per task, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`

## Building on earlier phases (already merged)

- `Get-GenAIGitObject`, `ConvertFrom-GenAIGitTree`, `ConvertFrom-GenAIGitCommit`, `Get-GenAIGitObjectId` (1a/1b).
- `Read-GenAIGitIndex`, `Write-GenAIGitIndex`, `Initialize-GenAIGitRepo`, `Add-GenAIGitFile` (2a).
- `Get-GenAIGitHead`, `New-GenAIGitCommit`, `ConvertTo-GenAIGitTree` (1a/2b).

## File structure

- `Private/GenAIGitTreeRead.ps1` — Task 1: `Expand-GenAIGitTree`.
- `Private/GenAIGitIgnore.ps1` — Task 2: `Test-GenAIGitIgnored` (+ helpers).
- `Private/GenAIGitStatus.ps1` — Task 3: `Get-GenAIGitWorkingFile`, `Get-GenAIGitStatus`.
- `Private/GenAIGitDiff.ps1` — Task 4: `Get-GenAIGitDiffLine`, `Get-GenAIGitDiff`.
- `Private/GenAIGitCheckout.ps1` — Task 5: `Restore-GenAIGitTree`.

Tests: `tests/Private.GitTreeRead.Tests.ps1`, `tests/Private.GitIgnore.Tests.ps1`, `tests/Private.GitStatus.Tests.ps1`, `tests/Private.GitDiff.Tests.ps1`, `tests/Private.GitCheckout.Tests.ps1`.

---

### Task 1: Flatten a tree (`Expand-GenAIGitTree`)

**Files:**
- Create: `Private/GenAIGitTreeRead.ps1`
- Test: `tests/Private.GitTreeRead.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIGitObject`, `ConvertFrom-GenAIGitTree` (1a); for tests: `Initialize-GenAIGitRepo`/`Add-GenAIGitFile`/`New-GenAIGitCommit`/`Get-GenAIGitHead`/`ConvertFrom-GenAIGitCommit`.
- Produces: `Expand-GenAIGitTree -RepoPath <dir> -TreeId <40hex> [-Prefix <string>]` → `object[]` of `@{ Path (forward-slash); Mode; Id }` for every blob under the tree (recursing subtrees). Throws if the id is not a tree.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitTreeRead.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Expand-GenAIGitTree' {
    It 'flattens a committed tree to its blob paths (no git needed)' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            New-Item -ItemType Directory -Path (Join-Path $repo 'sub') -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $repo 'sub\b.txt'), 'B')
            Add-GenAIGitFile -RepoPath $repo -Path @('a.txt', 'sub/b.txt')
            $date = [System.DateTimeOffset]::FromUnixTimeSeconds(1700000000).ToOffset([TimeSpan]::Zero)
            $commit = New-GenAIGitCommit -RepoPath $repo -Message 'c' -Name 'A' -Email 'a@x' -Date $date
            $tree = (ConvertFrom-GenAIGitCommit -Content (Get-GenAIGitObject -RepoPath $repo -Id $commit).Content).Tree
            $flat = @(Expand-GenAIGitTree -RepoPath $repo -TreeId $tree)
            ($flat.Path | Sort-Object) | Should -Be @('a.txt', 'sub/b.txt')
            ($flat | Where-Object Path -eq 'sub/b.txt').Mode | Should -Be '100644'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitTreeRead.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitTreeRead.ps1`:

```powershell
function Expand-GenAIGitTree {
    <# .SYNOPSIS Recursively flatten a tree object to @{ Path; Mode; Id } blob entries. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$TreeId, [string]$Prefix = '')
    $obj = Get-GenAIGitObject -RepoPath $RepoPath -Id $TreeId
    if ($obj.Type -ne 'tree') { throw "Object $TreeId is a '$($obj.Type)', not a tree." }
    $result = [System.Collections.Generic.List[object]]::new()
    foreach ($e in (ConvertFrom-GenAIGitTree -Content $obj.Content)) {
        $path = if ($Prefix) { "$Prefix/$($e.Name)" } else { $e.Name }
        if ($e.Mode -eq '40000') {
            foreach ($child in (Expand-GenAIGitTree -RepoPath $RepoPath -TreeId $e.Id -Prefix $path)) { $result.Add($child) }
        } else {
            $result.Add([pscustomobject]@{ Path = $path; Mode = $e.Mode; Id = $e.Id })
        }
    }
    return $result.ToArray()
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitTreeRead.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitTreeRead.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/GenAIGitTreeRead.ps1 tests/Private.GitTreeRead.Tests.ps1
git commit -m "feat: flatten a git tree to blob paths (Expand-GenAIGitTree)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: `.gitignore` matcher (git parity)

**Files:**
- Create: `Private/GenAIGitIgnore.ps1`
- Test: `tests/Private.GitIgnore.Tests.ps1`

**Interfaces:**
- Consumes: nothing.
- Produces: `Test-GenAIGitIgnored -RepoPath <dir> -RelPath <forward-slash relpath> [-IsDir]` → `[bool]`. Evaluates all `.gitignore` files from the repo root down to the path's directory (deeper files and later lines take precedence; `!` re-includes), matching git's ignore semantics. Helpers may be added in the same file (e.g. `Convert-GenAIGitIgnoreGlob`, `Get-GenAIGitIgnoreRule`).

**PARITY IS THE SPEC.** The cross-validation test below builds a layered `.gitignore` fixture and asserts `Test-GenAIGitIgnored` agrees with `git check-ignore` for EVERY path in a broad matrix. Iterate the matcher until the whole matrix agrees with git. A reference implementation is given in Step 3 as a strong starting point; refine it against the oracle. Document any single path that genuinely cannot be matched (there should be none for the matrix below).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitIgnore.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Test-GenAIGitIgnored matches git check-ignore' -Skip:(-not $HasGit) {
    BeforeAll {
        $repo = Join-Path $TestDrive 'ign'
        New-Item -ItemType Directory -Path $repo -Force | Out-Null
        git -C $repo init -q
        # root .gitignore covering the common feature matrix
        @(
            '*.log'
            'build/'
            '/root-only.txt'
            'doc/*.tmp'
            '!keep.log'
            'temp?'
            '**/cache'
            'a/**/z'
        ) | Set-Content (Join-Path $repo '.gitignore')
        # nested .gitignore (deeper precedence)
        New-Item -ItemType Directory -Path (Join-Path $repo 'sub') -Force | Out-Null
        @('!important.log', '*.bak') | Set-Content (Join-Path $repo 'sub\.gitignore')
        $script:Repo = $repo
        $script:Paths = @(
            'x.log','keep.log','sub/important.log','sub/y.bak','build/out.o','build','root-only.txt',
            'a/root-only.txt','doc/note.tmp','doc/note.txt','temps','tempXY','deep/dir/cache','cache',
            'a/m/n/z','a/z','plain.txt','sub/keep.log'
        )
    }
    It 'agrees with git check-ignore for every path in the matrix' {
        InModuleScope PowerGenAI -Parameters @{ Repo = $script:Repo; Paths = $script:Paths } {
            param($Repo, $Paths)
            foreach ($p in $Paths) {
                git -C $Repo check-ignore -q -- $p
                $gitIgnored = ($LASTEXITCODE -eq 0)
                $isDir = Test-Path -LiteralPath (Join-Path $Repo ($p -replace '/', '\')) -PathType Container
                $mine = Test-GenAIGitIgnored -RepoPath $Repo -RelPath $p -IsDir:$isDir
                "$p=$mine" | Should -Be "$p=$gitIgnored"
            }
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitIgnore.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation (reference; refine to parity)**

Create `Private/GenAIGitIgnore.ps1`:

```powershell
function Convert-GenAIGitIgnoreGlob {
    <# .SYNOPSIS Translate a gitignore glob (no leading !, no trailing /) to a .NET regex body. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Glob, [switch]$Anchored)
    $sb = [System.Text.StringBuilder]::new()
    $i = 0; $n = $Glob.Length
    while ($i -lt $n) {
        $c = $Glob[$i]
        if ($c -eq '*') {
            if ($i + 1 -lt $n -and $Glob[$i + 1] -eq '*') {
                $i += 2
                if ($i -lt $n -and $Glob[$i] -eq '/') { [void]$sb.Append('(?:.*/)?'); $i++ }
                else { [void]$sb.Append('.*') }
            } else { [void]$sb.Append('[^/]*'); $i++ }
        } elseif ($c -eq '?') { [void]$sb.Append('[^/]'); $i++ }
        elseif ($c -eq '[') {
            [void]$sb.Append('['); $i++
            if ($i -lt $n -and ($Glob[$i] -eq '!' -or $Glob[$i] -eq '^')) { [void]$sb.Append('^'); $i++ }
            if ($i -lt $n -and $Glob[$i] -eq ']') { [void]$sb.Append('\]'); $i++ }
            while ($i -lt $n -and $Glob[$i] -ne ']') {
                if ($Glob[$i] -eq '\') { [void]$sb.Append('\' + $Glob[$i + 1]); $i += 2 }
                else { [void]$sb.Append($Glob[$i]); $i++ }
            }
            [void]$sb.Append(']'); $i++
        } elseif ($c -eq '\') {
            if ($i + 1 -lt $n) { [void]$sb.Append([regex]::Escape([string]$Glob[$i + 1])); $i += 2 } else { $i++ }
        } else { [void]$sb.Append([regex]::Escape([string]$c)); $i++ }
    }
    $body = $sb.ToString()
    $prefix = if ($Anchored) { '^' } else { '^(?:.*/)?' }
    return $prefix + $body + '(?:/.*)?$'
}

function Get-GenAIGitIgnoreRule {
    <# .SYNOPSIS Load all .gitignore files under RepoPath as ordered rules (shallow dirs first). #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath)
    $rules = [System.Collections.Generic.List[object]]::new()
    $files = Get-ChildItem -LiteralPath $RepoPath -Recurse -File -Filter '.gitignore' -Force |
        Where-Object { $_.FullName -notmatch '\\\.git\\' } |
        Sort-Object { ($_.DirectoryName.Length) }
    foreach ($f in $files) {
        $base = $f.DirectoryName.Substring($RepoPath.Length).TrimStart('\') -replace '\\', '/'
        foreach ($raw in (Get-Content -LiteralPath $f.FullName)) {
            $line = $raw -replace '\s+$', ''
            if ($line -eq '' -or $line.StartsWith('#')) { continue }
            $neg = $false
            if ($line.StartsWith('!')) { $neg = $true; $line = $line.Substring(1) }
            elseif ($line.StartsWith('\#') -or $line.StartsWith('\!')) { $line = $line.Substring(1) }
            $dirOnly = $false
            if ($line.EndsWith('/')) { $dirOnly = $true; $line = $line.Substring(0, $line.Length - 1) }
            $anchored = $line.TrimEnd('/').Contains('/')
            if ($line.StartsWith('/')) { $line = $line.Substring(1) }
            $rules.Add([pscustomobject]@{
                Base = $base; Negation = $neg; DirOnly = $dirOnly
                Regex = (Convert-GenAIGitIgnoreGlob -Glob $line -Anchored:$anchored)
            })
        }
    }
    return $rules.ToArray()
}

function Test-GenAIGitIgnored {
    <# .SYNOPSIS Decide whether RelPath is ignored, matching git's ignore precedence/semantics. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$RelPath, [switch]$IsDir)
    $rel = $RelPath -replace '\\', '/'
    $rules = Get-GenAIGitIgnoreRule -RepoPath $RepoPath
    $ignored = $false
    foreach ($r in $rules) {
        # rule applies only to paths under its base directory
        if ($r.Base -ne '' -and -not ($rel -eq $r.Base -or $rel.StartsWith($r.Base + '/'))) { continue }
        $sub = if ($r.Base -eq '') { $rel } else { $rel.Substring($r.Base.Length + 1) }
        if ($r.DirOnly -and -not $IsDir -and $sub -notmatch '/') {
            # a dir-only rule cannot match a plain file at the leaf, but can match an ancestor dir
            continue
        }
        if ($sub -match $r.Regex) { $ignored = -not $r.Negation }
    }
    return $ignored
}
```

> Notes for parity: `Get-ChildItem -Recurse` excludes `.git` via the `-notmatch` filter. The `DirOnly` leaf rule is the subtle case — refine the guard so a `build/` rule ignores the `build` directory and everything under it but not a sibling file named `build`. Run the matrix and iterate `Convert-GenAIGitIgnoreGlob` / `Test-GenAIGitIgnored` until `git check-ignore` agreement is total.

- [ ] **Step 4: Run the test; iterate to full parity**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitIgnore.Tests.ps1 -Output Detailed"`
Expected: PASS — every matrix path agrees with `git check-ignore`. If any disagree, fix the matcher and re-run until all agree.

- [ ] **Step 5: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitIgnore.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/GenAIGitIgnore.ps1 tests/Private.GitIgnore.Tests.ps1
git commit -m "feat: gitignore matcher (git check-ignore parity)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: Working scan + status (`Get-GenAIGitStatus`)

**Files:**
- Create: `Private/GenAIGitStatus.ps1`
- Test: `tests/Private.GitStatus.Tests.ps1`

**Interfaces:**
- Consumes: `Test-GenAIGitIgnored` (Task 2), `Expand-GenAIGitTree` (Task 1), `Read-GenAIGitIndex` (2a), `Get-GenAIGitHead`/`Get-GenAIGitObject`/`ConvertFrom-GenAIGitCommit`/`Get-GenAIGitObjectId` (1a/1b).
- Produces:
  - `Get-GenAIGitWorkingFile -RepoPath <dir>` → `string[]` of repo-relative (forward-slash) non-ignored file paths, pruning ignored directories (so an ignored dir's whole subtree is excluded — git's parent-exclusion rule).
  - `Get-GenAIGitStatus -RepoPath <dir>` → `pscustomobject @{ Branch; Staged; Unstaged; Untracked }` where Staged/Unstaged are `@{ Path; State }` lists (`State` in `added|modified|deleted`) and Untracked is a `string[]`.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitStatus.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Get-GenAIGitStatus (engine-only)' {
    It 'classifies staged-added, untracked, and committed-then-modified' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'committed.txt'), 'v1')
            Add-GenAIGitFile -RepoPath $repo -Path 'committed.txt'
            $date = [System.DateTimeOffset]::FromUnixTimeSeconds(1700000000).ToOffset([TimeSpan]::Zero)
            New-GenAIGitCommit -RepoPath $repo -Message 'init' -Name 'A' -Email 'a@x' -Date $date | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $repo 'committed.txt'), 'v2-changed')   # unstaged modify
            [System.IO.File]::WriteAllText((Join-Path $repo 'staged.txt'), 'new')
            Add-GenAIGitFile -RepoPath $repo -Path 'staged.txt'                               # staged add
            [System.IO.File]::WriteAllText((Join-Path $repo 'untracked.txt'), 'free')         # untracked
            $st = Get-GenAIGitStatus -RepoPath $repo
            ($st.Staged | Where-Object Path -eq 'staged.txt').State | Should -Be 'added'
            ($st.Unstaged | Where-Object Path -eq 'committed.txt').State | Should -Be 'modified'
            $st.Untracked | Should -Contain 'untracked.txt'
        }
    }
}

Describe 'Get-GenAIGitStatus matches git status --porcelain' -Skip:(-not $HasGit) {
    It 'agrees with git on a mixed working tree (incl. ignored)' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            git -C $repo init -q
            git -C $repo config user.email 'a@x' ; git -C $repo config user.name 'A'
            Set-Content (Join-Path $repo '.gitignore') '*.log'
            Set-Content (Join-Path $repo 'tracked.txt') 'one'
            git -C $repo add -A ; git -C $repo commit -qm first
            Set-Content (Join-Path $repo 'tracked.txt') 'two'      # modified (unstaged)
            Set-Content (Join-Path $repo 'fresh.txt') 'new'        # untracked
            Set-Content (Join-Path $repo 'noise.log') 'ignored'    # ignored -> NOT untracked
            $st = Get-GenAIGitStatus -RepoPath $repo
            # git porcelain: ' M tracked.txt' and '?? fresh.txt'; noise.log absent
            $untracked = @($st.Untracked)
            $untracked | Should -Contain 'fresh.txt'
            $untracked | Should -Not -Contain 'noise.log'
            ($st.Unstaged | Where-Object Path -eq 'tracked.txt').State | Should -Be 'modified'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitStatus.Tests.ps1 -Output Detailed"`
Expected: FAIL — functions not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitStatus.ps1`:

```powershell
function Get-GenAIGitWorkingFile {
    <# .SYNOPSIS List repo-relative non-ignored working files, pruning ignored directories. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath)
    $result = [System.Collections.Generic.List[string]]::new()
    $stack = [System.Collections.Generic.Stack[string]]::new()
    $stack.Push('')   # relative dir, '' = root
    while ($stack.Count -gt 0) {
        $relDir = $stack.Pop()
        $absDir = if ($relDir) { Join-Path $RepoPath ($relDir -replace '/', '\') } else { $RepoPath }
        foreach ($item in (Get-ChildItem -LiteralPath $absDir -Force)) {
            if ($item.Name -eq '.git') { continue }
            $rel = if ($relDir) { "$relDir/$($item.Name)" } else { $item.Name }
            if ($item.PSIsContainer) {
                if (-not (Test-GenAIGitIgnored -RepoPath $RepoPath -RelPath $rel -IsDir)) { $stack.Push($rel) }
            } else {
                if (-not (Test-GenAIGitIgnored -RepoPath $RepoPath -RelPath $rel)) { $result.Add($rel) }
            }
        }
    }
    return $result.ToArray()
}

function Get-GenAIGitStatus {
    <# .SYNOPSIS Compare HEAD tree / index / working tree into staged, unstaged, untracked. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath)
    $head = Get-GenAIGitHead -RepoPath $RepoPath
    $branch = if ($head.Symbolic) { $head.Ref -replace '^refs/heads/', '' } else { '(detached)' }
    $headMap = @{}
    if ($head.Id) {
        $commit = ConvertFrom-GenAIGitCommit -Content (Get-GenAIGitObject -RepoPath $RepoPath -Id $head.Id).Content
        foreach ($e in (Expand-GenAIGitTree -RepoPath $RepoPath -TreeId $commit.Tree)) { $headMap[$e.Path] = $e.Id }
    }
    $idxMap = @{}
    foreach ($e in (Read-GenAIGitIndex -RepoPath $RepoPath)) { $idxMap[$e.Path] = $e.Id }

    $staged = [System.Collections.Generic.List[object]]::new()
    foreach ($p in $idxMap.Keys) {
        if (-not $headMap.ContainsKey($p)) { $staged.Add([pscustomobject]@{ Path = $p; State = 'added' }) }
        elseif ($headMap[$p] -ne $idxMap[$p]) { $staged.Add([pscustomobject]@{ Path = $p; State = 'modified' }) }
    }
    foreach ($p in $headMap.Keys) {
        if (-not $idxMap.ContainsKey($p)) { $staged.Add([pscustomobject]@{ Path = $p; State = 'deleted' }) }
    }

    $work = Get-GenAIGitWorkingFile -RepoPath $RepoPath
    $workSet = [System.Collections.Generic.HashSet[string]]::new([string[]]$work)
    $unstaged = [System.Collections.Generic.List[object]]::new()
    foreach ($p in $idxMap.Keys) {
        $abs = Join-Path $RepoPath ($p -replace '/', '\')
        if (-not (Test-Path -LiteralPath $abs)) { $unstaged.Add([pscustomobject]@{ Path = $p; State = 'deleted' }); continue }
        $bytes = [System.IO.File]::ReadAllBytes($abs)
        if ((Get-GenAIGitObjectId -Type 'blob' -Content $bytes) -ne $idxMap[$p]) {
            $unstaged.Add([pscustomobject]@{ Path = $p; State = 'modified' })
        }
    }
    $untracked = [System.Collections.Generic.List[string]]::new()
    foreach ($p in $work) { if (-not $idxMap.ContainsKey($p)) { $untracked.Add($p) } }

    return [pscustomobject]@{
        Branch = $branch
        Staged = $staged.ToArray()
        Unstaged = $unstaged.ToArray()
        Untracked = $untracked.ToArray()
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitStatus.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitStatus.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/GenAIGitStatus.ps1 tests/Private.GitStatus.Tests.ps1
git commit -m "feat: git status (staged/unstaged/untracked, ignored-aware)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 4: Unified line diff (`Get-GenAIGitDiff`)

**Files:**
- Create: `Private/GenAIGitDiff.ps1`
- Test: `tests/Private.GitDiff.Tests.ps1`

**Interfaces:**
- Consumes: `Read-GenAIGitIndex`, `Get-GenAIGitObject`, `Resolve-GenAIGitId` (for the working-vs-index wrapper).
- Produces:
  - `Get-GenAIGitDiffLine -OldLines <string[]> -NewLines <string[]> [-Context <int=3>]` → `string[]` unified-diff hunk lines (`@@ -a,b +c,d @@`, ` ` context, `-` removed, `+` added) computed via a shortest-edit-script LCS. Returns `@()` when identical.
  - `Get-GenAIGitDiff -RepoPath <dir> -Path <relpath>` → `string` unified diff of the staged blob (index, else HEAD) vs the working file (binary files → `'Binary files differ'`).

> Note: we use an LCS-based shortest edit script (output-equivalent to git's Myers for line diffs); hunk choices may differ cosmetically from git, so we test the algorithm deterministically rather than byte-matching git output.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitDiff.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIGitDiffLine' {
    It 'returns no hunks for identical input' {
        InModuleScope PowerGenAI {
            @(Get-GenAIGitDiffLine -OldLines @('a', 'b') -NewLines @('a', 'b')).Count | Should -Be 0
        }
    }
    It 'shows a replaced middle line with context' {
        InModuleScope PowerGenAI {
            $h = @(Get-GenAIGitDiffLine -OldLines @('a', 'b', 'c') -NewLines @('a', 'x', 'c'))
            ($h | Where-Object { $_ -eq '-b' }).Count | Should -Be 1
            ($h | Where-Object { $_ -eq '+x' }).Count | Should -Be 1
            ($h | Where-Object { $_ -eq ' a' }).Count | Should -Be 1
            ($h | Where-Object { $_ -eq ' c' }).Count | Should -Be 1
            ($h | Where-Object { $_ -like '@@*' }).Count | Should -Be 1
        }
    }
    It 'handles pure additions' {
        InModuleScope PowerGenAI {
            $h = @(Get-GenAIGitDiffLine -OldLines @('a') -NewLines @('a', 'b', 'c'))
            ($h | Where-Object { $_ -eq '+b' }).Count | Should -Be 1
            ($h | Where-Object { $_ -eq '+c' }).Count | Should -Be 1
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitDiff.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitDiff.ps1`:

```powershell
function Get-GenAIGitDiffLine {
    <# .SYNOPSIS Unified line diff (LCS shortest edit script) -> hunk lines; @() if identical. #>
    [CmdletBinding()]
    param([string[]]$OldLines = @(), [string[]]$NewLines = @(), [int]$Context = 3)
    $m = $OldLines.Count; $n = $NewLines.Count
    # LCS length table
    $lcs = New-Object 'int[,]' ($m + 1), ($n + 1)
    for ($i = $m - 1; $i -ge 0; $i--) {
        for ($j = $n - 1; $j -ge 0; $j--) {
            if ($OldLines[$i] -ceq $NewLines[$j]) { $lcs[$i, $j] = $lcs[$i + 1, $j + 1] + 1 }
            else { $lcs[$i, $j] = [Math]::Max($lcs[$i + 1, $j], $lcs[$i, $j + 1]) }
        }
    }
    # backtrack into an op list: @{ Op='=','-','+'; Text }
    $ops = [System.Collections.Generic.List[object]]::new()
    $i = 0; $j = 0
    while ($i -lt $m -and $j -lt $n) {
        if ($OldLines[$i] -ceq $NewLines[$j]) { $ops.Add(@{ Op = '='; Text = $OldLines[$i] }); $i++; $j++ }
        elseif ($lcs[$i + 1, $j] -ge $lcs[$i, $j + 1]) { $ops.Add(@{ Op = '-'; Text = $OldLines[$i] }); $i++ }
        else { $ops.Add(@{ Op = '+'; Text = $NewLines[$j] }); $j++ }
    }
    while ($i -lt $m) { $ops.Add(@{ Op = '-'; Text = $OldLines[$i] }); $i++ }
    while ($j -lt $n) { $ops.Add(@{ Op = '+'; Text = $NewLines[$j] }); $j++ }
    if (-not ($ops | Where-Object { $_.Op -ne '=' })) { return @() }

    # group into hunks with up to $Context equal lines around changes
    $out = [System.Collections.Generic.List[string]]::new()
    $k = 0; $count = $ops.Count
    while ($k -lt $count) {
        if ($ops[$k].Op -eq '=') { $k++; continue }
        # start of a change run: include leading context already emitted? Simpler: find run bounds
        $start = $k
        $lead = [Math]::Min($Context, $start - 0)
        # collect change region extended by trailing context
        $end = $k
        while ($end -lt $count) {
            if ($ops[$end].Op -ne '=') { $end++; continue }
            # allow up to 2*Context consecutive '=' to bridge; else stop
            $run = 0; $t = $end
            while ($t -lt $count -and $ops[$t].Op -eq '=') { $run++; $t++ }
            if ($run -le ($Context * 2) -and $t -lt $count) { $end = $t } else { break }
        }
        $hunkStart = [Math]::Max(0, $start - $Context)
        $hunkEnd = [Math]::Min($count, $end + $Context)
        $oStart = 1; $nStart = 1; $oCount = 0; $nCount = 0
        for ($z = 0; $z -lt $hunkStart; $z++) { if ($ops[$z].Op -ne '+') { $oStart++ }; if ($ops[$z].Op -ne '-') { $nStart++ } }
        $body = [System.Collections.Generic.List[string]]::new()
        for ($z = $hunkStart; $z -lt $hunkEnd; $z++) {
            switch ($ops[$z].Op) {
                '=' { $body.Add(' ' + $ops[$z].Text); $oCount++; $nCount++ }
                '-' { $body.Add('-' + $ops[$z].Text); $oCount++ }
                '+' { $body.Add('+' + $ops[$z].Text); $nCount++ }
            }
        }
        $out.Add("@@ -$oStart,$oCount +$nStart,$nCount @@")
        foreach ($b in $body) { $out.Add($b) }
        $k = $hunkEnd
    }
    return $out.ToArray()
}

function Get-GenAIGitDiff {
    <# .SYNOPSIS Unified diff of the staged/HEAD blob vs the working file for a path. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Path)
    $rel = $Path -replace '\\', '/'
    $oldBytes = $null
    foreach ($e in (Read-GenAIGitIndex -RepoPath $RepoPath)) {
        if ($e.Path -eq $rel) { $oldBytes = (Get-GenAIGitObject -RepoPath $RepoPath -Id $e.Id).Content; break }
    }
    $abs = Join-Path $RepoPath ($rel -replace '/', '\')
    $newBytes = if (Test-Path -LiteralPath $abs) { [System.IO.File]::ReadAllBytes($abs) } else { [byte[]]@() }
    if (($oldBytes -and ([Array]::IndexOf($oldBytes, [byte]0) -ge 0)) -or `
        ($newBytes -and ([Array]::IndexOf($newBytes, [byte]0) -ge 0))) {
        return 'Binary files differ'
    }
    $oldText = if ($oldBytes) { [System.Text.Encoding]::UTF8.GetString($oldBytes) } else { '' }
    $newText = if ($newBytes) { [System.Text.Encoding]::UTF8.GetString($newBytes) } else { '' }
    $oldLines = if ($oldText -eq '') { @() } else { $oldText -split "`n" }
    $newLines = if ($newText -eq '') { @() } else { $newText -split "`n" }
    return (Get-GenAIGitDiffLine -OldLines $oldLines -NewLines $newLines) -join "`n"
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitDiff.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitDiff.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/GenAIGitDiff.ps1 tests/Private.GitDiff.Tests.ps1
git commit -m "feat: unified line diff (LCS) for the git engine" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 5: Checkout / restore (`Restore-GenAIGitTree`)

**Files:**
- Create: `Private/GenAIGitCheckout.ps1`
- Test: `tests/Private.GitCheckout.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIGitObject`/`ConvertFrom-GenAIGitCommit` (1a), `Expand-GenAIGitTree` (Task 1), `Write-GenAIGitIndex` (2a).
- Produces: `Restore-GenAIGitTree -RepoPath <dir> -Id <commit-or-tree id>` → `$null`. Resolves a commit to its tree, writes each blob into the working tree (creating directories), and rewrites the index to match. Does not delete files absent from the tree (additive restore).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitCheckout.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
$HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

Describe 'Restore-GenAIGitTree' {
    It 'restores a modified file back to its committed content' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "original`n")
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            $date = [System.DateTimeOffset]::FromUnixTimeSeconds(1700000000).ToOffset([TimeSpan]::Zero)
            $c = New-GenAIGitCommit -RepoPath $repo -Message 'c' -Name 'A' -Email 'a@x' -Date $date
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'CLOBBERED')
            Restore-GenAIGitTree -RepoPath $repo -Id $c
            [System.IO.File]::ReadAllText((Join-Path $repo 'a.txt')) | Should -Be "original`n"
        }
    }
}

Describe 'Restore-GenAIGitTree leaves a clean git status' -Skip:(-not $HasGit) {
    It 'restores a nested tree git sees as clean' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "A`n")
            New-Item -ItemType Directory -Path (Join-Path $repo 'sub') -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $repo 'sub\b.txt'), "B`n")
            Add-GenAIGitFile -RepoPath $repo -Path @('a.txt', 'sub/b.txt')
            $date = [System.DateTimeOffset]::FromUnixTimeSeconds(1700000000).ToOffset([TimeSpan]::Zero)
            $c = New-GenAIGitCommit -RepoPath $repo -Message 'c' -Name 'A' -Email 'a@x' -Date $date
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'changed')
            Restore-GenAIGitTree -RepoPath $repo -Id $c
            (git -C $repo status --porcelain) | Should -BeNullOrEmpty
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitCheckout.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/GenAIGitCheckout.ps1`:

```powershell
function Restore-GenAIGitTree {
    <# .SYNOPSIS Write a commit/tree's blobs into the working tree and rewrite the index to match. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Id)
    $obj = Get-GenAIGitObject -RepoPath $RepoPath -Id $Id
    $treeId = if ($obj.Type -eq 'commit') { (ConvertFrom-GenAIGitCommit -Content $obj.Content).Tree }
              elseif ($obj.Type -eq 'tree') { $Id }
              else { throw "Object $Id is a '$($obj.Type)'; expected commit or tree." }
    $entries = Expand-GenAIGitTree -RepoPath $RepoPath -TreeId $treeId
    $indexEntries = [System.Collections.Generic.List[object]]::new()
    foreach ($e in $entries) {
        $blob = Get-GenAIGitObject -RepoPath $RepoPath -Id $e.Id
        $abs = Join-Path $RepoPath ($e.Path -replace '/', '\')
        $dir = Split-Path -Path $abs -Parent
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [System.IO.File]::WriteAllBytes($abs, $blob.Content)
        $indexEntries.Add([pscustomobject]@{ Path = $e.Path; Mode = $e.Mode; Id = $e.Id; Size = $blob.Content.Length })
    }
    Write-GenAIGitIndex -RepoPath $RepoPath -Entries @($indexEntries)
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitCheckout.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Verify module load + full suite**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; `$r = Invoke-Pester -Path ./tests -Output None -PassThru; 'PASSED=' + `$r.PassedCount + ' FAILED=' + `$r.FailedCount"` → `FAILED=0`.

- [ ] **Step 6: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/GenAIGitCheckout.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/GenAIGitCheckout.ps1 tests/Private.GitCheckout.Tests.ps1
git commit -m "feat: git checkout/restore a tree into the working dir + index" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Notes for the implementer

- Run on a machine WITH git so cross-validation Describes execute; the diff and engine-only Describes run regardless.
- The engine code must NEVER call `git` — only tests do.
- **Task 2 (.gitignore) is parity-gated:** the `git check-ignore` matrix is the spec. Iterate `Convert-GenAIGitIgnoreGlob` / `Test-GenAIGitIgnored` until every matrix path agrees with git. The reference code is a starting point, not necessarily complete — the dir-only leaf rule and `**` placements are the usual trouble spots.
- `Get-GenAIGitStatus` uses string-keyed hashtables; compare ids with `-ne`. Working-tree modification is detected by hashing the file (`Get-GenAIGitObjectId -Type blob`) — correct even though our index stores zero mtimes.
- `Get-GenAIGitDiffLine` uses `-ceq` (case-sensitive line equality). Diff output need not byte-match git.
- Do not touch files other than those named per task.
