# Session Git Cockpit — Plan 2: AI Commit Message + Git-Context Repoint

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make a bare `/git commit` (no `-m`) draft a commit message from the staged diff via the gateway and commit it after human confirmation; and repoint the skill git-context collectors to the pure-PowerShell engine scoped to the session repo.

**Architecture:** A staged-diff builder turns the index-vs-HEAD changes into text. The `/git commit` case, when given no `-m`, redacts that diff, asks the gateway (provider-agnostic `Invoke-GenAIBuildCall`) for a concise message, shows it via `Read-GenAIPrompt` to accept/edit/cancel, then commits. Separately, `Get-GenAISkillContext`'s `git-*` collectors are rewritten to call the engine against `$script:genAISessionWorkingDir` (no `git.exe`).

**Tech Stack:** PowerShell 7.6+ (.NET 9), the existing engine, `Invoke-GenAIBuildCall`, `Protect-GenAISensitiveText`, Pester 5.

## Global Constraints

- PowerShell 7.6+ (pwsh) only; modern syntax welcome.
- **No `git.exe` at runtime** — drive the engine. Repo = `$script:genAISessionWorkingDir` (fallback `(Get-Location).Path` only when empty). Every engine call passes `-RepoPath`.
- **Governance:** the AI generates only a commit *message*, never code; the message goes through the provider choke point (`Invoke-GenAIBuildCall`, model `(Get-GenAIDefaultModel)`) with the staged diff **redacted** via `Protect-GenAISensitiveText`; nothing commits without human confirmation through `Read-GenAIPrompt`. No model output is executed.
- Output via `Write-GenAIOutput -Text -Color`. Lint each modified impl `.ps1` → 0 Errors (Warnings OK). UTF-8 (BOM-less; ASCII hyphens in user-facing strings).
- Tests: Pester 5, `InModuleScope PowerGenAI`, `Import-PowerGenAIForTest`. Build repos with the engine on `TestDrive`, set `$script:genAISessionWorkingDir`; mock `Invoke-GenAIBuildCall`, `Read-GenAIPrompt`, and `Write-GenAIOutput`. No network/host/`git.exe`.
- One commit per task, message ending EXACTLY with:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`

## Building on (already merged)

- Engine: `Get-GenAIGitStatus`, `Get-GenAIGitHead`, `Get-GenAIGitObject`, `ConvertFrom-GenAIGitCommit`, `Expand-GenAIGitTree`, `Read-GenAIGitIndex`, `Get-GenAIGitDiffLine`, `New-GenAIGitCommit`.
- `Invoke-GenAIBuildCall -Messages <array> -Model <string> -Temperature <double> -MaxTokens <int>` → assistant text (throws on failure). `Protect-GenAISensitiveText -Text <string>` → redacted string. `Get-GenAIDefaultModel`. `Read-GenAIPrompt -Prompt <string>` → typed line. `Write-GenAIOutput -Text -Color`.
- Cockpit Plan 1: `Public/Invoke-GenAIGitCommand.ps1` with a `commit` case that currently, with no `-m`, prints "provide -m". This plan replaces that no-`-m` branch with the AI path.

## File structure

- `Private/Get-GenAIGitStagedDiff.ps1` — Task 1: build the staged (index-vs-HEAD) diff text.
- `Public/Invoke-GenAIGitCommand.ps1` — Task 2: replace the bare-`commit` branch with the AI path.
- `Private/Get-GenAISkillContext.ps1` — Task 3: repoint git collectors to the engine + session dir.

Tests: `tests/Private.GitStagedDiff.Tests.ps1`, `tests/Public.GitCommand.Tests.ps1` (extend), `tests/Private.SkillContextGit.Tests.ps1`.

---

### Task 1: Staged-diff builder (`Get-GenAIGitStagedDiff`)

**Files:**
- Create: `Private/Get-GenAIGitStagedDiff.ps1`
- Test: `tests/Private.GitStagedDiff.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIGitStatus`, `Get-GenAIGitHead`, `Get-GenAIGitObject`, `ConvertFrom-GenAIGitCommit`, `Expand-GenAIGitTree`, `Read-GenAIGitIndex`, `Get-GenAIGitDiffLine`.
- Produces: `Get-GenAIGitStagedDiff -RepoPath <dir>` → `string` — for each staged path, a `--- <path> (<state>)` header followed by the unified diff of the HEAD blob (old) vs the index blob (new). `''` when nothing is staged.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitStagedDiff.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIGitStagedDiff' {
    It 'returns empty when nothing is staged' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            Get-GenAIGitStagedDiff -RepoPath $repo | Should -BeNullOrEmpty
        }
    }
    It 'shows an added file and a modification to a committed file' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'tracked.txt'), "one`n")
            Add-GenAIGitFile -RepoPath $repo -Path 'tracked.txt'
            New-GenAIGitCommit -RepoPath $repo -Message 'init' -Name 'A' -Email 'a@x' | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $repo 'tracked.txt'), "two`n")   # modify
            [System.IO.File]::WriteAllText((Join-Path $repo 'new.txt'), "fresh`n")     # add
            Add-GenAIGitFile -RepoPath $repo -Path @('tracked.txt', 'new.txt')
            $diff = Get-GenAIGitStagedDiff -RepoPath $repo
            $diff | Should -Match 'tracked\.txt'
            $diff | Should -Match '\+two'
            $diff | Should -Match 'new\.txt'
            $diff | Should -Match '\+fresh'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitStagedDiff.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/Get-GenAIGitStagedDiff.ps1`:

```powershell
function Get-GenAIGitStagedDiff {
    <# .SYNOPSIS Build the staged (index-vs-HEAD) diff as text for the AI commit-message draft. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath)
    $st = Get-GenAIGitStatus -RepoPath $RepoPath
    $staged = @($st.Staged)
    if ($staged.Count -eq 0) { return '' }

    $headMap = @{}
    $head = Get-GenAIGitHead -RepoPath $RepoPath
    if ($head.Id) {
        $tree = (ConvertFrom-GenAIGitCommit -Content (Get-GenAIGitObject -RepoPath $RepoPath -Id $head.Id).Content).Tree
        foreach ($e in (Expand-GenAIGitTree -RepoPath $RepoPath -TreeId $tree)) { $headMap[$e.Path] = $e.Id }
    }
    $idxMap = @{}
    foreach ($e in (Read-GenAIGitIndex -RepoPath $RepoPath)) { $idxMap[$e.Path] = $e.Id }

    $sb = [System.Text.StringBuilder]::new()
    foreach ($s in $staged) {
        $old = @()
        if ($headMap.ContainsKey($s.Path)) {
            $t = [System.Text.Encoding]::UTF8.GetString((Get-GenAIGitObject -RepoPath $RepoPath -Id $headMap[$s.Path]).Content)
            $old = if ($t -eq '') { @() } else { $t -split "`n" }
        }
        $new = @()
        if ($idxMap.ContainsKey($s.Path)) {
            $t = [System.Text.Encoding]::UTF8.GetString((Get-GenAIGitObject -RepoPath $RepoPath -Id $idxMap[$s.Path]).Content)
            $new = if ($t -eq '') { @() } else { $t -split "`n" }
        }
        [void]$sb.AppendLine("--- $($s.Path) ($($s.State))")
        $hunks = Get-GenAIGitDiffLine -OldLines $old -NewLines $new
        if ($hunks) { [void]$sb.AppendLine(($hunks -join "`n")) }
    }
    return $sb.ToString()
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitStagedDiff.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAIGitStagedDiff.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/Get-GenAIGitStagedDiff.ps1 tests/Private.GitStagedDiff.Tests.ps1
git commit -m "feat: staged-diff builder for AI commit messages" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: AI-drafted bare `/git commit`

**Files:**
- Modify: `Public/Invoke-GenAIGitCommand.ps1` (replace the no-`-m` branch of the `commit` case)
- Test: `tests/Public.GitCommand.Tests.ps1` (add a Describe)

**Interfaces:**
- Consumes: `Get-GenAIGitStagedDiff` (Task 1), `Protect-GenAISensitiveText`, `Invoke-GenAIBuildCall`, `Get-GenAIDefaultModel`, `Read-GenAIPrompt`, `New-GenAIGitCommit`.
- Produces: the `commit` case, when no `-m` is supplied, drafts a message from the staged diff and commits after confirmation. With staged changes absent → "nothing staged". On a gateway error → "couldn't draft; use -m". Confirmation: print the draft; `Read-GenAIPrompt` → `n`/`no` cancels; empty or `y`/`yes` accepts the draft; any other text is used as the message.

- [ ] **Step 1: Write the failing test**

Add to `tests/Public.GitCommand.Tests.ps1`:

```powershell
Describe 'Invoke-GenAIGitCommand — bare commit drafts a message' {
    BeforeEach {
        $script:Repo2c = $null
    }
    It 'drafts via the gateway and commits on accept' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            Mock Write-GenAIOutput { }
            Mock Invoke-GenAIBuildCall { 'feat: add a.txt' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIGitCommand -CommandInput 'commit'
            $log = @(Get-GenAIGitLog -RepoPath $repo)
            $log.Count | Should -Be 1
            $log[0].Message.Trim() | Should -Be 'feat: add a.txt'
            Should -Invoke Invoke-GenAIBuildCall -Times 1 -Exactly
        }
    }
    It 'uses a typed replacement message' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            Mock Write-GenAIOutput { }
            Mock Invoke-GenAIBuildCall { 'draft message' }
            Mock Read-GenAIPrompt { 'my own message' }
            Invoke-GenAIGitCommand -CommandInput 'commit'
            (@(Get-GenAIGitLog -RepoPath $repo)[0].Message.Trim()) | Should -Be 'my own message'
        }
    }
    It 'cancels without committing on n' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            Mock Write-GenAIOutput { }
            Mock Invoke-GenAIBuildCall { 'draft' }
            Mock Read-GenAIPrompt { 'n' }
            Invoke-GenAIGitCommand -CommandInput 'commit'
            (@(Get-GenAIGitLog -RepoPath $repo).Count) | Should -Be 0
        }
    }
    It 'redacts the diff before sending it to the gateway' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), 'A')
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            Mock Write-GenAIOutput { }
            Mock Protect-GenAISensitiveText { 'REDACTED' }
            Mock Invoke-GenAIBuildCall { 'msg' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIGitCommand -CommandInput 'commit'
            Should -Invoke Protect-GenAISensitiveText -Times 1 -Exactly
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.GitCommand.Tests.ps1 -Output Detailed"`
Expected: FAIL — bare commit currently prints "provide -m" and does not commit.

- [ ] **Step 3: Replace the no-`-m` branch in the `commit` case**

In `Public/Invoke-GenAIGitCommand.ps1`, find the `'commit'` case. Keep the `-m` path. Replace the existing `if (-not $msg) { … "provide -m" … break }` block with:

```powershell
            if (-not $msg) {
                $diff = Get-GenAIGitStagedDiff -RepoPath $repo
                if ([string]::IsNullOrWhiteSpace($diff)) {
                    Write-GenAIOutput -Text "`n* Nothing staged to commit (use /git add)`n" -Color 'Yellow'
                    break
                }
                $redacted = Protect-GenAISensitiveText -Text $diff
                $sys = 'Write a single concise git commit message (imperative mood, ~50-char subject; optional short body) for the staged diff. Output ONLY the message - no preamble, no code fences.'
                $draft = $null
                try {
                    $draft = (Invoke-GenAIBuildCall -Messages @(
                        @{ role = 'system'; content = $sys }
                        @{ role = 'user'; content = $redacted }
                    ) -Model (Get-GenAIDefaultModel) -Temperature 0.2 -MaxTokens 200)
                } catch {
                    Write-GenAIOutput -Text "`n* Could not draft a message ($($_.Exception.Message)). Use /git commit -m `"msg`"`n" -Color 'Red'
                    break
                }
                $draft = ([string]$draft).Trim()
                if (-not $draft) {
                    Write-GenAIOutput -Text "`n* The model returned no message. Use /git commit -m `"msg`"`n" -Color 'Yellow'
                    break
                }
                Write-GenAIOutput -Text "`nDraft message:" -Color 'Cyan'
                Write-GenAIOutput -Text $draft -Color 'Gray'
                $ans = Read-GenAIPrompt -Prompt 'Accept? (Enter/y = yes, n = cancel, or type a replacement)'
                if ($ans -match '^(n|no)$') { Write-GenAIOutput -Text "`n* Commit cancelled`n" -Color 'Yellow'; break }
                $msg = if ([string]::IsNullOrWhiteSpace($ans) -or $ans -match '^(y|yes)$') { $draft } else { $ans.Trim() }
            }
