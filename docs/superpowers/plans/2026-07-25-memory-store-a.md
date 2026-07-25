# Memory Store & Surface (Sub-project A) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A durable, human-readable markdown memory store — one fact per file, two scopes (global / per-workspace) — that is created and curated with `/remember` and `/memory`, cached in memory, and whose generated index rides into the standing system prompt on every turn.

**Architecture:** Pure units (path/scope resolution, frontmatter parser, file renderer, index formatter) under a thin IO layer (save/import/list/remove over the app-data Memory dir), loaded once into `$script:GenAIMemory` at module load, surfaced by two Public commands (`/remember`, `/memory`) and injected as a third part of `Get-GenAISystemPrompt`. No AI calls and no recall scoring in this sub-project — that is Sub-project B.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer. Spec: `docs/superpowers/specs/2026-07-25-memory-store-design.md`.

## Global Constraints

- **PowerShell 7.6+ only** (`pwsh`). Modern syntax (`??`, `?.`, ternary) is fine.
- **No AI calls anywhere in this sub-project.** No `Invoke-GenAIRestCall`, no `Invoke-GenAIBuildCall`. Distillation is Sub-project C.
- **No new dependencies.** No embeddings, no vector store, no SQLite, no YAML module — the frontmatter parser is a line parser, mirroring `ConvertFrom-GenAISkillFile`.
- **Memory record shape (exact):** `@{ Name; Description; Type; Triggers=@(); Source; Created; Updated; Body }`. `Type` ∈ `user|project|feedback|reference`. `Source` ∈ `human|distilled`. `Triggers` is a string array.
- **Store layout (exact):** `<AppDataRoot>\Memory\global\<safe-name>.md` and `<AppDataRoot>\Memory\workspaces\<workspace-safe-name>\<safe-name>.md`, where the base is `Join-Path (Get-GenAIAppDataRoot) 'Memory'`. The `workspaces\` interlevel is mandatory so a workspace can never collide with `global`.
- **Scope rule (exact):** `user`/`feedback` → `global`; everything else → `workspace`; an explicit `global`/`workspace` override always wins.
- **Collection-return convention (binding):** a function returning a collection uses a plain `return @(...)`, and **every call site wraps the call in `@()`**. Do NOT use the leading-comma idiom (`return , @(...)`) for these: it emits one wrapped object, so `@(Get-Thing).Count` is always 1 — a silently wrong answer. Verified empirically on this box. (`Get-GenAIGitIgnoreRule` elsewhere in the repo uses the comma idiom with unwrapped call sites; the memory store deliberately uses the wrap-at-call-site convention instead, because all of its consumers wrap and some pipe.)
- **Index cap:** 8000 chars, enforced inside `Format-GenAIMemoryIndex` (mirrors the 16000-char cap in `Import-GenAIProjectContext.ps1:40`).
- **Safe names:** always via `ConvertTo-GenAISessionSafeName` — never hand-roll path sanitizing.
- **App-data root:** always via `Get-GenAIAppDataRoot` — never read `$env:APPDATA` directly (cross-platform; see `Private/Get-GenAIAppDataRoot.ps1`).
- **Provenance:** every written memory sets `Source`. `/remember` always writes `human`. Never default a missing source to `distilled`.
- **Encoding:** UTF-8. Use `Set-Content -Encoding UTF8`.
- **State-changing private helpers** carry the repo's suppression attribute rather than `SupportsShouldProcess`, exactly as `Private/Save-GenAISession.ps1` does:
  `[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = '...')]`
- **Each `Public\*.ps1` self-registers** its slash command via `Register-GenAISlashCommand` at the bottom of the file. The file's base name IS the exported function name (`Export-ModuleMember -Function $public.BaseName`).
- **Never use a `'C:\...'` literal as a path a test will join onto** (a `-Root`, or the left side of `Join-Path`). PowerShell's `Join-Path` resolves the drive qualifier, so on macOS/Linux it throws `DriveNotFoundException` — the exact class of bug fixed repo-wide in commit `bfeae95`. Derive roots from `$TestDrive` and pass them into `InModuleScope` via `-Parameters @{ R = $TestDrive }`. A Windows-style *string* that is only munged (e.g. a `-WorkingDir` fed to `ConvertTo-GenAISessionSafeName`) is fine.
- **Put `BeforeEach`/`AfterEach` INSIDE a `Describe` block, never at file root.** Pester 5.7 rejects root-level test setup with "Each test setup is not supported in root" — and it fails at discovery, so it masks the real red-phase failure you are trying to observe. `BeforeAll` at root is fine.
- **Never put `<angle brackets>` in a Pester `It` name.** Pester 5.7 parses `<...>` as a data-driven template placeholder and throws a `ParseException` even without `-ForEach`. Describe the shape in words instead.
- **Tests:** Pester 5, `InModuleScope PowerGenAI`, no network and no real host. IO tests pass `-Root $TestDrive`. Single file: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed"`. Full suite: `pwsh -NoProfile -File ./build.ps1 -Task Test`.
- **Lint:** `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./<path> -Settings ./PSScriptAnalyzerSettings.psd1"` — must be 0 Errors.
- **Two CI drift guards will fail** until Task 12: `tests/Docs.ReadmeCoverage.Tests.ps1` (every registered command needs a README entry) and `tests/Docs.HelpCoverage.Tests.ps1` (every registered command needs a `Get-GenAIHelpCategories` category). Expect them red from Task 9 to Task 12; Task 12 closes both.
- **Commits:** one per task, `git add` BOTH implementation and test files (verify with `git show --stat HEAD`). End the message with the repo's co-author trailer naming the executing model, e.g. `Co-Authored-By: Claude Opus 5 <noreply@anthropic.com>`.

---

### Task 1: `Get-GenAIMemoryPath` + `Resolve-GenAIMemoryScope`

**Files:**
- Create: `Private/Get-GenAIMemoryPath.ps1`, `Private/Resolve-GenAIMemoryScope.ps1`
- Test: `tests/Private.MemoryPath.Tests.ps1`

**Interfaces (later tasks depend on these):**
- `Get-GenAIMemoryPath [-Scope root|global|workspace] [-WorkingDir <string>] [-Root <string>] -> <string>` — a directory path; creates nothing.
- `Resolve-GenAIMemoryScope [-Type <string>] [-Override <string>] -> <string>` — `'global'` or `'workspace'`.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryPath.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIMemoryPath' {
    It 'defaults to Memory under the app-data root' {
        InModuleScope PowerGenAI {
            Get-GenAIMemoryPath | Should -Be (Join-Path (Get-GenAIAppDataRoot) 'Memory')
        }
    }
    It 'returns the global scope dir' {
        # NOTE: never use a 'C:\...' literal as -Root. PowerShell's Join-Path resolves the drive
        # qualifier, so on macOS/Linux it throws DriveNotFoundException. Roots come from $TestDrive.
        InModuleScope PowerGenAI -Parameters @{ R = $TestDrive } {
            param($R)
            Get-GenAIMemoryPath -Scope global -Root $R | Should -Be (Join-Path $R 'global')
        }
    }
    It 'names the workspace dir from the working dir safe-name' {
        # A Windows-style WorkingDir is fine here: it is only string-munged by
        # ConvertTo-GenAISessionSafeName, never used as a path to join onto.
        InModuleScope PowerGenAI -Parameters @{ R = $TestDrive } {
            param($R)
            $p = Get-GenAIMemoryPath -Scope workspace -WorkingDir 'C:\dev\power-genai' -Root $R
            $expected = Join-Path (Join-Path $R 'workspaces') (ConvertTo-GenAISessionSafeName -Name 'C:\dev\power-genai')
            $p | Should -Be $expected
        }
    }
    It 'never collides a workspace with the global dir' {
        InModuleScope PowerGenAI -Parameters @{ R = $TestDrive } {
            param($R)
            $g = Get-GenAIMemoryPath -Scope global -Root $R
            $w = Get-GenAIMemoryPath -Scope workspace -WorkingDir 'global' -Root $R
            $w | Should -Not -Be $g
        }
    }
    It 'creates nothing on disk' {
        InModuleScope PowerGenAI -Parameters @{ R = $TestDrive } {
            param($R)
            $p = Get-GenAIMemoryPath -Scope global -Root (Join-Path $R 'mem')
            Test-Path -LiteralPath $p | Should -BeFalse
        }
    }
}

