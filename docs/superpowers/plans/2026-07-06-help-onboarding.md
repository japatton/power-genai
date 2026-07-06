# Categorized /help + First-Run Onboarding Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Group `/help` by capability and add a first-run static capability overview (replayable via `/welcome`).

**Architecture:** A central ordered taxonomy (`Get-GenAIHelpCategories`) feeds two pure formatters (`Format-GenAIHelpText`, `Format-GenAIWelcomeText`) that emit `@{ Text; Color }` rows; a thin `Write-GenAIHelpRows` renders them (TUI buffer with theme roles, else plain text). First-run is gated by a `.welcomed` marker. Read-only — no execution/AI/gates beyond the marker write.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** New files UTF-8 and **pure ASCII** — non-ASCII glyphs via `[char]0xNNNN` only (a literal non-ASCII byte without a BOM trips `PSUseBOMForUnicodeEncodedFile`); verify 0 non-ASCII bytes in each new file.
- **No execution, no AI calls, no new gates.** Read-only presentation of the command registry + one `.welcomed` marker file write. The `/task` pipeline, `/apply`, verify gates, providers, and store are untouched.
- **Formatters are pure** (`@{ Text; Color }` rows, `Color` = a theme ROLE name like `header-title`/`text`/`heading`/`notice-dim`/`notice-info`); the loop/startup/command wiring is the CI-untested render layer per CLAUDE.md.
- **Preserve existing `/help` conventions:** skip `Deprecated` commands; a `[AI]` tag for `Type -eq 'Prompt'`, else `[cmd]`; the `/help ? · /exit /quit · !<cmd>` header line stays.
- `/help`, `/exit`, `/quit`, `!` are inline-handled (NOT registry commands) — not categorized. Only the new `/welcome` registration is categorized.
- **Coverage guard:** every `Register-GenAISlashCommand -Name` under `Public/` must appear in a `Get-GenAIHelpCategories` category.
- **Keep the README current** (CLAUDE.md rule): `/welcome` + `POWERGENAI_NO_WELCOME` documented in the same branch (Task 7).
- Subagent task commits omit the Co-Authored-By trailer.

---

## File Structure

- **Create** `Private/Get-GenAIHelpCategories.ps1` — the ordered taxonomy (data).
- **Create** `Private/Format-GenAIHelpText.ps1` — pure: taxonomy + registry → grouped rows.
- **Create** `Private/Format-GenAIWelcomeText.ps1` — pure: taxonomy → condensed overview rows.
- **Create** `Private/GenAIWelcomeMarker.ps1` — `Get-GenAIWelcomeMarkerPath` / `Test-GenAIFirstRun` / `Set-GenAIWelcomeMarker`.
- **Create** `Private/Write-GenAIHelpRows.ps1` — thin sink: render rows to the TUI buffer or plain text.
- **Create** `Public/Show-GenAIWelcome.ps1` — the `/welcome` command.
- **Modify** `Private/Invoke-GenAITuiLoop.ps1` — replace the flat `/help` dump; add the first-run overview.
- **Create tests** `tests/Private.HelpText.Tests.ps1` (taxonomy + both formatters), `tests/Private.WelcomeMarker.Tests.ps1` (marker), `tests/Public.Welcome.Tests.ps1` (command), `tests/Docs.HelpCoverage.Tests.ps1` (coverage guard).
- **Modify** `CLAUDE.md`, `README.md` (Task 7).

---

## Task 1: Taxonomy + coverage guard

**Files:** Create `Private/Get-GenAIHelpCategories.ps1`, `tests/Private.HelpText.Tests.ps1`, `tests/Docs.HelpCoverage.Tests.ps1`.

**Interfaces:**
- Produces: `Get-GenAIHelpCategories` → an ordered array of `@{ Title:[string]; Blurb:[string]; Commands:@([string]) }`.

