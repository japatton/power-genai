# Session Git Cockpit — Plan 3: Header Git Span + Sidebar Dirty Dot

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Surface git state in the TUI — a branch+dirty span in the header for the active session (30s-throttled like the battery) and a per-session dirty dot in the sidebar.

**Architecture:** A pure formatter turns branch+dirty-count into a header span (text + theme role). `Update-GenAITuiHeader` probes the active session repo on a 30s throttle and sets `State.Header.GitText/GitRole`; `Format-GenAITuiHeaderPanel` renders it on the previously-blank info row (row 3). A throttled per-repo dirty cache feeds a `Dirty` flag onto sidebar items, which `Format-GenAISessionSidebar` renders as a `●`.

**Tech Stack:** PowerShell 7.6+ (.NET 9), the existing engine + TUI state machine, Pester 5.

## Global Constraints

- PowerShell 7.6+ (pwsh) only; modern syntax welcome.
- **No `git.exe`** — git state comes from the engine (`Get-GenAIGitStatus`/`Test-GenAIGitRepo`) against `$script:genAISessionWorkingDir` (header) and each session's `WorkingDir` (sidebar).
- Glyphs are built via `[char]0x…` (no literal non-ASCII in source — avoids the BOM lint warning). Theme **roles** only (no raw ConsoleColor): clean → `glyph-ok`, dirty → `notice-warn`, neutral → `header-meta`.
- **Throttle:** re-probe at most every 30s, mirroring the battery cache pattern (`$script:genAIBatteryProbe`). Header keys on the active repo path; sidebar keys per repo path. Degrade to empty/clean on any error (never throw into a render).
- Pure render functions stay pure (`Format-GenAIGitHeaderSpan`, `Format-GenAITuiHeaderPanel`, `Format-GenAISessionSidebar`); probing lives in `Update-GenAITuiHeader` / `Get-GenAIGitDirtyState`.
- Lint each modified impl `.ps1` → 0 Errors (Warnings OK). UTF-8 (BOM-less).
- Tests: Pester 5, `InModuleScope PowerGenAI`. Pure formatters tested directly; probes mock `Get-GenAIGitStatus`/`Test-GenAIGitRepo` (no engine repo needed). Existing header/sidebar tests must stay green (update them only where this plan changes a row's content). No network/host/`git.exe`.
- One commit per task, trailer ending EXACTLY:
  `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`

## Building on (already merged)

- `Get-GenAIGitStatus -RepoPath` → `@{ Branch; Staged; Unstaged; Untracked }`; `Test-GenAIGitRepo -RepoPath` → `@{ IsRepo; ... }`.
- `Update-GenAITuiHeader -State` (sets `State.Header.*`; has the 30s battery-probe pattern via `$script:genAIBatteryProbe`).
- `Format-GenAITuiHeaderPanel -Header -Width -ColorMap -LogoCols [-GradientFrom -GradientTo]` (row 3 currently a blank info line: `@{ R='header-meta'; T=(& $fit '') }`).
- `Get-GenAITuiSessionItems` → `@{ Name; WorkingDir; Pinned; Active }[]`; `Format-GenAISessionSidebar -Items -Selected -Focused -Width -Height` (items use a 2-char `mark`, names fit to `W-2`).

## File structure

- `Private/Format-GenAIGitHeaderSpan.ps1` — Task 1: pure span formatter.
- `Private/Update-GenAITuiHeader.ps1` + `Private/Format-GenAITuiHeaderPanel.ps1` — Task 2: probe + render.
- `Private/Get-GenAIGitDirtyState.ps1` + `Private/Get-GenAITuiSessionItems.ps1` + `Private/Format-GenAISessionSidebar.ps1` — Task 3: dirty flag + dot.

Tests: `tests/Private.GitHeaderSpan.Tests.ps1`; extend `tests/Private.TuiHeader*.Tests.ps1`/`Private.HeaderPanel.Tests.ps1`; `tests/Private.GitDirtyState.Tests.ps1` + extend the sidebar/session-items tests.

---

### Task 1: Pure header-span formatter (`Format-GenAIGitHeaderSpan`)

**Files:**
- Create: `Private/Format-GenAIGitHeaderSpan.ps1`
- Test: `tests/Private.GitHeaderSpan.Tests.ps1`

**Interfaces:**
- Consumes: nothing.
- Produces: `Format-GenAIGitHeaderSpan -Branch <string> -DirtyCount <int> -IsRepo <bool>` → `@{ Text<string>; Role<string> }`. Not-a-repo or empty branch → `@{ Text=''; Role='header-meta' }`. Dirty (DirtyCount>0) → `@{ Text="git <branch> ●<N>"; Role='notice-warn' }`. Clean → `@{ Text="git <branch> ✓"; Role='glyph-ok' }` (glyphs via `[char]0x25CF` / `[char]0x2713`).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitHeaderSpan.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Format-GenAIGitHeaderSpan' {
    It 'empty span when not a repo' {
        InModuleScope PowerGenAI {
            $s = Format-GenAIGitHeaderSpan -Branch '' -DirtyCount 0 -IsRepo $false
            $s.Text | Should -Be ''
            $s.Role | Should -Be 'header-meta'
        }
    }
    It 'clean span uses the check glyph and glyph-ok role' {
        InModuleScope PowerGenAI {
            $s = Format-GenAIGitHeaderSpan -Branch 'main' -DirtyCount 0 -IsRepo $true
            $s.Text | Should -Be ('git main ' + [char]0x2713)
            $s.Role | Should -Be 'glyph-ok'
        }
    }
    It 'dirty span shows the count and notice-warn role' {
        InModuleScope PowerGenAI {
            $s = Format-GenAIGitHeaderSpan -Branch 'dev' -DirtyCount 3 -IsRepo $true
            $s.Text | Should -Be ('git dev ' + [char]0x25CF + '3')
            $s.Role | Should -Be 'notice-warn'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitHeaderSpan.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized.

- [ ] **Step 3: Write the implementation**

Create `Private/Format-GenAIGitHeaderSpan.ps1`:

```powershell
function Format-GenAIGitHeaderSpan {
    <# .SYNOPSIS Format a header git span (branch + dirty count) into @{ Text; Role }. Pure. #>
    [CmdletBinding()]
    param([string]$Branch = '', [int]$DirtyCount = 0, [bool]$IsRepo = $true)
    if (-not $IsRepo -or [string]::IsNullOrWhiteSpace($Branch)) {
        return @{ Text = ''; Role = 'header-meta' }
    }
    if ($DirtyCount -gt 0) {
        return @{ Text = ('git ' + $Branch + ' ' + [char]0x25CF + $DirtyCount); Role = 'notice-warn' }
    }
    return @{ Text = ('git ' + $Branch + ' ' + [char]0x2713); Role = 'glyph-ok' }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitHeaderSpan.Tests.ps1 -Output Detailed"`
Expected: PASS.

- [ ] **Step 5: Lint + commit**

Run: `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Format-GenAIGitHeaderSpan.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"` → 0 Errors.

```
git add Private/Format-GenAIGitHeaderSpan.ps1 tests/Private.GitHeaderSpan.Tests.ps1
git commit -m "feat: pure header git-span formatter" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 2: Header probe + render

**Files:**
- Modify: `Private/Update-GenAITuiHeader.ps1` (add the throttled git probe)
- Modify: `Private/Format-GenAITuiHeaderPanel.ps1` (render `GitText` on row 3)
- Test: extend the existing header tests (`tests/Private.TuiHeader.Tests.ps1` if present, else add `tests/Private.TuiHeaderGit.Tests.ps1`) + `tests/Private.HeaderPanel.Tests.ps1`

**Interfaces:**
- Consumes: `Format-GenAIGitHeaderSpan` (Task 1), `Get-GenAIGitStatus`, `Test-GenAIGitRepo`.
- Produces: `Update-GenAITuiHeader` sets `State.Header.GitText` (string) and `State.Header.GitRole` (string) from a 30s-throttled probe of `$script:genAISessionWorkingDir` (cache `$script:genAIGitProbe = @{ At; RepoPath; Span }`); empty span when no/unsupported repo. `Format-GenAITuiHeaderPanel` renders `Header.GitText` (role `Header.GitRole`, fallback `header-meta`) on row 3 in place of the blank info line; when `GitText` is empty the row stays blank (back-compatible).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.TuiHeaderGit.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Update-GenAITuiHeader git span' {
    It 'sets GitText/GitRole from a probe of the active session repo' {
        InModuleScope PowerGenAI {
            $script:genAISessionWorkingDir = 'C:\repo'
            $script:genAIGitProbe = $null
            Mock Test-GenAIGitRepo { @{ IsRepo = $true } }
            Mock Get-GenAIGitStatus { @{ Branch = 'main'; Staged = @(); Unstaged = @(@{Path='a';State='modified'}); Untracked = @() } }
            $state = @{ Header = @{} }
            Update-GenAITuiHeader -State $state
            $state.Header.GitText | Should -Be ('git main ' + [char]0x25CF + '1')
            $state.Header.GitRole | Should -Be 'notice-warn'
        }
    }
    It 'reuses the cache within 30s (no second probe)' {
        InModuleScope PowerGenAI {
            $script:genAISessionWorkingDir = 'C:\repo'
            $script:genAIGitProbe = $null
            Mock Test-GenAIGitRepo { @{ IsRepo = $true } }
            Mock Get-GenAIGitStatus { @{ Branch = 'main'; Staged = @(); Unstaged = @(); Untracked = @() } }
            $state = @{ Header = @{} }
            Update-GenAITuiHeader -State $state
            Update-GenAITuiHeader -State $state
            Should -Invoke Get-GenAIGitStatus -Times 1 -Exactly
        }
    }
    It 'empty span when the session dir is not a repo' {
        InModuleScope PowerGenAI {
            $script:genAISessionWorkingDir = 'C:\notrepo'
            $script:genAIGitProbe = $null
            Mock Test-GenAIGitRepo { @{ IsRepo = $false } }
            $state = @{ Header = @{} }
            Update-GenAITuiHeader -State $state
            $state.Header.GitText | Should -Be ''
        }
    }
}

Describe 'Format-GenAITuiHeaderPanel renders the git span' {
    It 'shows GitText on a content row' {
        InModuleScope PowerGenAI {
            $h = @{ Version = '2.0.0'; Model = 'm'; StreamOn = $true; JsonMode = 'on'; Turns = 0; Clock = '10:00'; GitText = ('git main ' + [char]0x2713); GitRole = 'glyph-ok' }
            $rows = Format-GenAITuiHeaderPanel -Header $h -Width 80 -ColorMap @{} -LogoCols 13
            ($rows -join "`n") | Should -Match 'git main'
        }
    }
}
```

> NOTE: If a `tests/Private.TuiHeader.Tests.ps1` already exists and mocks the battery probe, mirror its mock setup. Add `Mock Get-GenAIBatteryStatus { @{ Percent=50; Charging=$false; Present=$true } }` to the Describes above if `Update-GenAITuiHeader` invokes the battery probe in your environment (it does — keep the suite green).

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiHeaderGit.Tests.ps1 -Output Detailed"`
Expected: FAIL — GitText not set / not rendered.