Describe 'Resolve-GenAIMemoryScope' {
    It 'sends user and feedback facts to global' {
        InModuleScope PowerGenAI {
            Resolve-GenAIMemoryScope -Type 'user'     | Should -Be 'global'
            Resolve-GenAIMemoryScope -Type 'feedback' | Should -Be 'global'
        }
    }
    It 'sends project and reference facts to the workspace' {
        InModuleScope PowerGenAI {
            Resolve-GenAIMemoryScope -Type 'project'   | Should -Be 'workspace'
            Resolve-GenAIMemoryScope -Type 'reference' | Should -Be 'workspace'
        }
    }
    It 'lets an explicit override win over the type rule' {
        InModuleScope PowerGenAI {
            Resolve-GenAIMemoryScope -Type 'user'    -Override 'workspace' | Should -Be 'workspace'
            Resolve-GenAIMemoryScope -Type 'project' -Override 'global'    | Should -Be 'global'
        }
    }
    It 'ignores a meaningless override and is case-insensitive on type' {
        InModuleScope PowerGenAI {
            Resolve-GenAIMemoryScope -Type 'user' -Override 'nonsense' | Should -Be 'global'
            Resolve-GenAIMemoryScope -Type 'USER' | Should -Be 'global'
        }
    }
    It 'defaults an unknown type to the workspace' {
        InModuleScope PowerGenAI { Resolve-GenAIMemoryScope -Type 'wat' | Should -Be 'workspace' }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryPath.Tests.ps1 -Output Detailed"`
Expected: FAIL — `The term 'Get-GenAIMemoryPath' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Get-GenAIMemoryPath.ps1
function Get-GenAIMemoryPath {
    <#
    .SYNOPSIS
        Resolves a memory store directory (root, global scope, or a workspace scope).
    .DESCRIPTION
        Returns <AppDataRoot>\Memory for -Scope root (the default), <...>\Memory\global for
        -Scope global, and <...>\Memory\workspaces\<safe-name> for -Scope workspace (the safe name
        derives from -WorkingDir via ConvertTo-GenAISessionSafeName). The 'workspaces' interlevel
        keeps a workspace from ever colliding with the global dir. Creates nothing on disk.
    .PARAMETER Scope
        'root' (default), 'global', or 'workspace'.
    .PARAMETER WorkingDir
        The workspace's working directory; defaults to the current location. Workspace scope only.
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .EXAMPLE
        Get-GenAIMemoryPath -Scope workspace -WorkingDir 'C:\dev\power-genai'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure resolution: no I/O.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [ValidateSet('root', 'global', 'workspace')][string]$Scope = 'root',
        [string]$WorkingDir,
        [string]$Root
    )

    $base = if (-not [string]::IsNullOrWhiteSpace($Root)) { $Root }
            else { Join-Path (Get-GenAIAppDataRoot) 'Memory' }

    switch ($Scope) {
        'global' { return (Join-Path $base 'global') }
        'workspace' {
            $wd = if (-not [string]::IsNullOrWhiteSpace($WorkingDir)) { $WorkingDir } else { (Get-Location).Path }
            $safe = ConvertTo-GenAISessionSafeName -Name $wd
            return (Join-Path (Join-Path $base 'workspaces') $safe)
        }
        default { return $base }
    }
}
```

```powershell
# Private/Resolve-GenAIMemoryScope.ps1
function Resolve-GenAIMemoryScope {
    <#
    .SYNOPSIS
        Decides whether a memory belongs in the global or the workspace scope.
    .DESCRIPTION
        Type-driven default (the maintainer's decision, 2026-07-25): facts about the human follow
        them between projects, facts about a repo do not leak out of it. So 'user' and 'feedback'
        resolve to 'global'; 'project', 'reference', and anything unrecognized resolve to
        'workspace'. An explicit -Override of 'global' or 'workspace' always wins; any other
        override value is ignored.
    .PARAMETER Type
        The memory's type: user | project | feedback | reference.
    .PARAMETER Override
        An explicit scope from the user (e.g. --global), or empty.
    .EXAMPLE
        Resolve-GenAIMemoryScope -Type 'feedback'      # -> global
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [string]$Type = 'project',
        [string]$Override
    )

    $ov = ([string]$Override).Trim().ToLower()
    if ($ov -eq 'global' -or $ov -eq 'workspace') { return $ov }

    switch (([string]$Type).Trim().ToLower()) {
        'user'     { return 'global' }
        'feedback' { return 'global' }
        default    { return 'workspace' }
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryPath.Tests.ps1 -Output Detailed"`
Expected: PASS, 10 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAIMemoryPath.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Resolve-GenAIMemoryScope.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Get-GenAIMemoryPath.ps1 Private/Resolve-GenAIMemoryScope.ps1 tests/Private.MemoryPath.Tests.ps1
git commit -m "feat(memory): memory store path + type-driven scope resolution"
```

---

### Task 2: `ConvertFrom-GenAIMemoryFile` (frontmatter parser)

**Files:**
- Create: `Private/ConvertFrom-GenAIMemoryFile.ps1`
- Test: `tests/Private.MemoryFile.Tests.ps1`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces: `ConvertFrom-GenAIMemoryFile -Content <string> -> @{ Name; Description; Type; Triggers=@(); Source; Created; Updated; Body; IsValid; Error }`. On failure `IsValid=$false` and `Error` is non-empty — it never throws.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryFile.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:good = @'
---
name: pester-5-pinned
description: The suite needs Pester 5, not 6
type: project
triggers: pester, Test, bootstrap
source: human
created: 2026-07-25T10:30:00
updated: 2026-07-25T11:00:00
---

Bootstrap installs Pester 6; the suite is Pester 5.

See also [[winci-runner]].
'@
}

Describe 'ConvertFrom-GenAIMemoryFile' {
    It 'parses every frontmatter field and the body' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:good } {
            param($C)
            $m = ConvertFrom-GenAIMemoryFile -Content $C
            $m.IsValid     | Should -BeTrue
            $m.Name        | Should -Be 'pester-5-pinned'
            $m.Description | Should -Be 'The suite needs Pester 5, not 6'
            $m.Type        | Should -Be 'project'
            $m.Source      | Should -Be 'human'
            $m.Created     | Should -Be '2026-07-25T10:30:00'
            $m.Updated     | Should -Be '2026-07-25T11:00:00'
            $m.Body        | Should -Match 'Bootstrap installs Pester 6'
            $m.Body        | Should -Match '\[\[winci-runner\]\]'
        }
    }
    It 'splits triggers into a lowercased array' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:good } {
            param($C)
            $m = ConvertFrom-GenAIMemoryFile -Content $C
            @($m.Triggers).Count | Should -Be 3
            $m.Triggers | Should -Contain 'pester'
            $m.Triggers | Should -Contain 'test'
            $m.Triggers | Should -Contain 'bootstrap'
        }
    }
    It 'defaults type to project and source to human when omitted' {
        InModuleScope PowerGenAI {
            $m = ConvertFrom-GenAIMemoryFile -Content "---`nname: n`n---`nbody"
            $m.IsValid | Should -BeTrue
            $m.Type    | Should -Be 'project'
            $m.Source  | Should -Be 'human'
            @($m.Triggers).Count | Should -Be 0
        }
    }
    It 'fails without frontmatter' {
        InModuleScope PowerGenAI {
            $m = ConvertFrom-GenAIMemoryFile -Content 'just a body'
            $m.IsValid | Should -BeFalse
            $m.Error   | Should -Match 'frontmatter'
        }
    }
    It 'fails without a name' {
        InModuleScope PowerGenAI {
            $m = ConvertFrom-GenAIMemoryFile -Content "---`ndescription: d`n---`nbody"
            $m.IsValid | Should -BeFalse
            $m.Error   | Should -Match 'name'
        }
    }
    It 'rejects an unknown type' {
        InModuleScope PowerGenAI {
            $m = ConvertFrom-GenAIMemoryFile -Content "---`nname: n`ntype: episodic`n---`nb"
            $m.IsValid | Should -BeFalse
            $m.Error   | Should -Match 'type'
        }
    }
    It 'rejects an unknown source (provenance must be trustworthy)' {
        InModuleScope PowerGenAI {
            $m = ConvertFrom-GenAIMemoryFile -Content "---`nname: n`nsource: fabricated`n---`nb"
            $m.IsValid | Should -BeFalse
            $m.Error   | Should -Match 'source'
        }
    }
    It 'accepts source distilled' {
        InModuleScope PowerGenAI {
            (ConvertFrom-GenAIMemoryFile -Content "---`nname: n`nsource: distilled`n---`nb").Source | Should -Be 'distilled'
        }
    }
    It 'tolerates CRLF and an empty string without throwing' {
        InModuleScope PowerGenAI {
            (ConvertFrom-GenAIMemoryFile -Content "---`r`nname: n`r`n---`r`nbody").Name | Should -Be 'n'
            { ConvertFrom-GenAIMemoryFile -Content '' } | Should -Not -Throw
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryFile.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'ConvertFrom-GenAIMemoryFile' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/ConvertFrom-GenAIMemoryFile.ps1
function ConvertFrom-GenAIMemoryFile {
    <#
    .SYNOPSIS
        Parses a memory markdown file (YAML-ish frontmatter + fact body) into a hashtable.
    .DESCRIPTION
        Pure helper (no I/O), mirroring ConvertFrom-GenAISkillFile: the frontmatter is a '---'
        fenced block of simple key:value lines, so a light line parser suffices (no YAML module).
        Recognized keys: name (required), description, type, triggers (comma separated), source,
        created, updated. Type must be user|project|feedback|reference and source must be
        human|distilled - an unrecognized value is an error rather than a silent coercion, because
        provenance drives what the user is asked to trust. Returns
        @{ Name; Description; Type; Triggers; Source; Created; Updated; Body; IsValid; Error }
        and never throws.
    .PARAMETER Content
        The full text of a memory .md file.
    .EXAMPLE
        $m = ConvertFrom-GenAIMemoryFile -Content (Get-Content $p -Raw)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Content)

    $result = @{
        Name = ''; Description = ''; Type = 'project'; Triggers = @(); Source = 'human'
        Created = ''; Updated = ''; Body = ''; IsValid = $false; Error = ''
    }

    $lines = ($Content -replace "`r`n", "`n") -split "`n"

    # Locate the frontmatter: the first two lines that are exactly '---'.
    $start = -1; $end = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -eq '---') {
            if ($start -lt 0) { $start = $i }
            elseif ($end -lt 0) { $end = $i; break }
        }
    }
    if ($start -lt 0 -or $end -lt 0) {
        $result.Error = 'Missing or unterminated YAML frontmatter (a "---" fenced block).'
        return $result
    }

    $fm = @()
    if ($end -gt ($start + 1)) { $fm = $lines[($start + 1)..($end - 1)] }
    foreach ($l in $fm) {
        if ($l -match '^\s*([A-Za-z][A-Za-z0-9_-]*)\s*:\s*(.*)$') {
            $key = $Matches[1].ToLower()
            $val = $Matches[2].Trim().Trim('"').Trim("'")
            switch ($key) {
                'name'        { $result.Name = $val }
                'description' { $result.Description = $val }
                'created'     { $result.Created = $val }
                'updated'     { $result.Updated = $val }
                'type'        { if (-not [string]::IsNullOrWhiteSpace($val)) { $result.Type = $val.ToLower() } }
                'source'      { if (-not [string]::IsNullOrWhiteSpace($val)) { $result.Source = $val.ToLower() } }
                'triggers'    {
                    $result.Triggers = @($val -split ',' |
                        ForEach-Object { $_.Trim().ToLower() } |
                        Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
                }
            }
        }
    }

    if ($end -lt ($lines.Count - 1)) {
        $result.Body = (($lines[($end + 1)..($lines.Count - 1)]) -join "`n").Trim()
    }

    if ([string]::IsNullOrWhiteSpace($result.Name)) {
        $result.Error = 'Frontmatter is missing a name.'
        return $result
    }
    if ($result.Type -notin @('user', 'project', 'feedback', 'reference')) {
        $result.Error = "Unknown type '$($result.Type)' (expected user|project|feedback|reference)."
        return $result
    }
    if ($result.Source -notin @('human', 'distilled')) {
        $result.Error = "Unknown source '$($result.Source)' (expected human|distilled)."
        return $result
    }

    $result.IsValid = $true
    return $result
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryFile.Tests.ps1 -Output Detailed"`
Expected: PASS, 9 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/ConvertFrom-GenAIMemoryFile.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/ConvertFrom-GenAIMemoryFile.ps1 tests/Private.MemoryFile.Tests.ps1
git commit -m "feat(memory): parse memory frontmatter + body (validated type and provenance)"
```

---

### Task 3: `ConvertTo-GenAIMemoryFile` (renderer, round-trips with Task 2)

**Files:**
- Create: `Private/ConvertTo-GenAIMemoryFile.ps1`
- Test: `tests/Private.MemoryFile.Tests.ps1` (append a new `Describe`)

**Interfaces:**
- Consumes: `ConvertFrom-GenAIMemoryFile` (round-trip assertions).
- Produces: `ConvertTo-GenAIMemoryFile -Memory <hashtable> -> <string>` — full file text, frontmatter then body.

- [ ] **Step 1: Write the failing test** (append to `tests/Private.MemoryFile.Tests.ps1`)

```powershell
Describe 'ConvertTo-GenAIMemoryFile' {
    It 'renders frontmatter then body' {
        InModuleScope PowerGenAI {
            $txt = ConvertTo-GenAIMemoryFile -Memory @{
                Name = 'n'; Description = 'd'; Type = 'user'; Triggers = @('a', 'b')
                Source = 'human'; Created = 'c1'; Updated = 'u1'; Body = 'the fact'
            }
            $txt | Should -Match '(?m)^---$'
            $txt | Should -Match '(?m)^name: n$'
            $txt | Should -Match '(?m)^type: user$'
            $txt | Should -Match '(?m)^triggers: a, b$'
            $txt | Should -Match '(?m)^source: human$'
            $txt | Should -Match 'the fact'
        }
    }
    It 'round-trips through the parser without loss' {
        InModuleScope PowerGenAI {
            $orig = @{
                Name = 'round-trip'; Description = 'desc here'; Type = 'feedback'
                Triggers = @('x', 'y', 'z'); Source = 'distilled'
                Created = '2026-07-25T00:00:00'; Updated = '2026-07-25T01:00:00'
                Body = "line one`n`nline two"
            }
            $back = ConvertFrom-GenAIMemoryFile -Content (ConvertTo-GenAIMemoryFile -Memory $orig)
            $back.IsValid     | Should -BeTrue
            $back.Name        | Should -Be $orig.Name
            $back.Description | Should -Be $orig.Description
            $back.Type        | Should -Be $orig.Type
            $back.Source      | Should -Be $orig.Source
            $back.Created     | Should -Be $orig.Created
            $back.Updated     | Should -Be $orig.Updated
            ($back.Triggers -join ',') | Should -Be ($orig.Triggers -join ',')
            $back.Body        | Should -Be $orig.Body
        }
    }
    It 'renders an empty triggers list as an empty value that parses back to zero triggers' {
        InModuleScope PowerGenAI {
            $txt = ConvertTo-GenAIMemoryFile -Memory @{ Name = 'n'; Triggers = @(); Type = 'project'; Source = 'human' }
            @((ConvertFrom-GenAIMemoryFile -Content $txt).Triggers).Count | Should -Be 0
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryFile.Tests.ps1 -Output Detailed"`
Expected: the 3 new tests FAIL — `'ConvertTo-GenAIMemoryFile' is not recognized`; the 9 from Task 2 still pass.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/ConvertTo-GenAIMemoryFile.ps1
function ConvertTo-GenAIMemoryFile {
    <#
    .SYNOPSIS
        Renders a memory record hashtable back into memory-file markdown text.
    .DESCRIPTION
        Pure helper (no I/O). Emits a '---' fenced frontmatter block (name, description, type,
        triggers as a comma-separated list, source, created, updated) followed by a blank line and
        the trimmed body. Round-trips exactly with ConvertFrom-GenAIMemoryFile, which is the
        contract the store's read-modify-write path depends on.
    .PARAMETER Memory
        @{ Name; Description; Type; Triggers; Source; Created; Updated; Body }.
    .EXAMPLE
        ConvertTo-GenAIMemoryFile -Memory $m | Set-Content -LiteralPath $p -Encoding UTF8
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][hashtable]$Memory)

    $triggers = (@($Memory.Triggers) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join ', '
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine('---')
    [void]$sb.AppendLine("name: $([string]$Memory.Name)")
    [void]$sb.AppendLine("description: $([string]$Memory.Description)")
    [void]$sb.AppendLine("type: $([string]$Memory.Type)")
    [void]$sb.AppendLine("triggers: $triggers")
    [void]$sb.AppendLine("source: $([string]$Memory.Source)")
    [void]$sb.AppendLine("created: $([string]$Memory.Created)")
    [void]$sb.AppendLine("updated: $([string]$Memory.Updated)")
    [void]$sb.AppendLine('---')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(([string]$Memory.Body).Trim())
    return $sb.ToString()
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryFile.Tests.ps1 -Output Detailed"`
Expected: PASS, 12 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/ConvertTo-GenAIMemoryFile.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/ConvertTo-GenAIMemoryFile.ps1 tests/Private.MemoryFile.Tests.ps1
git commit -m "feat(memory): render memory records to markdown (round-trips with the parser)"
```

---

### Task 4: `Save-GenAIMemory` + `Import-GenAIMemory` (single-file IO)

**Files:**
- Create: `Private/Save-GenAIMemory.ps1`, `Private/Import-GenAIMemory.ps1`
- Test: `tests/Private.MemoryStore.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIMemoryPath`, `ConvertTo-GenAIMemoryFile`, `ConvertFrom-GenAIMemoryFile`, `ConvertTo-GenAISessionSafeName`.
- Produces:
  - `Save-GenAIMemory -Memory <hashtable> -Scope global|workspace [-WorkingDir <string>] [-Root <string>] -> <string>` (the written file path; creates the dir).
  - `Import-GenAIMemory -Path <string> -> <hashtable>` (parsed record plus a `Path` key; `$null` if the file is missing or invalid).

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryStore.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Save-GenAIMemory / Import-GenAIMemory' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    }
    It 'writes a global memory into the global dir as safe-name.md' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $p = Save-GenAIMemory -Root $R -Scope global -Memory @{
                Name = 'My Fact!'; Description = 'd'; Type = 'user'; Triggers = @('t')
                Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'b'
            }
            # ConvertTo-GenAISessionSafeName: 'My Fact!' -> 'My-Fact' (illegal chars -> '-', then trimmed)
            $p | Should -Be (Join-Path (Join-Path $R 'global') 'My-Fact.md')
            Test-Path -LiteralPath $p | Should -BeTrue
        }
    }
    It 'writes a workspace memory under the workspaces safe-dir' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $p = Save-GenAIMemory -Root $R -Scope workspace -WorkingDir 'C:\dev\proj' -Memory @{
                Name = 'f'; Type = 'project'; Source = 'human'; Triggers = @(); Body = 'b'
            }
            $safe = ConvertTo-GenAISessionSafeName -Name 'C:\dev\proj'
            $p | Should -Be (Join-Path (Join-Path (Join-Path $R 'workspaces') $safe) 'f.md')
            Test-Path -LiteralPath $p | Should -BeTrue
        }
    }
    It 'round-trips a saved memory through Import-GenAIMemory' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $p = Save-GenAIMemory -Root $R -Scope global -Memory @{
                Name = 'rt'; Description = 'desc'; Type = 'feedback'; Triggers = @('a', 'b')
                Source = 'distilled'; Created = 'c1'; Updated = 'u1'; Body = "two`nlines"
            }
            $m = Import-GenAIMemory -Path $p
            $m.Name   | Should -Be 'rt'
            $m.Type   | Should -Be 'feedback'
            $m.Source | Should -Be 'distilled'
            $m.Body   | Should -Be "two`nlines"
            $m.Path   | Should -Be $p
            ($m.Triggers -join ',') | Should -Be 'a,b'
        }
    }
    It 'overwrites the same name rather than duplicating it' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $base = @{ Name = 'dup'; Type = 'user'; Source = 'human'; Triggers = @() }
            Save-GenAIMemory -Root $R -Scope global -Memory ($base + @{ Body = 'first' })  | Out-Null
            Save-GenAIMemory -Root $R -Scope global -Memory ($base + @{ Body = 'second' }) | Out-Null
            $files = @(Get-ChildItem (Join-Path $R 'global') -Filter '*.md')
            $files.Count | Should -Be 1
            (Import-GenAIMemory -Path $files[0].FullName).Body | Should -Be 'second'
        }
    }
    It 'returns $null for a missing file and for an invalid one' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Import-GenAIMemory -Path (Join-Path $R 'nope.md') | Should -BeNullOrEmpty
            New-Item -ItemType Directory -Path $R -Force | Out-Null
            $bad = Join-Path $R 'bad.md'
            Set-Content -LiteralPath $bad -Value 'no frontmatter here' -Encoding UTF8
            Import-GenAIMemory -Path $bad | Should -BeNullOrEmpty
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryStore.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Save-GenAIMemory' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Save-GenAIMemory.ps1
function Save-GenAIMemory {
    <#
    .SYNOPSIS
        Writes one memory record to the store and returns its file path.
    .DESCRIPTION
        Resolves the scope dir via Get-GenAIMemoryPath, creates it if needed, and writes
        <safe-name>.md (ConvertTo-GenAISessionSafeName over the record's Name). Saving the same
        name overwrites in place - the name is the memory's identity, which is what makes the
        distillation update-vs-new check in Sub-project C possible.
    .PARAMETER Memory
        @{ Name; Description; Type; Triggers; Source; Created; Updated; Body }.
    .PARAMETER Scope
        'global' or 'workspace'.
    .PARAMETER WorkingDir
        The workspace's working directory (workspace scope only).
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .EXAMPLE
        Save-GenAIMemory -Memory $m -Scope global
    .NOTES
        PowerShell 7.6+. Private (not exported). Touches only the memory store.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes a per-user memory record; not destructive system state.')]
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Memory,
        [Parameter(Mandatory = $true)][ValidateSet('global', 'workspace')][string]$Scope,
        [string]$WorkingDir,
        [string]$Root
    )

    $dir = Get-GenAIMemoryPath -Scope $Scope -WorkingDir $WorkingDir -Root $Root
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

    $safe = ConvertTo-GenAISessionSafeName -Name ([string]$Memory.Name)
    $path = Join-Path $dir "$safe.md"
    (ConvertTo-GenAIMemoryFile -Memory $Memory) | Set-Content -LiteralPath $path -Encoding UTF8
    return $path
}
```

```powershell
# Private/Import-GenAIMemory.ps1
function Import-GenAIMemory {
    <#
    .SYNOPSIS
        Reads and parses one memory file; returns $null when it is missing or malformed.
    .DESCRIPTION
        Thin IO wrapper over ConvertFrom-GenAIMemoryFile. Adds a 'Path' key so callers can show,
        remove, or promote the file. A malformed file is skipped ($null) rather than thrown, so one
        bad hand-edit cannot break store enumeration or the per-turn index.
    .PARAMETER Path
        Full path to a memory .md file.
    .EXAMPLE
        $m = Import-GenAIMemory -Path $p
    .NOTES
        PowerShell 7.6+. Private (not exported). Reads one file.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try { $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 } catch { return $null }

    $m = ConvertFrom-GenAIMemoryFile -Content $raw
    if (-not $m.IsValid) { return $null }
    $m['Path'] = $Path
    return $m
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryStore.Tests.ps1 -Output Detailed"`
Expected: PASS, 5 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Save-GenAIMemory.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Import-GenAIMemory.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Save-GenAIMemory.ps1 Private/Import-GenAIMemory.ps1 tests/Private.MemoryStore.Tests.ps1
git commit -m "feat(memory): save and load single memory files"
```

---

### Task 5: `Get-GenAIMemoryList` + `Remove-GenAIMemory` (enumerate + delete)

**Files:**
- Create: `Private/Get-GenAIMemoryList.ps1`, `Private/Remove-GenAIMemory.ps1`
- Test: `tests/Private.MemoryStore.Tests.ps1` (append)

**Interfaces:**
- Consumes: `Get-GenAIMemoryPath`, `Import-GenAIMemory`, `Save-GenAIMemory`.
- Produces:
  - `Get-GenAIMemoryList [-WorkingDir <string>] [-Root <string>] -> <object[]>` — every valid memory from the global scope plus the given workspace, each with `Path` and a `Scope` key (`'global'`/`'workspace'`), sorted by `Name`. **Emits its records normally (plain `return @(...)`); every call site wraps in `@()`** — see the collection-return convention in Global Constraints.
  - `Remove-GenAIMemory -Name <string> [-WorkingDir <string>] [-Root <string>] -> <bool>` — `$true` if a file was deleted.

- [ ] **Step 1: Write the failing test** (append to `tests/Private.MemoryStore.Tests.ps1`)

```powershell
Describe 'Get-GenAIMemoryList / Remove-GenAIMemory' {
    It 'returns an empty array when the store does not exist' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $null -eq $l | Should -BeFalse
            $l.Count | Should -Be 0
        }
    }
    It 'merges global and the given workspace, tagging Scope, sorted by name' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemory -Root $R -Scope global -Memory @{ Name = 'zeta'; Type = 'user'; Source = 'human'; Triggers = @(); Body = 'g' } | Out-Null
            Save-GenAIMemory -Root $R -Scope workspace -WorkingDir 'C:\w' -Memory @{ Name = 'alpha'; Type = 'project'; Source = 'human'; Triggers = @(); Body = 'w' } | Out-Null
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l.Count | Should -Be 2
            $l[0].Name | Should -Be 'alpha'
            $l[0].Scope | Should -Be 'workspace'
            $l[1].Name | Should -Be 'zeta'
            $l[1].Scope | Should -Be 'global'
        }
    }
    It 'excludes memories belonging to a different workspace' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemory -Root $R -Scope workspace -WorkingDir 'C:\one' -Memory @{ Name = 'only-one'; Type = 'project'; Source = 'human'; Triggers = @(); Body = 'x' } | Out-Null
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\two').Count | Should -Be 0
        }
    }
    It 'skips a malformed file instead of failing the whole listing' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemory -Root $R -Scope global -Memory @{ Name = 'good'; Type = 'user'; Source = 'human'; Triggers = @(); Body = 'ok' } | Out-Null
            Set-Content -LiteralPath (Join-Path (Join-Path $R 'global') 'broken.md') -Value 'garbage' -Encoding UTF8
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l.Count | Should -Be 1
            $l[0].Name | Should -Be 'good'
        }
    }
    It 'removes by name from either scope and reports whether it deleted anything' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemory -Root $R -Scope global -Memory @{ Name = 'gone'; Type = 'user'; Source = 'human'; Triggers = @(); Body = 'x' } | Out-Null
            Remove-GenAIMemory -Root $R -Name 'gone' -WorkingDir 'C:\w' | Should -BeTrue
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w').Count | Should -Be 0
            Remove-GenAIMemory -Root $R -Name 'never-existed' -WorkingDir 'C:\w' | Should -BeFalse
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryStore.Tests.ps1 -Output Detailed"`
Expected: the 5 new tests FAIL — `'Get-GenAIMemoryList' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Get-GenAIMemoryList.ps1
function Get-GenAIMemoryList {
    <#
    .SYNOPSIS
        Enumerates every valid memory in the global scope plus one workspace scope.
    .DESCRIPTION
        Reads <root>\global\*.md and <root>\workspaces\<safe(WorkingDir)>\*.md, parsing each via
        Import-GenAIMemory and tagging it with a Scope key. Malformed files are skipped so one bad
        hand-edit cannot break the listing or the per-turn index. Sorted by Name. Emits its records
        normally, so callers MUST wrap the call in @() to get a reliable array - deliberately NOT the
        leading-comma idiom, which would return one wrapped object and make every @() call site
        report a count of 1.
    .PARAMETER WorkingDir
        The workspace whose scope to include alongside global.
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .EXAMPLE
        $all = Get-GenAIMemoryList -WorkingDir $script:genAISessionWorkingDir
    .NOTES
        PowerShell 7.6+. Private (not exported). Reads the memory store only.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [string]$WorkingDir,
        [string]$Root
    )

    $out = [System.Collections.Generic.List[object]]::new()
    $scopes = @(
        @{ Scope = 'global';    Dir = (Get-GenAIMemoryPath -Scope global -Root $Root) }
        @{ Scope = 'workspace'; Dir = (Get-GenAIMemoryPath -Scope workspace -WorkingDir $WorkingDir -Root $Root) }
    )
    foreach ($s in $scopes) {
        if (-not (Test-Path -LiteralPath $s.Dir)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $s.Dir -Filter '*.md' -File -ErrorAction SilentlyContinue)) {
            $m = Import-GenAIMemory -Path $f.FullName
            if ($null -eq $m) { continue }
            $m['Scope'] = $s.Scope
            $out.Add($m)
        }
    }
    return @($out | Sort-Object { [string]$_.Name })
}
```