- [ ] **Step 1: Write the failing tests** — create `tests/Private.HelpText.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIHelpCategories' {
    It 'returns ordered categories each with Title, Blurb, and Commands' {
        InModuleScope PowerGenAI {
            $cats = @(Get-GenAIHelpCategories)
            $cats.Count | Should -BeGreaterThan 5
            foreach ($c in $cats) {
                [string]$c.Title | Should -Not -BeNullOrEmpty
                [string]$c.Blurb | Should -Not -BeNullOrEmpty
                @($c.Commands).Count | Should -BeGreaterThan 0
            }
            # ordered + representative membership
            $cats[0].Title | Should -Be 'CHAT & REPLIES'
            (@($cats | Where-Object { $_.Commands -contains 'task' })).Count | Should -Be 1
            (@($cats | Where-Object { $_.Commands -contains 'welcome' })).Count | Should -Be 1
        }
    }
}
```

And create `tests/Docs.HelpCoverage.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:repoRoot = Split-Path $PSScriptRoot -Parent
}
Describe '/help categorization stays in sync with the code' {
    # Drift guard: every Public slash command must be in a Get-GenAIHelpCategories category (mirrors
    # Docs.ReadmeCoverage). See the "Keep the README current" note in CLAUDE.md.
    It 'assigns every Public slash command to a help category' {
        $pattern = "Register-GenAISlashCommand\s+-Name\s+['`"]([a-z0-9-]+)['`"]"
        $names = Get-ChildItem (Join-Path $script:repoRoot 'Public') -Filter '*.ps1' |
            ForEach-Object { [regex]::Matches((Get-Content $_.FullName -Raw), $pattern) } |
            ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
        $names.Count | Should -BeGreaterThan 30
        $categorized = InModuleScope PowerGenAI { @(Get-GenAIHelpCategories | ForEach-Object { $_.Commands }) }
        $missing = @($names | Where-Object { $_ -notin $categorized })
        $missing | Should -BeNullOrEmpty -Because "add these to a Get-GenAIHelpCategories category: $($missing -join ', ')"
    }
}
```

- [ ] **Step 2: Run them, verify they fail**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.HelpText.Tests.ps1,./tests/Docs.HelpCoverage.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Get-GenAIHelpCategories` not recognized.

- [ ] **Step 3: Implement** — create `Private/Get-GenAIHelpCategories.ps1`:

```powershell
function Get-GenAIHelpCategories {
    <#
    .SYNOPSIS
        The ordered /help taxonomy: capability groups and their command names (data, not logic).
    .DESCRIPTION
        Single source of grouping + presentation order for /help and the /welcome overview. Each entry is
        @{ Title; Blurb; Commands }. A Docs.HelpCoverage test asserts every Public slash command is listed
        here; commands not listed fall into an "Other" group at render time. Pure.
    .EXAMPLE
        $cats = Get-GenAIHelpCategories
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param()
    return @(
        @{ Title = 'CHAT & REPLIES';          Blurb = 'stream, retry, compact, export the conversation';        Commands = @('stream','retry','rewind','compact','tokens','copy','export','clear','usage','cost') }
        @{ Title = 'SESSIONS & CONTEXT';       Blurb = 'workspaces, persona role, standing context, attachments'; Commands = @('session','role','context','attach','init') }
        @{ Title = 'MODELS & PROVIDERS';       Blurb = 'switch model / AI backend';                              Commands = @('model','models','provider') }
        @{ Title = 'GIT, CHECKPOINTS & CODE';  Blurb = 'version control + AI code edits, human-gated';           Commands = @('git','checkpoint','apply') }
        @{ Title = 'TASKS (ORCHESTRATOR)';     Blurb = 'plan -> run -> verify a dev task';                       Commands = @('task') }
        @{ Title = 'HOST TRIAGE';              Blurb = 'read-only host analysis (secrets redacted)';             Commands = @('triage-processes','triage-services','triage-connections','triage-persistence','triage-tasks','triage-events','sysinfo','explain-error','summarize-log','vet-command') }
        @{ Title = 'UTILITIES';                Blurb = 'man pages, native run, files, screenshot, research';     Commands = @('man','run','ping','analyze-pdfs','getfilecontent','screenshot','review','research','doctor') }
        @{ Title = 'LOOK & FEEL';              Blurb = 'color theme, vim keybindings';                           Commands = @('theme','vimode') }
        @{ Title = 'EXTENDING & SKILLS';       Blurb = 'skills, build a new command, reload';                    Commands = @('skills','code-review','commit-msg','readme','buildfeature','reload') }
        @{ Title = 'HELP & ONBOARDING';        Blurb = 'this overview';                                          Commands = @('welcome') }
    )
}
```