- [ ] **Step 3: Add the throttled probe to `Update-GenAITuiHeader`**

In `Private/Update-GenAITuiHeader.ps1`, before the final `$State.Header.Clock = ...` line, add:

```powershell
    # Git span: re-probe the active session repo at most every 30s (status hashing is comparatively slow).
    $repo = [string]$script:genAISessionWorkingDir
    if (-not $script:genAIGitProbe -or $script:genAIGitProbe.RepoPath -ne $repo -or -not $script:genAIGitProbe.At -or (($now - $script:genAIGitProbe.At).TotalSeconds -ge 30)) {
        $span = @{ Text = ''; Role = 'header-meta' }
        try {
            if ($repo -and (Test-GenAIGitRepo -RepoPath $repo).IsRepo) {
                $gst = Get-GenAIGitStatus -RepoPath $repo
                $dirty = @($gst.Staged).Count + @($gst.Unstaged).Count + @($gst.Untracked).Count
                $span = Format-GenAIGitHeaderSpan -Branch ([string]$gst.Branch) -DirtyCount $dirty -IsRepo $true
            }
        } catch { $span = @{ Text = ''; Role = 'header-meta' } }
        $script:genAIGitProbe = @{ At = $now; RepoPath = $repo; Span = $span }
    }
    $State.Header.GitText = [string]$script:genAIGitProbe.Span.Text
    $State.Header.GitRole = [string]$script:genAIGitProbe.Span.Role
```