```powershell
# Private/Remove-GenAIMemory.ps1
function Remove-GenAIMemory {
    <#
    .SYNOPSIS
        Deletes a memory by name from the global or workspace scope; $true if one was deleted.
    .DESCRIPTION
        Resolves <safe-name>.md in both scopes and deletes whichever exists (workspace first, then
        global). Returns $false when nothing matched so callers can report "no such memory" instead
        of silently succeeding.
    .PARAMETER Name
        The memory's name (its identity, and the basis of its file name).
    .PARAMETER WorkingDir
        The workspace scope to search alongside global.
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .EXAMPLE
        Remove-GenAIMemory -Name 'pester-5-pinned'
    .NOTES
        PowerShell 7.6+. Private (not exported). Deletes one file in the memory store.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Deletes one per-user memory record at explicit user request; the command layer confirms.')]
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$WorkingDir,
        [string]$Root
    )

    $safe = ConvertTo-GenAISessionSafeName -Name $Name
    $candidates = @(
        (Join-Path (Get-GenAIMemoryPath -Scope workspace -WorkingDir $WorkingDir -Root $Root) "$safe.md")
        (Join-Path (Get-GenAIMemoryPath -Scope global -Root $Root) "$safe.md")
    )
    foreach ($p in $candidates) {
        if (Test-Path -LiteralPath $p -PathType Leaf) {
            Remove-Item -LiteralPath $p -Force
            return $true
        }
    }
    return $false
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryStore.Tests.ps1 -Output Detailed"`
Expected: PASS, 10 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAIMemoryList.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Remove-GenAIMemory.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Get-GenAIMemoryList.ps1 Private/Remove-GenAIMemory.ps1 tests/Private.MemoryStore.Tests.ps1
git commit -m "feat(memory): enumerate both scopes and remove by name"
```

---

### Task 6: `Format-GenAIMemoryIndex` (the injected index, capped)

> **⚠ Superseded by fix commit `f99100c`.** The Step 3 code below does NOT enforce a hard cap: the
> header and the `"... N more not shown"` line are appended unconditionally, outside the per-item
> budget check. Measured: `-MaxChars 0/-5/10` all returned the same 215-char string, and
> `-MaxChars 1000` returned 1028. The Step 1 test hid it with a padded `-BeLessOrEqual 1200`
> assertion. The shipped implementation reserves room for the notice, returns `''` for a
> non-positive cap, and ends with a defensive clamp; the test asserts `-le` the requested cap.
> **Read `Private/Format-GenAIMemoryIndex.ps1` on disk, not the block below, if reimplementing.**

**Files:**
- Create: `Private/Format-GenAIMemoryIndex.ps1`
- Test: `tests/Private.MemoryIndex.Tests.ps1`

**Interfaces:**
- Consumes: memory records shaped like `Get-GenAIMemoryList` output (`Name`, `Description`, `Type`, `Scope`).
- Produces: `Format-GenAIMemoryIndex -Memories <object[]> [-MaxChars <int>] -> <string>` — `''` for no memories; otherwise a header plus one line per memory, hard-capped.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryIndex.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Format-GenAIMemoryIndex' {
    It 'returns an empty string when there are no memories' {
        InModuleScope PowerGenAI {
            Format-GenAIMemoryIndex -Memories @() | Should -Be ''
        }
    }
    It 'renders a header and one line per memory with type and description' {
        InModuleScope PowerGenAI {
            $txt = Format-GenAIMemoryIndex -Memories @(
                @{ Name = 'a-fact'; Description = 'about a'; Type = 'user';    Scope = 'global' }
                @{ Name = 'b-fact'; Description = 'about b'; Type = 'project'; Scope = 'workspace' }
            )
            $txt | Should -Match 'KNOWN FACTS'
            $txt | Should -Match '(?m)^- a-fact \(user\): about a$'
            $txt | Should -Match '(?m)^- b-fact \(project\): about b$'
        }
    }
    It 'states that bodies are available on request so the model does not invent them' {
        InModuleScope PowerGenAI {
            $txt = Format-GenAIMemoryIndex -Memories @(@{ Name = 'n'; Description = 'd'; Type = 'user'; Scope = 'global' })
            $txt | Should -Match 'index'
        }
    }
    It 'caps the output and says how many were omitted' {
        InModuleScope PowerGenAI {
            $many = 1..400 | ForEach-Object {
                @{ Name = "fact-$_"; Description = ('x' * 60); Type = 'project'; Scope = 'workspace' }
            }
            $txt = Format-GenAIMemoryIndex -Memories $many -MaxChars 1000
            $txt.Length | Should -BeLessOrEqual 1200
            $txt | Should -Match 'more not shown'
        }
    }
    It 'falls back to the name when a description is missing' {
        InModuleScope PowerGenAI {
            $txt = Format-GenAIMemoryIndex -Memories @(@{ Name = 'bare'; Description = ''; Type = 'user'; Scope = 'global' })
            $txt | Should -Match '(?m)^- bare \(user\)$'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryIndex.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Format-GenAIMemoryIndex' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Format-GenAIMemoryIndex.ps1
function Format-GenAIMemoryIndex {
    <#
    .SYNOPSIS
        Renders the memory index block that rides into the standing system prompt.
    .DESCRIPTION
        Pure helper (no I/O). One line per memory - "- <name> (<type>): <description>" - under a
        short header that tells the model this is an INDEX (bodies are not included), so it asks
        rather than inventing detail. Hard-capped at -MaxChars (default 8000, mirroring the
        16000-char POWERGENAI.md cap in Import-GenAIProjectContext) because this text is paid for
        on EVERY turn; when the cap trims the list it says how many were omitted rather than
        silently truncating.
    .PARAMETER Memories
        Memory records (Name, Description, Type, Scope) - typically Get-GenAIMemoryList output.
    .PARAMETER MaxChars
        Hard cap for the rendered block (default 8000).
    .EXAMPLE
        Format-GenAIMemoryIndex -Memories (Get-GenAIMemoryList)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyCollection()][object[]]$Memories = @(),
        [int]$MaxChars = 8000
    )

    $items = @($Memories | Where-Object { $_ -and -not [string]::IsNullOrWhiteSpace([string]$_.Name) })
    if ($items.Count -eq 0) { return '' }

    $header = @(
        'KNOWN FACTS (memory index - names and summaries only, not full bodies).'
        'Use these when relevant; if you need a fact''s detail, say which one you need.'
    ) -join "`n"

    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append($header)
    $shown = 0
    foreach ($m in $items) {
        $desc = [string]$m.Description
        $line = if ([string]::IsNullOrWhiteSpace($desc)) {
            "`n- $([string]$m.Name) ($([string]$m.Type))"
        } else {
            "`n- $([string]$m.Name) ($([string]$m.Type)): $desc"
        }
        if (($sb.Length + $line.Length) -gt $MaxChars) { break }
        [void]$sb.Append($line)
        $shown++
    }
    if ($shown -lt $items.Count) {
        [void]$sb.Append("`n- ... $($items.Count - $shown) more not shown (index cap reached; prune with /memory rm)")
    }
    return $sb.ToString()
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryIndex.Tests.ps1 -Output Detailed"`
Expected: PASS, 5 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Format-GenAIMemoryIndex.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Format-GenAIMemoryIndex.ps1 tests/Private.MemoryIndex.Tests.ps1
git commit -m "feat(memory): render the capped memory index for the standing prompt"
```

---

### Task 7: `Import-GenAIMemoryStore` — the `$script:GenAIMemory` cache

**Files:**
- Create: `Private/Import-GenAIMemoryStore.ps1`
- Modify: `PowerGenAI.psm1` (add the load call beside `Import-GenAITheme`)
- Test: `tests/Private.MemoryCache.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIMemoryList`.
- Produces:
  - `Import-GenAIMemoryStore [-WorkingDir <string>] [-Root <string>] [-PassThru] -> <object[]>|$null` — populates `$script:GenAIMemory` (always an array) and `$script:GenAIMemoryIndex` (the rendered index string).
  - Callers read `$script:GenAIMemory`; every write path calls `Import-GenAIMemoryStore` afterwards to invalidate.

**Why:** index injection is per-turn. Re-reading the store each turn would be per-turn file IO on the hot path — the exact class of cost the perf audit flagged. This mirrors `Import-GenAISkill` → `$script:GenAISkills`, which `/reload` already re-runs.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryCache.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Import-GenAIMemoryStore' {
    BeforeEach { $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) }
    It 'populates an empty array and an empty index for an empty store' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Import-GenAIMemoryStore -Root $R -WorkingDir 'C:\w'
            $null -eq $script:GenAIMemory | Should -BeFalse
            @($script:GenAIMemory).Count | Should -Be 0
            $script:GenAIMemoryIndex | Should -Be ''
        }
    }
    It 'caches the records and the rendered index' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemory -Root $R -Scope global -Memory @{ Name = 'cached'; Description = 'desc'; Type = 'user'; Source = 'human'; Triggers = @(); Body = 'b' } | Out-Null
            Import-GenAIMemoryStore -Root $R -WorkingDir 'C:\w'
            @($script:GenAIMemory).Count | Should -Be 1
            $script:GenAIMemory[0].Name  | Should -Be 'cached'
            $script:GenAIMemoryIndex     | Should -Match 'cached'
        }
    }
    It 'reflects a new memory only after being re-run (explicit invalidation)' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Import-GenAIMemoryStore -Root $R -WorkingDir 'C:\w'
            Save-GenAIMemory -Root $R -Scope global -Memory @{ Name = 'later'; Description = 'd'; Type = 'user'; Source = 'human'; Triggers = @(); Body = 'b' } | Out-Null
            @($script:GenAIMemory).Count | Should -Be 0
            Import-GenAIMemoryStore -Root $R -WorkingDir 'C:\w'
            @($script:GenAIMemory).Count | Should -Be 1
        }
    }
    It 'returns the records with -PassThru' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemory -Root $R -Scope global -Memory @{ Name = 'pt'; Description = 'd'; Type = 'user'; Source = 'human'; Triggers = @(); Body = 'b' } | Out-Null
            @(Import-GenAIMemoryStore -Root $R -WorkingDir 'C:\w' -PassThru).Count | Should -Be 1
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryCache.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Import-GenAIMemoryStore' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Import-GenAIMemoryStore.ps1
function Import-GenAIMemoryStore {
    <#
    .SYNOPSIS
        Loads the memory store into $script:GenAIMemory and caches its rendered index.
    .DESCRIPTION
        Index injection happens on EVERY turn, so the store is parsed once here and cached rather
        than re-read per turn (the same pattern as Import-GenAISkill -> $script:GenAISkills; the
        perf audit flags per-turn rework). Sets $script:GenAIMemory (always an array) and
        $script:GenAIMemoryIndex (the string Get-GenAISystemPrompt injects). Re-runnable: called at
        module load, by /reload, and by every write path as its invalidation step.
    .PARAMETER WorkingDir
        The workspace scope to load alongside global; defaults to the active session's working dir.
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .PARAMETER PassThru
        Also emit the loaded records.
    .EXAMPLE
        Import-GenAIMemoryStore          # after a write, to invalidate the cache
    .NOTES
        PowerShell 7.6+. Private (not exported). Reads the memory store; mutates module state.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Populates in-memory module state; no system state changes.')]
    [CmdletBinding()]
    param(
        [string]$WorkingDir,
        [string]$Root,
        [switch]$PassThru
    )

    if ([string]::IsNullOrWhiteSpace($WorkingDir)) { $WorkingDir = [string]$script:genAISessionWorkingDir }
    $records = @(Get-GenAIMemoryList -WorkingDir $WorkingDir -Root $Root)
    $script:GenAIMemory = $records
    $script:GenAIMemoryIndex = Format-GenAIMemoryIndex -Memories $records
    if ($PassThru) { return $records }
}
```