- [ ] **Step 4: Run them, verify they pass**

Run the Step 2 command. Both files PASS. If `Docs.HelpCoverage` reports a missing command, add it to the correct category above (it names the misses). Note: `code-review`/`commit-msg`/`readme` are SKILL registrations (not `Public/`), so the coverage scan does not require them — they are listed for nice display only.

- [ ] **Step 5: Commit**

```bash
git add Private/Get-GenAIHelpCategories.ps1 tests/Private.HelpText.Tests.ps1 tests/Docs.HelpCoverage.Tests.ps1
git commit -m "feat(help): Get-GenAIHelpCategories taxonomy + /help coverage guard"
```

---

## Task 2: `Format-GenAIHelpText` — grouped /help renderer

**Files:** Create `Private/Format-GenAIHelpText.ps1`. Test: append to `tests/Private.HelpText.Tests.ps1`.

**Interfaces:**
- Consumes: Task 1's taxonomy; the live registry `$script:GenAISlashCommands` (`name -> @{ Description; Type; Deprecated }`).
- Produces: `Format-GenAIHelpText -Categories <taxonomy> -Registry <hashtable>` → `@([{ Text; Color }])`.

- [ ] **Step 1: Write the failing test** — append to `tests/Private.HelpText.Tests.ps1`:

```powershell
Describe 'Format-GenAIHelpText' {
    It 'groups registry commands under category headings, skips Deprecated, tags AI vs cmd, and buckets unknowns into Other' {
        InModuleScope PowerGenAI {
            $cats = @(
                @{ Title = 'GROUP A'; Blurb = 'a'; Commands = @('alpha','gone') }
                @{ Title = 'GROUP B'; Blurb = 'b'; Commands = @('beta') }
            )
            $reg = @{
                alpha = @{ Description = 'the alpha'; Type = 'Action'; Deprecated = $false }
                beta  = @{ Description = 'the beta';  Type = 'Prompt'; Deprecated = $false }
                gone  = @{ Description = 'x';          Type = 'Action'; Deprecated = $true }
                stray = @{ Description = 'uncategorized'; Type = 'Action'; Deprecated = $false }
            }
            $rows = @(Format-GenAIHelpText -Categories $cats -Registry $reg)
            $joined = ($rows.Text -join "`n")
            $joined | Should -Match 'GROUP A'
            $joined | Should -Match '/alpha .* the alpha .*\[cmd\]'
            $joined | Should -Match '/beta .* the beta .*\[AI\]'
            $joined | Should -Not -Match '/gone'            # Deprecated skipped
            $joined | Should -Match 'OTHER'                  # stray bucketed
            $joined | Should -Match '/stray .* uncategorized'
            ($rows | Where-Object { $_.Text -match 'GROUP A' }).Color | Should -Be 'header-title'
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.HelpText.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Format-GenAIHelpText` not recognized.

- [ ] **Step 3: Implement** — create `Private/Format-GenAIHelpText.ps1`:

```powershell
function Format-GenAIHelpText {
    <#
    .SYNOPSIS
        Renders the command registry grouped by the /help taxonomy into role-tagged rows (pure).
    .DESCRIPTION
        For each category in order, emits a 'header-title' heading then a 'text' line per command present
        in the registry (skipping Deprecated), tagged [AI] for Type 'Prompt' else [cmd]. Registry commands
        not in any category (built-in/user skills, new commands) go under a trailing 'OTHER' heading. Pure.
    .PARAMETER Categories
        The taxonomy from Get-GenAIHelpCategories.
    .PARAMETER Registry
        The live command registry ($script:GenAISlashCommands): name -> @{ Description; Type; Deprecated }.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure. Returns @([{ Text; Color }]).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Categories, [Parameter(Mandatory = $true)]$Registry)

    $rows = [System.Collections.Generic.List[hashtable]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    $lineFor = {
        param([string]$name)
        $info = $Registry[$name]
        $tag = if ([string]$info.Type -eq 'Prompt') { '[AI]' } else { '[cmd]' }
        @{ Text = ('  /' + $name.PadRight(16) + ' ' + [string]$info.Description + ' ' + $tag); Color = 'text' }
    }
    foreach ($cat in @($Categories)) {
        $present = @(@($cat.Commands) | Where-Object { $Registry.ContainsKey($_) -and -not [bool]$Registry[$_].Deprecated })
        if ($present.Count -eq 0) { continue }
        $rows.Add(@{ Text = (' ' + [string]$cat.Title); Color = 'header-title' })
        foreach ($n in $present) { $rows.Add((& $lineFor $n)); [void]$seen.Add([string]$n) }
    }
    $other = @($Registry.Keys | Where-Object { -not $seen.Contains([string]$_) -and -not [bool]$Registry[$_].Deprecated } | Sort-Object)
    if ($other.Count -gt 0) {
        $rows.Add(@{ Text = ' OTHER'; Color = 'header-title' })
        foreach ($n in $other) { $rows.Add((& $lineFor $n)) }
    }
    return $rows.ToArray()
}
```

- [ ] **Step 4: Run it, verify it passes**

Run the Step 2 command. Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Private/Format-GenAIHelpText.ps1 tests/Private.HelpText.Tests.ps1
git commit -m "feat(help): Format-GenAIHelpText groups commands by category (pure)"
```