(`$now` is already defined earlier in the function for the battery throttle — reuse it.)

- [ ] **Step 4: Render the span on row 3 of `Format-GenAITuiHeaderPanel`**

In `Private/Format-GenAITuiHeaderPanel.ps1`, replace the Row 3 block:

```powershell
    # Row 3: logo line 3 (blank) + blank info
    $rows.Add((& $render @(
        @{ R = 'separator'; T = '│ ' }, @{ R = 'separator'; T = $logoBlank }, @{ R = 'separator'; T = ' ' },
        @{ R = 'header-meta'; T = (& $fit '') }, @{ R = 'separator'; T = '│' }
    )))
```

with:

```powershell
    # Row 3: logo line 3 (blank) + git span (or blank info)
    $gitText = [string]$Header.GitText
    $gitRole = [string]$Header.GitRole; if (-not $gitRole) { $gitRole = 'header-meta' }
    $rows.Add((& $render @(
        @{ R = 'separator'; T = '│ ' }, @{ R = 'separator'; T = $logoBlank }, @{ R = 'separator'; T = ' ' },
        @{ R = $gitRole; T = (& $fit $gitText) }, @{ R = 'separator'; T = '│' }
    )))
```

- [ ] **Step 5: Run the new tests + the existing header/panel suites**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.TuiHeaderGit.Tests.ps1,./tests/Private.HeaderPanel.Tests.ps1 -Output Detailed"`
Expected: PASS. (Existing HeaderPanel tests assert row 3 is blank when `GitText` is unset — still true, since a Header without `GitText` yields `''`. If any existing header test now needs a `GitText` key, add it without weakening the assertion.)