- [ ] **Step 4: Wire it into the module loader**

In `PowerGenAI.psm1`, immediately after the `Import-GenAITheme` line, add:

```powershell
# Load the markdown memory store (index rides into the standing prompt; see Get-GenAISystemPrompt).
$script:GenAIMemory = @()
$script:GenAIMemoryIndex = ''
Import-GenAIMemoryStore
```

- [ ] **Step 5: Run the test and the full suite**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryCache.Tests.ps1 -Output Detailed"`
Expected: PASS, 4 tests.
Run: `pwsh -NoProfile -File ./build.ps1 -Task Test`
Expected: the whole suite still passes (module import must not break — `Import-GenAIMemoryStore` runs on every import).

- [ ] **Step 6: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Import-GenAIMemoryStore.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./PowerGenAI.psm1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Import-GenAIMemoryStore.ps1 PowerGenAI.psm1 tests/Private.MemoryCache.Tests.ps1
git commit -m "feat(memory): cache the store in module state, loaded at import"
```

---

### Task 8: Inject the index as `Get-GenAISystemPrompt`'s third part

**Files:**
- Modify: `Private/Get-GenAISystemPrompt.ps1`
- Test: `tests/Private.MemorySystemPrompt.Tests.ps1`

**Interfaces:**
- Consumes: `$script:GenAIMemoryIndex` (Task 7).
- Produces: `Get-GenAISystemPrompt` returns project context, then the memory index, then the role — joined by blank lines, each part omitted when empty. Order matters: facts precede the persona so the role's instructions are the last thing the model reads.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemorySystemPrompt.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAISystemPrompt with memory' {
    It 'includes the cached memory index' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = ''
            $script:genAIActiveRole = $null
            $script:GenAIMemoryIndex = 'KNOWN FACTS: - x (user): y'
            Get-GenAISystemPrompt | Should -Match 'KNOWN FACTS'
        }
    }
    It 'orders parts project-context, memory, role' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'PROJECTCTX'
            $script:GenAIMemoryIndex = 'MEMIDX'
            $script:genAIActiveRole = @{ Name = 'r'; System = 'ROLESYS' }
            $s = Get-GenAISystemPrompt
            $s.IndexOf('PROJECTCTX') | Should -BeLessThan $s.IndexOf('MEMIDX')
            $s.IndexOf('MEMIDX')     | Should -BeLessThan $s.IndexOf('ROLESYS')
        }
    }
    It 'omits memory when the index is empty' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'ONLYCTX'
            $script:GenAIMemoryIndex = ''
            $script:genAIActiveRole = $null
            Get-GenAISystemPrompt | Should -Be 'ONLYCTX'
        }
    }
    It 'returns an empty string when nothing is set' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = ''
            $script:GenAIMemoryIndex = ''
            $script:genAIActiveRole = $null
            Get-GenAISystemPrompt | Should -Be ''
        }
    }
    It 'tolerates an unset memory index variable' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'CTX'
            Remove-Variable -Name GenAIMemoryIndex -Scope Script -ErrorAction SilentlyContinue
            $script:genAIActiveRole = $null
            { Get-GenAISystemPrompt } | Should -Not -Throw
            Get-GenAISystemPrompt | Should -Be 'CTX'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemorySystemPrompt.Tests.ps1 -Output Detailed"`