```

(The existing `-m` parsing above this block, the identity lines, and the `New-GenAIGitCommit` call after it stay unchanged — the resolved `$msg` flows into the same commit call.)

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.GitCommand.Tests.ps1 -Output Detailed"`
Expected: PASS (the Plan-1 commit tests still pass; the new bare-commit tests pass).

- [ ] **Step 5: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Public/Invoke-GenAIGitCommand.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Public/Invoke-GenAIGitCommand.ps1 tests/Public.GitCommand.Tests.ps1
git commit -m "feat: bare /git commit drafts a message via the gateway (human-confirmed)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: Repoint `Get-GenAISkillContext` git collectors to the engine

**Files:**
- Modify: `Private/Get-GenAISkillContext.ps1`
- Test: `tests/Private.SkillContextGit.Tests.ps1`

**Interfaces:**
- Consumes: `Test-GenAIGitRepo`, `Get-GenAIGitStatus`, `Format-GenAIGitStatusLine`, `Get-GenAIGitDiff`, `Get-GenAIGitStagedDiff` (Task 1).
- Produces (modified): the `git-status`, `git-diff`, and `git-diff-staged` cases call the engine against `$script:genAISessionWorkingDir` (fallback `(Get-Location).Path`); `repo-tree` enumerates from the session dir too. No `& git` shell-outs remain. Each returns `''` when the dir isn't a repo (git-* cases) and never throws.