---

## Task 3: `Format-GenAIWelcomeText` — condensed overview

**Files:** Create `Private/Format-GenAIWelcomeText.ps1`. Test: append to `tests/Private.HelpText.Tests.ps1`.

**Interfaces:**
- Consumes: Task 1's taxonomy.
- Produces: `Format-GenAIWelcomeText -Categories <taxonomy>` → `@([{ Text; Color }])`.

- [ ] **Step 1: Write the failing test** — append to `tests/Private.HelpText.Tests.ps1`:

```powershell
Describe 'Format-GenAIWelcomeText' {
    It 'emits a welcome header, one line per category (Title + Blurb), and a try-this footer (no per-command dump)' {
        InModuleScope PowerGenAI {
            $cats = @(
                @{ Title = 'CHAT & REPLIES'; Blurb = 'stream, retry'; Commands = @('stream','retry') }
                @{ Title = 'TASKS';          Blurb = 'plan run verify'; Commands = @('task') }
            )
            $rows = @(Format-GenAIWelcomeText -Categories $cats)
            $joined = ($rows.Text -join "`n")
            $joined | Should -Match 'Welcome to PowerGenAI'
            $joined | Should -Match 'CHAT & REPLIES .* stream, retry'
            $joined | Should -Match 'TASKS .* plan run verify'
            $joined | Should -Match '/help for the full list'      # try-this footer
            $joined | Should -Not -Match '/stream'                  # not a per-command dump
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.HelpText.Tests.ps1 -Output Detailed"`
Expected: FAIL — `Format-GenAIWelcomeText` not recognized.

- [ ] **Step 3: Implement** — create `Private/Format-GenAIWelcomeText.ps1` (glyphs via `[char]` — pure ASCII source):