Expected: the ordering and inclusion tests FAIL (the index is not part of the prompt yet).

- [ ] **Step 3: Modify the implementation**

Replace the body of `Private/Get-GenAISystemPrompt.ps1` (keep the comment-based help, updating `.SYNOPSIS`/`.DESCRIPTION` to mention memory) with:

```powershell
    [CmdletBinding()]
    param()

    $parts = [System.Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrWhiteSpace([string]$script:genAIProjectContext)) {
        $parts.Add([string]$script:genAIProjectContext)
    }
    # Memory index (capped in Format-GenAIMemoryIndex, cached by Import-GenAIMemoryStore). Placed
    # before the role so the persona's instructions are the last thing the model reads.
    if (-not [string]::IsNullOrWhiteSpace([string]$script:GenAIMemoryIndex)) {
        $parts.Add([string]$script:GenAIMemoryIndex)
    }
    if ($script:genAIActiveRole -and -not [string]::IsNullOrWhiteSpace([string]$script:genAIActiveRole.System)) {
        $parts.Add([string]$script:genAIActiveRole.System)
    }
    return ($parts -join "`n`n")
```

- [ ] **Step 4: Run the test and the full suite**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemorySystemPrompt.Tests.ps1 -Output Detailed"`
Expected: PASS, 5 tests.
Run: `pwsh -NoProfile -File ./build.ps1 -Task Test`
Expected: green — existing `Get-GenAISystemPrompt` tests must still pass (the change is additive).

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAISystemPrompt.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Get-GenAISystemPrompt.ps1 tests/Private.MemorySystemPrompt.Tests.ps1
git commit -m "feat(memory): inject the memory index into the standing system prompt"
```

---

### Task 9: `/remember` — `Public/New-GenAIMemory.ps1`

**Files:**
- Create: `Public/New-GenAIMemory.ps1`
- Test: `tests/Public.Remember.Tests.ps1`

**Interfaces:**
- Consumes: `Resolve-GenAIMemoryScope`, `Save-GenAIMemory`, `Import-GenAIMemoryStore`, `ConvertTo-GenAISessionSafeName`.
- Produces: `New-GenAIMemory -CommandInput <string> [-Root <string>] -> <void>` (writes and prints). Registered as `/remember`.

**Input grammar (exact):** `/remember [--global|--workspace] [--type <t>] <fact text>`
- The **name** is derived from the first ~6 words of the fact, safe-named and lowercased.
- The **description** is the first sentence (or first 100 chars) of the fact; the **body** is the whole fact.
- `--type` defaults to `project`. Scope comes from `Resolve-GenAIMemoryScope`.
- `Source` is **always** `human` here. Never `distilled`.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Public.Remember.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'New-GenAIMemory (/remember)' {
    BeforeEach { $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) }
    It 'registers the remember slash command' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('remember') | Should -BeTrue
            $script:GenAISlashCommands['remember'].Type | Should -Be 'Action'
        }
    }
    It 'writes a project fact to the workspace scope by default' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'The suite needs Pester 5 not 6' -Root $R
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l.Count | Should -Be 1
            $l[0].Scope  | Should -Be 'workspace'
            $l[0].Type   | Should -Be 'project'
            $l[0].Source | Should -Be 'human'
            $l[0].Body   | Should -Be 'The suite needs Pester 5 not 6'
        }
    }
    It 'sends a user-type fact to the global scope (type-driven default)' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput '--type user I prefer pros and cons lists' -Root $R
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l[0].Scope | Should -Be 'global'
            $l[0].Type  | Should -Be 'user'
            $l[0].Body  | Should -Be 'I prefer pros and cons lists'
        }
    }
    It 'honours an explicit --global override on a project fact' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput '--global Forgejo is the canonical git host' -Root $R
            (@(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w'))[0].Scope | Should -Be 'global'
        }
    }
    It 'derives a safe lowercased name and a description' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'Pester 5 is required. Six breaks discovery.' -Root $R
            $m = (@(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w'))[0]
            $m.Name        | Should -Match '^[a-z0-9-]+$'
            $m.Description | Should -Be 'Pester 5 is required.'
        }
    }
    It 'refuses empty input without writing anything' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput '   ' -Root $R
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w').Count | Should -Be 0
        }
    }
    It 'refreshes the cache so the new fact is in the standing prompt immediately' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'Cache invalidation works' -Root $R
            $script:GenAIMemoryIndex | Should -Match 'Cache invalidation works|cache-invalidation-works'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Remember.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'New-GenAIMemory' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Public/New-GenAIMemory.ps1
function New-GenAIMemory {
    <#
    .SYNOPSIS
        Records a durable fact in the markdown memory store (/remember).
    .DESCRIPTION
        Writes one memory file from human-typed text. Grammar:
        /remember [--global|--workspace] [--type user|project|feedback|reference] <fact>
        The name is derived from the fact's opening words, the description from its first sentence,
        and the body is the whole fact. Scope follows Resolve-GenAIMemoryScope (user/feedback ->
        global, otherwise workspace) unless overridden. Source is ALWAYS 'human' here - only the
        Sub-project C distillation path may write 'distilled', which is what keeps provenance
        meaningful. Ungated by design: this is human-authored input, the same trust basis as /run
        and ! executing only what you typed.
    .PARAMETER CommandInput
        The raw text after /remember, including any --flags.
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .EXAMPLE
        New-GenAIMemory -CommandInput '--type user I prefer pros/cons lists on decisions'
    .NOTES
        PowerShell 7.6+. Registered as the /remember slash command. No AI call.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes a per-user memory record at explicit user request.')]
    [CmdletBinding()]
    param(
        [string]$CommandInput = '',
        [string]$Root
    )

    $text = [string]$CommandInput
    $override = ''
    $type = 'project'

    # Pull leading flags off the front, in any order.
    while ($true) {
        if ($text -match '^\s*--(global|workspace)\b\s*(.*)$') {
            $override = $Matches[1]; $text = $Matches[2]; continue
        }
        if ($text -match '^\s*--type\s+([A-Za-z]+)\s*(.*)$') {
            $type = $Matches[1].ToLower(); $text = $Matches[2]; continue
        }
        break
    }
    $text = $text.Trim()

    if ([string]::IsNullOrWhiteSpace($text)) {
        Write-Host "`n• Usage: /remember [--global|--workspace] [--type user|project|feedback|reference] <fact>`n" -ForegroundColor Yellow
        return
    }
    if ($type -notin @('user', 'project', 'feedback', 'reference')) {
        Write-Host "`n• Unknown type '$type' (expected user|project|feedback|reference).`n" -ForegroundColor Yellow
        return
    }

    # Name: first ~6 words, safe-named and lowercased. Description: first sentence, capped.
    $words = @($text -split '\s+' | Where-Object { $_ } | Select-Object -First 6)
    $name = (ConvertTo-GenAISessionSafeName -Name ($words -join '-')).ToLower()
    $desc = if ($text -match '^(.*?[.!?])(\s|$)') { $Matches[1].Trim() } else { $text }
    if ($desc.Length -gt 100) { $desc = $desc.Substring(0, 100).Trim() }

    $now = (Get-Date).ToString('s')
    $scope = Resolve-GenAIMemoryScope -Type $type -Override $override
    $wd = [string]$script:genAISessionWorkingDir

    $memory = @{
        Name = $name; Description = $desc; Type = $type; Triggers = @()
        Source = 'human'; Created = $now; Updated = $now; Body = $text
    }
    $path = Save-GenAIMemory -Memory $memory -Scope $scope -WorkingDir $wd -Root $Root
    Import-GenAIMemoryStore -WorkingDir $wd -Root $Root   # invalidate the per-turn cache

    Write-Host "`n• Remembered '$name' ($type, $scope scope)." -ForegroundColor Cyan
    Write-Host ("  " + $path) -ForegroundColor DarkGray
    Write-Host ("  Add trigger keywords by editing that file's 'triggers:' line.`n") -ForegroundColor DarkGray
}