- [ ] **Step 1: Write the failing test**

Create `tests/Private.SkillContextGit.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAISkillContext git collectors (engine-backed, session-scoped)' {
    It 'git-status reports the session repo via the engine (no git.exe)' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'fresh.txt'), 'x')
            $out = Get-GenAISkillContext -Name 'git-status'
            $out | Should -Match 'fresh\.txt'
        }
    }
    It 'git-diff-staged shows staged changes from the session repo' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            Initialize-GenAIGitRepo -RepoPath $repo
            [System.IO.File]::WriteAllText((Join-Path $repo 'a.txt'), "hi`n")
            Add-GenAIGitFile -RepoPath $repo -Path 'a.txt'
            (Get-GenAISkillContext -Name 'git-diff-staged') | Should -Match '\+hi'
        }
    }
    It 'returns empty for a non-repo session dir' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $repo = Join-Path $TD ([System.Guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $repo -Force | Out-Null
            $script:genAISessionWorkingDir = $repo
            (Get-GenAISkillContext -Name 'git-status') | Should -BeNullOrEmpty
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.SkillContextGit.Tests.ps1 -Output Detailed"`
Expected: FAIL — current collectors shell out to git in the host cwd and won't see the TestDrive session repo.

- [ ] **Step 3: Rewrite the git collectors**

In `Private/Get-GenAISkillContext.ps1`, replace the `git-diff-staged`, `git-diff`, and `git-status` switch arms, and make `repo-tree` use the session dir. Use this body for the four cases (keep the function's param/comment header; only the switch arms change):

```powershell
    $repo = [string]$script:genAISessionWorkingDir
    if ([string]::IsNullOrWhiteSpace($repo)) { $repo = (Get-Location).Path }

    switch (([string]$Name).Trim().ToLower()) {
        'git-status' {
            try {
                if (-not (Test-GenAIGitRepo -RepoPath $repo).IsRepo) { return '' }
                $st = Get-GenAIGitStatus -RepoPath $repo
                return (((Format-GenAIGitStatusLine -Status $st) | ForEach-Object { $_.Text }) -join "`n")
            } catch { return '' }
        }
        'git-diff' {
            try {
                if (-not (Test-GenAIGitRepo -RepoPath $repo).IsRepo) { return '' }
                $st = Get-GenAIGitStatus -RepoPath $repo
                $sb = [System.Text.StringBuilder]::new()
                foreach ($p in (@($st.Unstaged) | ForEach-Object Path)) {
                    $d = Get-GenAIGitDiff -RepoPath $repo -Path $p
                    if (-not [string]::IsNullOrEmpty($d)) { [void]$sb.AppendLine("--- $p"); [void]$sb.AppendLine($d) }
                }
                return $sb.ToString()
            } catch { return '' }
        }
        'git-diff-staged' {
            try {
                if (-not (Test-GenAIGitRepo -RepoPath $repo).IsRepo) { return '' }
                return (Get-GenAIGitStagedDiff -RepoPath $repo)
            } catch { return '' }
        }
        'repo-tree' {
            try {
                $files = Get-ChildItem -Path $repo -Recurse -File -ErrorAction SilentlyContinue |
                    Where-Object { $_.FullName -notmatch '\\(\.git|node_modules|bin|obj|\.vs|\.worktrees)\\' } |
                    Select-Object -First 300
                $rel = $files | ForEach-Object { $_.FullName.Substring($repo.Length).TrimStart('\') }
                return ($rel -join "`n")
            } catch { return '' }
        }
        default { return '' }
    }
```

> This removes all `& git` calls — the collectors are now pure-engine and session-scoped (fixing the host-cwd bug). Keep the function's existing `.SYNOPSIS`/`.DESCRIPTION` but update any wording that says it shells out to git.

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.SkillContextGit.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Verify module load + full suite**

Run: `pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; `$r = Invoke-Pester -Path ./tests -Output None -PassThru; 'PASSED=' + `$r.PassedCount + ' FAILED=' + `$r.FailedCount"` → `FAILED=0`. (If a pre-existing skill-context test asserted the old `& git` behavior, update it to the engine-backed, session-scoped behavior — do not weaken coverage.)

- [ ] **Step 6: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAISkillContext.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/Get-GenAISkillContext.ps1 tests/Private.SkillContextGit.Tests.ps1
git commit -m "feat: skill git-context uses the engine, scoped to the session dir" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Notes for the implementer

- No `git.exe` anywhere — all collectors and the commit path use the engine. Tests need no git at all.
- The AI path generates only a *message*; it must redact the diff (`Protect-GenAISensitiveText`) before the gateway call and must not commit unless the user accepts via `Read-GenAIPrompt`. Mock all three in tests.
- Keep the `commit -m` path and identity/`New-GenAIGitCommit` call from Plan 1 unchanged — only the no-`-m` branch changes.
- In Task 3, check for any existing skill-context test that asserted the old shell-out behavior and update it to the new engine-backed, session-scoped behavior (Step 5).
- Do not touch files other than those named per task.