- [ ] **Step 6: Lint + commit**

Lint both modified files → 0 Errors.

```
git add Private/Update-GenAITuiHeader.ps1 Private/Format-GenAITuiHeaderPanel.ps1 tests/Private.TuiHeaderGit.Tests.ps1
git commit -m "feat: live git branch+dirty span in the TUI header (30s throttle)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

### Task 3: Sidebar dirty dot

**Files:**
- Create: `Private/Get-GenAIGitDirtyState.ps1`
- Modify: `Private/Get-GenAITuiSessionItems.ps1` (add `Dirty`)
- Modify: `Private/Format-GenAISessionSidebar.ps1` (render the dot)
- Test: `tests/Private.GitDirtyState.Tests.ps1` + extend `tests/Private.SessionSidebar.Tests.ps1` (or the file holding the sidebar tests)

**Interfaces:**
- Consumes: `Test-GenAIGitRepo`, `Get-GenAIGitStatus`.
- Produces:
  - `Get-GenAIGitDirtyState -RepoPath <dir>` → `[bool]` — true when the repo has any staged/unstaged/untracked change; cached per path with a 30s TTL (`$script:genAIGitDirtyCache`); `$false` for a non-repo or on error.
  - `Get-GenAITuiSessionItems` items gain `Dirty = (Get-GenAIGitDirtyState -RepoPath $s.WorkingDir)`.
  - `Format-GenAISessionSidebar` renders a 2-char mark: position 0 `*` when Active else ` `; position 1 `●` (`[char]0x25CF`) when Dirty else ` `; names fit to `W-2` (unchanged width math).

- [ ] **Step 1: Write the failing test**

Create `tests/Private.GitDirtyState.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIGitDirtyState' {
    It 'true when the repo has changes, cached within 30s' {
        InModuleScope PowerGenAI {
            $script:genAIGitDirtyCache = @{}
            Mock Test-GenAIGitRepo { @{ IsRepo = $true } }
            Mock Get-GenAIGitStatus { @{ Staged = @(); Unstaged = @(@{Path='a'}); Untracked = @() } }
            (Get-GenAIGitDirtyState -RepoPath 'C:\r') | Should -BeTrue
            (Get-GenAIGitDirtyState -RepoPath 'C:\r') | Should -BeTrue
            Should -Invoke Get-GenAIGitStatus -Times 1 -Exactly
        }
    }
    It 'false for a non-repo' {
        InModuleScope PowerGenAI {
            $script:genAIGitDirtyCache = @{}
            Mock Test-GenAIGitRepo { @{ IsRepo = $false } }
            (Get-GenAIGitDirtyState -RepoPath 'C:\x') | Should -BeFalse
        }
    }
}