Register-GenAISlashCommand -Name "remember" -Description "Remember a fact durably (/remember [--global] [--type user] <fact>)" -Type "Action" -Action {
    param($CommandInput)
    New-GenAIMemory -CommandInput $CommandInput
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Remember.Tests.ps1 -Output Detailed"`
Expected: PASS, 7 tests.

> The two docs drift guards (`Docs.ReadmeCoverage`, `Docs.HelpCoverage`) now fail because `remember` is registered but undocumented. Task 12 fixes both — expected, not a regression.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Public/New-GenAIMemory.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Public/New-GenAIMemory.ps1 tests/Public.Remember.Tests.ps1
git commit -m "feat(memory): /remember writes a human-authored fact to the store"
```

---

### Task 10: `/memory` — `Public/Set-GenAIMemory.ps1`

**Files:**
- Create: `Public/Set-GenAIMemory.ps1`
- Test: `tests/Public.Memory.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIMemoryList`, `Remove-GenAIMemory`, `Save-GenAIMemory`, `Import-GenAIMemoryStore`, `Read-GenAIPrompt` (for the `rm` confirm).
- Produces: `Set-GenAIMemory -CommandInput <string> [-Root <string>] -> <void>`. Registered as `/memory`.

**Subcommands (exact):** bare/`list` · `show <name>` · `rm <name>` (confirms) · `search <term>` · `promote <name>` (workspace → global) · `demote <name>` (global → workspace).

`list` **must show the `source` column** — that is the read-time half of the provenance decision, so distilled facts are visibly distinct from ones you wrote.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Public.Memory.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Set-GenAIMemory (/memory)' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $script:genAISessionWorkingDir = 'C:\w'
            Save-GenAIMemory -Root $R -Scope global -Memory @{
                Name = 'human-fact'; Description = 'written by me'; Type = 'user'
                Triggers = @('pref'); Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'body one'
            } | Out-Null
            Save-GenAIMemory -Root $R -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'ai-fact'; Description = 'proposed by the model'; Type = 'project'
                Triggers = @('build'); Source = 'distilled'; Created = 'c'; Updated = 'u'; Body = 'body two'
            } | Out-Null
        }
    }
    It 'registers the memory slash command' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('memory') | Should -BeTrue
            $script:GenAISlashCommands['memory'].Type | Should -Be 'Action'
        }
    }
    It 'lists both memories and shows their source (provenance is visible)' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Set-GenAIMemory -CommandInput '' -Root $R
            $joined = $out -join "`n"
            $joined | Should -Match 'human-fact'
            $joined | Should -Match 'ai-fact'
            $joined | Should -Match 'distilled'
            $joined | Should -Match 'human'
        }
    }
    It 'shows one memory body by name' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Set-GenAIMemory -CommandInput 'show human-fact' -Root $R
            ($out -join "`n") | Should -Match 'body one'
        }
    }
    It 'searches names, descriptions, triggers, and bodies' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Set-GenAIMemory -CommandInput 'search body two' -Root $R
            $joined = $out -join "`n"
            $joined | Should -Match 'ai-fact'
            $joined | Should -Not -Match 'human-fact'
        }
    }
    It 'removes on a y confirm and refreshes the cache' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAIMemory -CommandInput 'rm human-fact' -Root $R
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w' | Where-Object { $_.Name -eq 'human-fact' }).Count | Should -Be 0
            $script:GenAIMemoryIndex | Should -Not -Match 'human-fact'
        }
    }
    It 'keeps the memory when the confirm is declined' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            Mock Read-GenAIPrompt { 'n' }
            Set-GenAIMemory -CommandInput 'rm human-fact' -Root $R
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w' | Where-Object { $_.Name -eq 'human-fact' }).Count | Should -Be 1
        }
    }
    It 'promotes a workspace memory to global, preserving its content' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            Set-GenAIMemory -CommandInput 'promote ai-fact' -Root $R
            $m = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w' | Where-Object { $_.Name -eq 'ai-fact' })
            $m.Count     | Should -Be 1
            $m[0].Scope  | Should -Be 'global'
            $m[0].Body   | Should -Be 'body two'
            $m[0].Source | Should -Be 'distilled'
        }
    }
    It 'reports a helpful message for an unknown name' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Set-GenAIMemory -CommandInput 'show nope' -Root $R
            ($out -join "`n") | Should -Match 'No memory'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Memory.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Set-GenAIMemory' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Public/Set-GenAIMemory.ps1