```powershell
function Format-GenAIWelcomeText {
    <#
    .SYNOPSIS
        Renders the condensed first-run capability overview from the /help taxonomy (pure).
    .DESCRIPTION
        A short welcome header, one bullet per category (Title + Blurb - NOT a per-command dump), and a
        'try this' footer. Drives the first-run overview and the /welcome command. Pure.
    .PARAMETER Categories
        The taxonomy from Get-GenAIHelpCategories.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure. Returns @([{ Text; Color }]).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Categories)

    $mid = [char]0x00B7   # middle dot
    $bul = [char]0x2022   # bullet
    $rows = [System.Collections.Generic.List[hashtable]]::new()
    $rows.Add(@{ Text = ' Welcome to PowerGenAI - a Claude-Code-style CLI for api.genai.mil.'; Color = 'heading' })
    $rows.Add(@{ Text = ' What it can do:'; Color = 'notice-dim' })
    foreach ($cat in @($Categories)) {
        $rows.Add(@{ Text = ('  ' + $bul + ' ' + ([string]$cat.Title).PadRight(22) + ' ' + [string]$cat.Blurb); Color = 'text' })
    }
    $rows.Add(@{ Text = (' Try: a message to chat ' + $mid + ' /task new <name> ' + $mid + ' /git status ' + $mid + ' /help for the full list'); Color = 'notice-info' })
    return $rows.ToArray()
}
```

- [ ] **Step 4: Run it, verify it passes**; then confirm 0 non-ASCII bytes in the new file.

Run the Step 2 command → PASS. Then:
`pwsh -NoProfile -Command "([System.IO.File]::ReadAllBytes('./Private/Format-GenAIWelcomeText.ps1') | Where-Object { $_ -gt 127 }).Count"` → **0**.

- [ ] **Step 5: Commit**

```bash
git add Private/Format-GenAIWelcomeText.ps1 tests/Private.HelpText.Tests.ps1
git commit -m "feat(help): Format-GenAIWelcomeText condensed capability overview (pure)"
```

---

## Task 4: First-run marker helpers

**Files:** Create `Private/GenAIWelcomeMarker.ps1`, `tests/Private.WelcomeMarker.Tests.ps1`.

**Interfaces:**
- Produces: `Get-GenAIWelcomeMarkerPath [-Root <string>]` → path; `Test-GenAIFirstRun [-Root <string>]` → `[bool]`; `Set-GenAIWelcomeMarker [-Root <string>]` → writes the marker.

- [ ] **Step 1: Write the failing tests** — create `tests/Private.WelcomeMarker.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:origNoWelcome = $env:POWERGENAI_NO_WELCOME
}
AfterAll {
    if ($null -eq $script:origNoWelcome) { Remove-Item Env:\POWERGENAI_NO_WELCOME -ErrorAction SilentlyContinue }
    else { $env:POWERGENAI_NO_WELCOME = $script:origNoWelcome }
}
Describe 'First-run welcome marker' {
    BeforeEach {
        Remove-Item Env:\POWERGENAI_NO_WELCOME -ErrorAction SilentlyContinue
        $script:tmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('pgai-welcome-' + [guid]::NewGuid().ToString('N'))
    }
    AfterEach { Remove-Item -LiteralPath $script:tmpRoot -Recurse -Force -ErrorAction SilentlyContinue }

    It 'is first-run when the marker is absent and the env var is unset' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:tmpRoot } {
            param($Root)
            Test-GenAIFirstRun -Root $Root | Should -BeTrue
        }
    }
    It 'is not first-run after Set-GenAIWelcomeMarker writes the marker' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:tmpRoot } {
            param($Root)
            Set-GenAIWelcomeMarker -Root $Root
            (Test-Path -LiteralPath (Get-GenAIWelcomeMarkerPath -Root $Root)) | Should -BeTrue
            Test-GenAIFirstRun -Root $Root | Should -BeFalse
        }
    }
    It 'is not first-run when POWERGENAI_NO_WELCOME is set (even with no marker)' {
        InModuleScope PowerGenAI -Parameters @{ Root = $script:tmpRoot } {
            param($Root)
            $env:POWERGENAI_NO_WELCOME = '1'
            Test-GenAIFirstRun -Root $Root | Should -BeFalse
        }
    }
}
```

- [ ] **Step 2: Run them, verify they fail**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.WelcomeMarker.Tests.ps1 -Output Detailed"`
Expected: FAIL — the marker functions are not recognized.