Describe 'Format-GenAISessionSidebar dirty dot' {
    It 'renders a dot for a dirty session' {
        InModuleScope PowerGenAI {
            $items = @(@{ Name = 'proj'; Pinned = $false; Active = $true; Dirty = $true })
            $rows = Format-GenAISessionSidebar -Items $items -Selected 0 -Focused $false -Width 28 -Height 6
            ($rows | ForEach-Object Text) -join "`n" | Should -Match ([char]0x25CF)
        }
    }
    It 'no dot for a clean session' {
        InModuleScope PowerGenAI {
            $items = @(@{ Name = 'proj'; Pinned = $false; Active = $true; Dirty = $false })
            $rows = Format-GenAISessionSidebar -Items $items -Selected 0 -Focused $false -Width 28 -Height 6
            ($rows | ForEach-Object Text) -join "`n" | Should -Not -Match ([char]0x25CF)
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitDirtyState.Tests.ps1 -Output Detailed"`
Expected: FAIL — function not recognized / no dot rendered.

- [ ] **Step 3: Write `Get-GenAIGitDirtyState`**

Create `Private/Get-GenAIGitDirtyState.ps1`:

```powershell
function Get-GenAIGitDirtyState {
    <# .SYNOPSIS Whether a repo has uncommitted changes; cached per path with a 30s TTL. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath)
    if ([string]::IsNullOrWhiteSpace($RepoPath)) { return $false }
    if (-not $script:genAIGitDirtyCache) { $script:genAIGitDirtyCache = @{} }
    $now = Get-Date
    $hit = $script:genAIGitDirtyCache[$RepoPath]
    if ($hit -and $hit.At -and (($now - $hit.At).TotalSeconds -lt 30)) { return [bool]$hit.Dirty }
    $dirty = $false
    try {
        if ((Test-GenAIGitRepo -RepoPath $RepoPath).IsRepo) {
            $st = Get-GenAIGitStatus -RepoPath $RepoPath
            $dirty = (@($st.Staged).Count + @($st.Unstaged).Count + @($st.Untracked).Count) -gt 0
        }
    } catch { $dirty = $false }
    $script:genAIGitDirtyCache[$RepoPath] = @{ At = $now; Dirty = $dirty }
    return $dirty
}
```

- [ ] **Step 4: Add `Dirty` to `Get-GenAITuiSessionItems`**

In `Private/Get-GenAITuiSessionItems.ps1`, change the projected hashtable to include `Dirty`:

```powershell
        $out.Add(@{
            Name       = [string]$s.Name
            WorkingDir = [string]$s.WorkingDir
            Pinned     = [bool]$s.Pinned
            Active     = ([string]$s.Name -eq $activeName)
            Dirty      = (Get-GenAIGitDirtyState -RepoPath ([string]$s.WorkingDir))
        })
```

- [ ] **Step 5: Render the dot in `Format-GenAISessionSidebar`**

In `Private/Format-GenAISessionSidebar.ps1`, replace the item mark/name lines:

```powershell
        $it = $entry.Item
        $mark = if ([bool]$it.Active) { '* ' } else { '  ' }
        $name = & $fit ([string]$it.Name) ($W - 2)
```

with:

```powershell
        $it = $entry.Item
        $a = if ([bool]$it.Active) { '*' } else { ' ' }
        $d = if ([bool]$it.Dirty) { [char]0x25CF } else { ' ' }
        $mark = [string]$a + [string]$d
        $name = & $fit ([string]$it.Name) ($W - 2)
```

(Width math is unchanged: `mark` is still 2 chars and `name` still fits `W-2`. Update the `.PARAMETER Items` doc to mention `Dirty`.)

- [ ] **Step 6: Run the new tests + existing sidebar/session-items suites**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.GitDirtyState.Tests.ps1 -Output Detailed"`
Expected: PASS.

Then run the whole suite to catch any existing sidebar/session-items test that needs a `Dirty` key (add `Dirty=$false` to their fixtures without weakening assertions):
`pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'ok'"` → `ok`.
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; `$r = Invoke-Pester -Path ./tests -Output None -PassThru; 'PASSED=' + `$r.PassedCount + ' FAILED=' + `$r.FailedCount"` → `FAILED=0`.

- [ ] **Step 7: Lint + commit**

Lint the three modified/created files → 0 Errors.

```
git add Private/Get-GenAIGitDirtyState.ps1 Private/Get-GenAITuiSessionItems.ps1 Private/Format-GenAISessionSidebar.ps1 tests/Private.GitDirtyState.Tests.ps1
git commit -m "feat: per-session dirty dot in the TUI sidebar (30s throttled)" -m "Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>"
```

---

## Notes for the implementer

- No `git.exe`; git state comes from the engine. Probes are mocked in tests — no engine repo needed for Plan 3.
- Glyphs via `[char]0x25CF` (●) and `[char]0x2713` (✓) — never literal non-ASCII in source (keeps files BOM-less and lint-clean).
- The header span goes on **row 3** (the previously-blank info row); an empty `GitText` keeps it blank, so existing HeaderPanel tests stay green. If any existing header/sidebar/session-items test breaks because it now needs a `GitText`/`Dirty` key, add the key to its fixture — do NOT weaken the assertion.
- Reuse `$now` already defined in `Update-GenAITuiHeader` for the battery throttle.
- Roles only (`glyph-ok`, `notice-warn`, `header-meta`) — the frame/theme maps them to colors. Do not hardcode ConsoleColors in these render paths.
- Do not touch files other than those named per task.