function Set-GenAIMemory {
    <#
    .SYNOPSIS
        Lists and curates the markdown memory store (/memory).
    .DESCRIPTION
        Subcommands: bare or 'list' (every memory with type, scope, and SOURCE), 'show <name>'
        (full body), 'rm <name>' (typed confirm), 'search <term>' (name/description/triggers/body),
        'promote <name>' (workspace -> global) and 'demote <name>' (global -> workspace). The list
        deliberately surfaces 'source' so a model-distilled fact is visibly distinct from one you
        wrote - memories are injected into every subsequent prompt, so provenance must be legible
        at read time, not just recorded at write time. No AI call anywhere in this command.
    .PARAMETER CommandInput
        The raw text after /memory.
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .EXAMPLE
        Set-GenAIMemory -CommandInput 'list'
    .NOTES
        PowerShell 7.6+. Registered as the /memory slash command.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Curates per-user memory records at explicit user request; rm confirms.')]
    [CmdletBinding()]
    param(
        [string]$CommandInput = '',
        [string]$Root
    )

    $wd = [string]$script:genAISessionWorkingDir
    $raw = ([string]$CommandInput).Trim()
    $verb = 'list'; $arg = ''
    if ($raw -match '^(\S+)\s*(.*)$') { $verb = $Matches[1].ToLower(); $arg = $Matches[2].Trim() }

    $all = @(Get-GenAIMemoryList -WorkingDir $wd -Root $Root)
    $find = {
        param($n)
        @($all | Where-Object { [string]$_.Name -eq $n }) | Select-Object -First 1
    }

    switch ($verb) {
        'list' {
            if ($all.Count -eq 0) {
                Write-Host "`n• No memories yet. Add one with /remember <fact>.`n" -ForegroundColor Yellow
                return
            }
            Write-Host "`nMemories ($($all.Count))" -ForegroundColor Cyan
            foreach ($m in $all) {
                Write-Host ("  {0,-28} {1,-10} {2,-10} {3}" -f $m.Name, $m.Type, $m.Scope, $m.Source) -ForegroundColor Gray
                if (-not [string]::IsNullOrWhiteSpace([string]$m.Description)) {
                    Write-Host ("      " + [string]$m.Description) -ForegroundColor DarkGray
                }
            }
            Write-Host ''
            return
        }
        'show' {
            $m = & $find $arg
            if (-not $m) { Write-Host "`n• No memory named '$arg'. Try /memory list.`n" -ForegroundColor Yellow; return }
            Write-Host "`n$($m.Name) ($($m.Type), $($m.Scope) scope, source: $($m.Source))" -ForegroundColor Cyan
            if (@($m.Triggers).Count -gt 0) { Write-Host ("  triggers: " + (@($m.Triggers) -join ', ')) -ForegroundColor DarkGray }
            Write-Host ("  " + [string]$m.Path) -ForegroundColor DarkGray
            Write-Host ''
            Write-Host ([string]$m.Body) -ForegroundColor Gray
            Write-Host ''
            return
        }
        'rm' {
            $m = & $find $arg
            if (-not $m) { Write-Host "`n• No memory named '$arg'. Try /memory list.`n" -ForegroundColor Yellow; return }
            Write-Host "`nRemove '$($m.Name)' ($($m.Scope) scope)? This deletes $($m.Path)" -ForegroundColor Yellow
            $ans = Read-GenAIPrompt -Prompt 'Delete? (y/N) '
            if ([string]$ans -notmatch '^(y|yes)$') { Write-Host "`n• Kept.`n" -ForegroundColor Cyan; return }
            if (Remove-GenAIMemory -Name $m.Name -WorkingDir $wd -Root $Root) {
                Import-GenAIMemoryStore -WorkingDir $wd -Root $Root
                Write-Host "`n• Removed '$($m.Name)'.`n" -ForegroundColor Cyan
            } else {
                Write-Host "`n• Nothing removed.`n" -ForegroundColor Yellow
            }
            return
        }
        'search' {
            if ([string]::IsNullOrWhiteSpace($arg)) { Write-Host "`n• Usage: /memory search <term>`n" -ForegroundColor Yellow; return }
            $needle = $arg.ToLower()
            $hits = @($all | Where-Object {
                ([string]$_.Name).ToLower().Contains($needle) -or
                ([string]$_.Description).ToLower().Contains($needle) -or
                ([string]$_.Body).ToLower().Contains($needle) -or
                (@($_.Triggers) -join ' ').ToLower().Contains($needle)
            })
            if ($hits.Count -eq 0) { Write-Host "`n• No memory matches '$arg'.`n" -ForegroundColor Yellow; return }
            Write-Host "`nMatches for '$arg' ($($hits.Count))" -ForegroundColor Cyan
            foreach ($m in $hits) {
                Write-Host ("  {0,-28} {1,-10} {2,-10} {3}" -f $m.Name, $m.Type, $m.Scope, $m.Source) -ForegroundColor Gray
            }
            Write-Host ''
            return
        }
        { $_ -in @('promote', 'demote') } {
            $m = & $find $arg
            if (-not $m) { Write-Host "`n• No memory named '$arg'. Try /memory list.`n" -ForegroundColor Yellow; return }
            $target = if ($verb -eq 'promote') { 'global' } else { 'workspace' }
            if ([string]$m.Scope -eq $target) { Write-Host "`n• '$($m.Name)' is already in the $target scope.`n" -ForegroundColor Yellow; return }
            $copy = @{
                Name = $m.Name; Description = $m.Description; Type = $m.Type; Triggers = @($m.Triggers)
                Source = $m.Source; Created = $m.Created; Updated = (Get-Date).ToString('s'); Body = $m.Body
            }
            Save-GenAIMemory -Memory $copy -Scope $target -WorkingDir $wd -Root $Root | Out-Null
            Remove-Item -LiteralPath ([string]$m.Path) -Force -ErrorAction SilentlyContinue
            Import-GenAIMemoryStore -WorkingDir $wd -Root $Root
            Write-Host "`n• Moved '$($m.Name)' to the $target scope.`n" -ForegroundColor Cyan
            return
        }
        default {
            Write-Host "`n• Usage: /memory [list|show <name>|rm <name>|search <term>|promote <name>|demote <name>]`n" -ForegroundColor Yellow
            return
        }
    }
}