- [ ] **Step 3: Implement** — create `Private/GenAIWelcomeMarker.ps1`:

```powershell
function Get-GenAIWelcomeMarkerPath {
    <# .SYNOPSIS Path to the first-run marker (%APPDATA%\PowerGenAI\.welcomed, or under -Root for tests). #>
    [CmdletBinding()]
    param([string]$Root)
    $base = if (-not [string]::IsNullOrWhiteSpace($Root)) { $Root } else {
        $b = $env:APPDATA
        if ([string]::IsNullOrWhiteSpace($b)) { $b = $env:USERPROFILE }
        if ([string]::IsNullOrWhiteSpace($b)) { $b = $env:TEMP }
        Join-Path $b 'PowerGenAI'
    }
    return (Join-Path $base '.welcomed')
}

function Test-GenAIFirstRun {
    <# .SYNOPSIS True on first launch: the marker is absent AND POWERGENAI_NO_WELCOME is unset. #>
    [CmdletBinding()]
    param([string]$Root)
    if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_WELCOME)) { return $false }
    return (-not (Test-Path -LiteralPath (Get-GenAIWelcomeMarkerPath -Root $Root)))
}

function Set-GenAIWelcomeMarker {
    <# .SYNOPSIS Writes the first-run marker (idempotent; creates the dir). #>
    [CmdletBinding()]
    param([string]$Root)
    $path = Get-GenAIWelcomeMarkerPath -Root $Root
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Set-Content -LiteralPath $path -Value ((Get-Date).ToUniversalTime().ToString('o')) -Encoding utf8
}
```

- [ ] **Step 4: Run them, verify they pass**

Run the Step 2 command. Expected: PASS (3 tests).

- [ ] **Step 5: Commit**

```bash
git add Private/GenAIWelcomeMarker.ps1 tests/Private.WelcomeMarker.Tests.ps1
git commit -m "feat(help): first-run .welcomed marker helpers (path/test/set)"
```

---

## Task 5: Render helper + wire `/help` and first-run

**Files:** Create `Private/Write-GenAIHelpRows.ps1`; modify `Private/Invoke-GenAITuiLoop.ps1`.

**Interfaces:**
- Consumes: `Format-GenAIHelpText`, `Format-GenAIWelcomeText`, `Get-GenAIHelpCategories`, `Test-GenAIFirstRun`, `Set-GenAIWelcomeMarker`.
- Produces: `Write-GenAIHelpRows -Rows <rows>` renders rows to the TUI buffer (or plain text).

**Note:** `Write-GenAIHelpRows` and the two loop edits are the **CI-untested render layer** (per CLAUDE.md) — no unit test; verified by suite-green + on-box. The formatters/marker they call are already tested (Tasks 1-4).

- [ ] **Step 1: Create `Private/Write-GenAIHelpRows.ps1`:**

```powershell
function Write-GenAIHelpRows {
    <#
    .SYNOPSIS
        Renders help/welcome rows to the live surface: the TUI buffer (theme roles) or plain text.
    .DESCRIPTION
        When the TUI state exists, each row is appended via Add-GenAITuiLine with its theme-role Color;
        otherwise (no TUI - headless/tests) it prints as plain text. The thin sink for the categorized
        /help, the first-run overview, and /welcome. CI-untested render layer.
    .PARAMETER Rows
        Rows @([{ Text; Color }]) from Format-GenAIHelpText / Format-GenAIWelcomeText.
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Rows)
    foreach ($ln in @($Rows)) {
        if ($script:genAITuiState) {
            Add-GenAITuiLine -State $script:genAITuiState -Text ([string]$ln.Text) -Color ([string]$ln.Color)
        } else {
            Write-Host -Object ([string]$ln.Text)
        }
    }
}
```

- [ ] **Step 2: Replace the flat `/help` dump** — in `Private/Invoke-GenAITuiLoop.ps1`, find the `if ($cmdName -eq 'help')` block (currently the two header `Add-GenAITuiLine`s followed by a `foreach ($key in ($script:GenAISlashCommands.Keys | Sort-Object)) { ... }`). Keep the two header lines; replace the `foreach` loop with:

```powershell
                            if ($cmdName -eq 'help') {
                                Add-GenAITuiLine -State $state -Text 'Commands (Tab completes):' -Color 'notice-warn'
                                Add-GenAITuiLine -State $state -Text '  /help ?   /exit /quit   !<cmd> native' -Color 'text'
                                Write-GenAIHelpRows -Rows (Format-GenAIHelpText -Categories (Get-GenAIHelpCategories) -Registry $script:GenAISlashCommands)
                            }
```

- [ ] **Step 3: Add the first-run overview** — in `Private/Invoke-GenAITuiLoop.ps1`, find the startup line `Add-GenAITuiLine -State $state -Text 'Welcome. Type a message, /help for commands.' -Color 'notice-dim'` (after `$script:genAITuiState = $state`). Immediately AFTER it, add:

```powershell
    if (Test-GenAIFirstRun) {
        Write-GenAIHelpRows -Rows (Format-GenAIWelcomeText -Categories (Get-GenAIHelpCategories))
        Set-GenAIWelcomeMarker
    }
```

(`$script:genAITuiState` is already assigned above this point, so `Write-GenAIHelpRows` appends to the buffer.)

- [ ] **Step 4: Verify no regression + syntax**

The full suite runs in Task 7. Now confirm the module still imports and parses cleanly:
`pwsh -NoProfile -Command "Import-Module ./PowerGenAI.psd1 -Force; 'import ok'"` → prints `import ok`.
`pwsh -NoProfile -Command "([System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path ./Private/Write-GenAIHelpRows.ps1), [ref]$null, [ref]$null)) | Out-Null; 'parse ok'"` → `parse ok`.

- [ ] **Step 5: Commit**

```bash
git add Private/Write-GenAIHelpRows.ps1 Private/Invoke-GenAITuiLoop.ps1
git commit -m "feat(help): categorized /help + first-run overview wiring"
```

---

## Task 6: `/welcome` command

**Files:** Create `Public/Show-GenAIWelcome.ps1`, `tests/Public.Welcome.Tests.ps1`.

**Interfaces:**
- Consumes: `Format-GenAIWelcomeText`, `Get-GenAIHelpCategories`, `Write-GenAIHelpRows`.
- Produces: registered `/welcome` command.

- [ ] **Step 1: Write the failing test** — create `tests/Public.Welcome.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe '/welcome command' {
    It 'is registered' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('welcome') | Should -BeTrue }
    }
    It 'renders the capability overview' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = $null            # force the plain-text (Write-Host) branch
            $script:shown = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $script:shown.Add([string]$Object) }
            Show-GenAIWelcome -CommandInput ''
            ($script:shown -join "`n") | Should -Match 'Welcome to PowerGenAI'
            ($script:shown -join "`n") | Should -Match '/help for the full list'
        }
    }
}
```

- [ ] **Step 2: Run it, verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Welcome.Tests.ps1 -Output Detailed"`
Expected: FAIL — `welcome` not registered / `Show-GenAIWelcome` not recognized.

- [ ] **Step 3: Implement** — create `Public/Show-GenAIWelcome.ps1`:

```powershell
function Show-GenAIWelcome {
    <#
    .SYNOPSIS
        Prints the capability overview (the /welcome command; also shown once on first run).
    .DESCRIPTION
        Renders Format-GenAIWelcomeText via Write-GenAIHelpRows. Read-only; no execution.
    .PARAMETER CommandInput
        Ignored (present for the slash-command signature).
    .EXAMPLE
        /welcome
    .NOTES
        PowerShell 7.6+. Registered as /welcome.
    #>
    [CmdletBinding()]
    param([string]$CommandInput)
    Write-GenAIHelpRows -Rows (Format-GenAIWelcomeText -Categories (Get-GenAIHelpCategories))
}

Register-GenAISlashCommand -Name 'welcome' -Description 'Show the capability overview (first-run intro)' -Type 'Action' -Action {
    param($CommandInput)
    Show-GenAIWelcome -CommandInput $CommandInput
}
```