Register-GenAISlashCommand -Name "memory" -Description "List/curate remembered facts (/memory [list|show|rm|search|promote])" -Type "Action" -Action {
    param($CommandInput)
    Set-GenAIMemory -CommandInput $CommandInput
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Memory.Tests.ps1 -Output Detailed"`
Expected: PASS, 8 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Public/Set-GenAIMemory.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Public/Set-GenAIMemory.ps1 tests/Public.Memory.Tests.ps1
git commit -m "feat(memory): /memory list|show|rm|search|promote with visible provenance"
```

---

### Task 11: `/context` shows the standing prompt as its own line

**Files:**
- Modify: `Private/Get-GenAIContextMeter.ps1`, `Public/Set-GenAIContext.ps1:24-31`
- Test: `tests/Private.ContextMeter.Tests.ps1` (append; create if absent)

**Interfaces:**
- Consumes: `Get-GenAISystemPrompt`.
- Produces: `Get-GenAIContextMeter -Messages <object[]> [-Budget <int>] [-StandingPrompt <string>] -> @{ Messages; Tokens; Budget; Percent; StandingTokens; TotalTokens }`. The three existing keys keep their exact current meaning so existing tests and callers are unaffected.

**Why (Decision 2):** the meter counts only conversation messages against the 12000 history-trim budget, so a 16000-char `POWERGENAI.md` plus a role plus the memory index are invisible in a display labelled "Context window". Standing context is never trimmed, so it must be reported *beside* the history number, not folded into it.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.ContextMeter.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIContextMeter standing-prompt accounting' {
    It 'keeps the existing history-only keys unchanged' {
        InModuleScope PowerGenAI {
            $m = Get-GenAIContextMeter -Messages @(@{ content = ('x' * 400) }) -Budget 1000
            $m.Messages | Should -Be 1
            $m.Tokens   | Should -Be 104
            $m.Budget   | Should -Be 1000
            $m.Percent  | Should -Be 10
        }
    }
    It 'reports standing-prompt tokens separately from history tokens' {
        InModuleScope PowerGenAI {
            $m = Get-GenAIContextMeter -Messages @(@{ content = ('x' * 400) }) -Budget 1000 -StandingPrompt ('y' * 800)
            $m.Tokens         | Should -Be 104
            $m.StandingTokens | Should -Be 200
            $m.TotalTokens    | Should -Be 304
        }
    }
    It 'reports zero standing tokens when no standing prompt is passed' {
        InModuleScope PowerGenAI {
            $m = Get-GenAIContextMeter -Messages @() -Budget 1000
            $m.StandingTokens | Should -Be 0
            $m.TotalTokens    | Should -Be 0
        }
    }
    It 'counts the memory index in the standing figure via Get-GenAISystemPrompt' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = ''
            $script:genAIActiveRole = $null
            $script:GenAIMemoryIndex = ('m' * 4000)
            $m = Get-GenAIContextMeter -Messages @() -Budget 12000 -StandingPrompt (Get-GenAISystemPrompt)
            $m.StandingTokens | Should -BeGreaterThan 900
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ContextMeter.Tests.ps1 -Output Detailed"`
Expected: the standing-prompt tests FAIL — `StandingTokens` is absent (`$null`).

- [ ] **Step 3: Modify `Get-GenAIContextMeter`**

Add the parameter and the two new keys. Replace the `param` block and the return statement:

```powershell
    [CmdletBinding()]
    param(
        [object[]]$Messages = @(),
        [int]$Budget = 12000,
        [string]$StandingPrompt = ''
    )

    $est = { param($m) [Math]::Ceiling((([string]$m.content).Length) / 4.0) + 4 }
    $tokens = 0
    foreach ($m in @($Messages)) { $tokens += (& $est $m) }
    $tokens = [int]$tokens
    $pct = if ($Budget -gt 0) { [Math]::Min(100, [int][Math]::Round(100.0 * $tokens / $Budget)) } else { 0 }
    # Standing context (POWERGENAI.md + memory index + role) is NEVER trimmed, so it is reported
    # beside the history figure rather than folded into it - the 12000 budget is the history-trim
    # budget specifically. Same 4-chars-per-token approximation, no per-message overhead.
    $standing = if ([string]::IsNullOrEmpty($StandingPrompt)) { 0 } else { [int][Math]::Ceiling($StandingPrompt.Length / 4.0) }
    return @{
        Messages = @($Messages).Count; Tokens = $tokens; Budget = [int]$Budget; Percent = $pct
        StandingTokens = $standing; TotalTokens = ($tokens + $standing)
    }
```

Update `.DESCRIPTION` to document `StandingTokens`/`TotalTokens`.

- [ ] **Step 4: Modify the `/context` display**

In `Public/Set-GenAIContext.ps1`, replace the meter block (currently lines 24-31) with:

```powershell
        $standing = Get-GenAISystemPrompt
        $m = Get-GenAIContextMeter -Messages @($script:genAIChatHistory) -Budget 12000 -StandingPrompt $standing
        $barWidth = 20
        $filled = [Math]::Min($barWidth, [int][Math]::Round($barWidth * $m.Percent / 100.0))
        $bar = ('#' * $filled) + ('-' * ($barWidth - $filled))
        $color = if ($m.Percent -ge 90) { 'Yellow' } else { 'Cyan' }
        Write-Host "`nContext window" -ForegroundColor Cyan
        Write-Host ("  [{0}] {1}%" -f $bar, $m.Percent) -ForegroundColor $color
        Write-Host ("  history:  ~{0} / {1} tokens across {2} message(s)" -f $m.Tokens, $m.Budget, $m.Messages) -ForegroundColor Gray
        Write-Host ("  standing: ~{0} tokens (POWERGENAI.md + memory index + role; never trimmed)" -f $m.StandingTokens) -ForegroundColor Gray
        Write-Host ("  total:    ~{0} tokens`n" -f $m.TotalTokens) -ForegroundColor Gray
        return
```

- [ ] **Step 5: Run the tests and the full suite**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.ContextMeter.Tests.ps1 -Output Detailed"`
Expected: PASS, 4 tests.
Run: `pwsh -NoProfile -File ./build.ps1 -Task Test`
Expected: every existing `/context` and meter test still passes (the three original keys are unchanged); only the two docs guards remain red.

- [ ] **Step 6: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAIContextMeter.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Public/Set-GenAIContext.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Get-GenAIContextMeter.ps1 Public/Set-GenAIContext.ps1 tests/Private.ContextMeter.Tests.ps1
git commit -m "feat(context): report standing-prompt tokens beside history in /context"
```

---

### Task 12: Docs — README, `/help` category, CLAUDE.md (closes both drift guards)

**Files:**
- Modify: `README.md`, `Private/Get-GenAIHelpCategories.ps1:18`, `CLAUDE.md`
- Test: `tests/Docs.ReadmeCoverage.Tests.ps1` and `tests/Docs.HelpCoverage.Tests.ps1` (existing guards — no new test files)

**Interfaces:** none (documentation only).

- [ ] **Step 1: Run the guards to see them fail**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Docs.ReadmeCoverage.Tests.ps1,./tests/Docs.HelpCoverage.Tests.ps1 -Output Detailed"`
Expected: FAIL — both name `remember` and `memory` as missing.

- [ ] **Step 2: Add the commands to the help taxonomy**

In `Private/Get-GenAIHelpCategories.ps1`, replace the `SESSIONS & CONTEXT` line with:

```powershell
        @{ Title = 'SESSIONS & CONTEXT';       Blurb = 'workspaces, persona role, standing context, memory, attachments'; Commands = @('session','role','context','remember','memory','attach','init') }
```

- [ ] **Step 3: Add the README entries**

In `README.md`, under **Personas & context**, add these two rows to the command table:

```markdown
| `/remember [--global\|--workspace] [--type <t>] <fact>` | Record a durable fact in the markdown memory store |
| `/memory [list\|show <name>\|rm <name>\|search <term>\|promote <name>\|demote <name>]` | List and curate remembered facts |
```

Then add this subsection after **Personas & standing context**:

```markdown
## Memory

PowerGenAI keeps a **wiki-style markdown memory**: one fact per file, human-readable and
human-editable, living beside Sessions under the app-data dir
(`%APPDATA%\PowerGenAI\Memory\` on Windows, `~/.config/PowerGenAI/Memory/` elsewhere).

- **`/remember <fact>`** writes a fact. `--type user|project|feedback|reference` sets its kind;
  scope follows the type — `user` and `feedback` facts go to the **global** store (they follow you
  between projects), `project` and `reference` facts to the **current workspace** — and
  `--global`/`--workspace` overrides that.
- **`/memory`** lists every fact with its type, scope, and **source** (`human` for anything you
  wrote, `distilled` for a model-proposed fact you approved). `show`, `search`, `rm` (confirms),
  and `promote`/`demote` (move between scopes) round it out.
- A generated **index** of names and summaries rides into the standing prompt on every turn, capped
  at 8000 characters. `/context` reports what the standing prompt costs, separately from history.
- Each file's `triggers:` line is a comma-separated keyword list used for relevance recall.
```

Add to the **Highlights** list:

```markdown
- **Markdown memory** — `/remember` a fact and it persists as an editable markdown file (global or
  per-workspace); an index of what you've told it rides into every prompt, and `/memory` curates it.
```

- [ ] **Step 4: Update CLAUDE.md's architecture notes**

In the `Private/` bullet list, append:

```markdown
  Memory (wiki-style markdown facts): `Get-GenAIMemoryPath` + `Resolve-GenAIMemoryScope` (store dirs
  + type-driven scope: user/feedback->global, project/reference->workspace) +
  `ConvertFrom-GenAIMemoryFile`/`ConvertTo-GenAIMemoryFile` (frontmatter+body parse/render, validated
  `type` and `source`) + `Save-GenAIMemory`/`Import-GenAIMemory`/`Get-GenAIMemoryList`/
  `Remove-GenAIMemory` (store IO) + `Format-GenAIMemoryIndex` (the 8000-char capped index) +
  `Import-GenAIMemoryStore` (parses once into `$script:GenAIMemory`/`$script:GenAIMemoryIndex` at
  module load; every write path re-runs it to invalidate). The index is the THIRD part of
  `Get-GenAISystemPrompt` (project context -> memory -> role). Every memory carries
  `source: human|distilled`; `/remember` only ever writes `human`.
```

And to the `Public/` list:

```markdown
- Memory: `/remember` (New-GenAIMemory) writes one human-authored fact; `/memory` (Set-GenAIMemory)
  lists/shows/searches/removes/promotes them, surfacing `source` so distilled facts stay visibly
  distinct. Data lives under the app-data root (`Memory\global\`, `Memory\workspaces\<safe>\`), not
  in the repo. Spec: `docs/superpowers/specs/2026-07-25-memory-store-design.md`.
```

- [ ] **Step 5: Run the guards and the full suite**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Docs.ReadmeCoverage.Tests.ps1,./tests/Docs.HelpCoverage.Tests.ps1 -Output Detailed"`
Expected: PASS.
Run: `pwsh -NoProfile -File ./build.ps1 -Task CI`
Expected: fully green — lint 0 errors, whole suite passing.

- [ ] **Step 6: Commit**

```bash
git add README.md CLAUDE.md Private/Get-GenAIHelpCategories.ps1
git commit -m "docs(memory): README + /help category + CLAUDE.md for /remember and /memory"
```

---

## Definition of done (Sub-project A)

- `pwsh -NoProfile -File ./build.ps1 -Task CI` is green (lint 0 errors, whole suite passing).
- `/remember <fact>` writes a readable markdown file to the right scope by type; `/memory` lists it with its source; `/memory rm` confirms before deleting.
- The memory index appears in `Get-GenAISystemPrompt` output and is capped at 8000 chars.
- `/context` shows history tokens and standing-prompt tokens as separate lines.
- The store is read from disk at module load and after writes — **not** once per turn.
- No AI call and no `distilled` memory can be produced by any code in this sub-project.

## Not in this sub-project

- **Relevance recall** (lexical scorer, top-K body injection, `Recalled:` notice, `/recall`, `[[wikilink]]` resolution) — Sub-project B.
- **Gated distillation** (fast-model extraction, per-item confirm, `Logs\memory-audit.jsonl`, `source: distilled` writes) — Sub-project C.
- **Git history for the memory dir, staleness nudges** — Sub-project D.