- [ ] **Step 4: Run it, verify it passes**

Run the Step 2 command → PASS. Then run the coverage guard to confirm `/welcome` is categorized:
`pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Docs.HelpCoverage.Tests.ps1 -Output Detailed"` → PASS (`welcome` is in the HELP & ONBOARDING category from Task 1).

- [ ] **Step 5: Commit**

```bash
git add Public/Show-GenAIWelcome.ps1 tests/Public.Welcome.Tests.ps1
git commit -m "feat(help): /welcome command replays the capability overview"
```

---

## Task 7: Docs + full verification

**Files:** Modify `CLAUDE.md`, `README.md`.

- [ ] **Step 1: CLAUDE.md** — in the Claude-Code-parity / commands bullet (near `/init`/`/doctor`), add one concise sentence: `/help` is grouped by capability via `Get-GenAIHelpCategories` + `Format-GenAIHelpText`; `/welcome` (and a first-run `.welcomed` overview, `POWERGENAI_NO_WELCOME` opt-out) shows a condensed capability intro via `Format-GenAIWelcomeText`. Match the file's dense style.

- [ ] **Step 2: README.md** — (a) add a `/welcome` row to the command reference (e.g. under **Session & UI**: `| `/welcome` | Show the capability overview (first-run intro) |`); (b) add `POWERGENAI_CLAUDE_MODEL`-style row to the config table: `| `POWERGENAI_NO_WELCOME` | Skip the first-run capability overview |`; (c) one line noting `/help` is now grouped by capability. The README coverage guard requires the new `/welcome` to be documented — (a) satisfies it.

- [ ] **Step 3: Full Pester suite**

Run `./build.ps1 -Task Test`. Expected: 0 failed; count = prior total + the new tests (Task 1: 2, Task 2: 1, Task 3: 1, Task 4: 3, Task 6: 2 = ~9).

- [ ] **Step 4: Lint**

Run `./build.ps1 -Task Lint`. Expected: **0 Error-severity**. If a new file trips `PSUseBOMForUnicodeEncodedFile`, a literal non-ASCII char leaked in — replace it with `[char]0xNNNN`.

- [ ] **Step 5: Commit**

```bash
git add CLAUDE.md README.md
git commit -m "docs: categorized /help + /welcome onboarding (POWERGENAI_NO_WELCOME)"
```

---

## Self-Review (author checklist — completed)

**Spec coverage:** taxonomy (Task 1) → spec §Architecture/central map; `Format-GenAIHelpText` grouped + Other bucket + Deprecated/tag preserved (Task 2) → §Components/§"looks like"; `Format-GenAIWelcomeText` condensed (Task 3) → §Components; marker + `POWERGENAI_NO_WELCOME` (Task 4) → §First-run trigger; render helper + `/help`/first-run wiring keeping the header line (Task 5) → §Changed/§Wiring; `/welcome` (Task 6) → §New command; coverage guard (Task 1) → §Coverage test; docs (Task 7) → §CLAUDE.md rule. `/help`/`/exit`/`/quit` stay in the header line (Task 5 Step 2 keeps them). No gaps.

**Placeholder scan:** none — every code/test step is complete with exact content. The Task 5 "find the block" instructions cite the exact current code to anchor on (the `foreach ($key ...)` dump and the `'Welcome. Type a message…'` line), not vague locations.

**Type consistency:** rows are `@{ Text; Color }` (Color = role name) produced by both formatters (Tasks 2-3) and consumed by `Write-GenAIHelpRows` (Task 5) identically. The taxonomy shape `@{ Title; Blurb; Commands }` is produced in Task 1 and consumed by Tasks 2/3/coverage. `Get-GenAIWelcomeMarkerPath`/`Test-GenAIFirstRun`/`Set-GenAIWelcomeMarker -Root` signatures match their callers (Task 5) and tests (Task 4). Registry shape `@{ Description; Type; Deprecated }` matches `Register-GenAISlashCommand`.
