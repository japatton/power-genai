# Themeable Colors (Semantic Roles + Truecolor Themes) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. **Dispatch every subagent with model: opus (Opus 4.8).**

**Goal:** Make the PowerGenAI UI fully themeable — colorizers emit semantic role tokens, a theme maps role→RGB, the TUI renders truecolor with RGB→nearest-16 degradation, and users can pick built-in or `%APPDATA%` theme files via `/theme`.

**Architecture:** Pure theme core (a canonical-16 table + nearest-16 quantizer, a theme registry, a resolver that merges over the default theme, and a `token→SGR` color-map builder) underneath a thin wiring layer: the colorizers return roles, `Get-GenAITuiFrame` resolves colors via `$State.ColorMap` (falling back to the default-theme map), and `/theme`/`$POWERGENAI_THEME` switch the active theme. The default theme reproduces today's exact 4-bit escapes.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer. Spec: `docs/superpowers/specs/2026-06-18-themeable-colors-design.md`.

## Global Constraints

- **PowerShell 7.6+ only.** Pure helpers: no network, no host I/O (except `Import-GenAITheme` which reads the themes dir).
- **Role vocabulary (the only legal role tokens):** `text heading code fence bold glyph-ok glyph-warn glyph-err table-border table-header header-title header-meta separator status input user-echo notice-info notice-warn notice-error notice-dim`.
- **Default theme must reproduce today's exact 4-bit SGR codes.** Canonical color→SGR: Black=30 DarkBlue=34 DarkGreen=32 DarkCyan=36 DarkRed=31 DarkMagenta=35 DarkYellow=33 Gray=37 DarkGray=90 Blue=94 Green=92 Cyan=96 Red=91 Magenta=95 Yellow=93 White=97.
- **Color-map values are SGR strings** (the part between `ESC[` and `m`), e.g. `"96"` or `"38;2;143;188;187"`.
- **Canonical-RGB→4-bit rule:** in `Get-GenAIThemeColorMap`, a role whose RGB exactly equals a canonical ConsoleColor RGB emits that color's 4-bit code even in truecolor mode.
- **Backward compatibility (hard):** the default colormap includes BOTH role tokens AND the 16 literal ConsoleColor names; `Get-GenAITuiFrame` falls back to the default map when `$State.ColorMap` is absent, so existing tests stay green.
- **Tests:** Pester 5, `InModuleScope PowerGenAI`, no network/host. One file: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed"`. Full suite: `pwsh -NoProfile -File ./build.ps1 -Task Test`.
- **Lint:** `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./<path> -Settings ./PSScriptAnalyzerSettings.psd1"` — 0 Errors.
- **Commit cadence:** one commit per task; messages end with `Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>`.
- **Canonical 16-color RGB (used by the quantizer and the default theme):** Black 0,0,0 · DarkBlue 0,0,128 · DarkGreen 0,128,0 · DarkCyan 0,128,128 · DarkRed 128,0,0 · DarkMagenta 128,0,128 · DarkYellow 128,128,0 · Gray 192,192,192 · DarkGray 128,128,128 · Blue 0,0,255 · Green 0,255,0 · Cyan 0,255,255 · Red 255,0,0 · Magenta 255,0,255 · Yellow 255,255,0 · White 255,255,255.

---

### Task 1: `Get-GenAIConsoleColorTable` + `ConvertTo-GenAINearest16`

**Files:**
- Create: `Private/Get-GenAIConsoleColorTable.ps1`
- Create: `Private/ConvertTo-GenAINearest16.ps1`
- Test: `tests/Private.Nearest16.Tests.ps1`

**Interfaces:**
- Produces: `Get-GenAIConsoleColorTable -> @( @{ Name; Rgb=@(r,g,b); Sgr=[int] }, … )` (16 entries).
  `ConvertTo-GenAINearest16 -Rgb @(r,g,b) -> @{ Name=<ConsoleColor>; Sgr=[int] }` (nearest by squared RGB distance).

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.Nearest16.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIConsoleColorTable' {
    It 'returns 16 entries with Name/Rgb/Sgr' {
        InModuleScope PowerGenAI {
            $t = @(Get-GenAIConsoleColorTable)
            $t.Count | Should -Be 16
            ($t | Where-Object Name -eq 'Cyan').Sgr | Should -Be 96
            ($t | Where-Object Name -eq 'Cyan').Rgb  | Should -Be @(0,255,255)
        }
    }
}
Describe 'ConvertTo-GenAINearest16' {
    It 'maps an exact canonical color to itself' {
        InModuleScope PowerGenAI {
            (ConvertTo-GenAINearest16 -Rgb @(0,255,255)).Name | Should -Be 'Cyan'
            (ConvertTo-GenAINearest16 -Rgb @(0,255,255)).Sgr  | Should -Be 96
        }
    }
    It 'maps a near color to the closest canonical' {
        InModuleScope PowerGenAI {
            (ConvertTo-GenAINearest16 -Rgb @(10,250,250)).Name | Should -Be 'Cyan'
            (ConvertTo-GenAINearest16 -Rgb @(250,10,10)).Name  | Should -Be 'Red'
            (ConvertTo-GenAINearest16 -Rgb @(20,20,20)).Name   | Should -Be 'Black'
        }
    }
}
```

- [ ] **Step 2: Run it; expect FAIL (functions not found).**

- [ ] **Step 3: Implement**

```powershell
# Private/Get-GenAIConsoleColorTable.ps1
function Get-GenAIConsoleColorTable {
    <#
    .SYNOPSIS
        The 16 ConsoleColors with their canonical RGB and 4-bit SGR code.
    .DESCRIPTION
        Pure reference table shared by the nearest-16 quantizer and the theme color-map builder.
        RGB values are the classic Windows console palette; SGR codes match the TUI's existing map.
    .EXAMPLE
        Get-GenAIConsoleColorTable
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param()
    @(
        @{ Name = 'Black';       Rgb = @(0,0,0);       Sgr = 30 }
        @{ Name = 'DarkBlue';    Rgb = @(0,0,128);     Sgr = 34 }
        @{ Name = 'DarkGreen';   Rgb = @(0,128,0);     Sgr = 32 }
        @{ Name = 'DarkCyan';    Rgb = @(0,128,128);   Sgr = 36 }
        @{ Name = 'DarkRed';     Rgb = @(128,0,0);     Sgr = 31 }
        @{ Name = 'DarkMagenta'; Rgb = @(128,0,128);   Sgr = 35 }
        @{ Name = 'DarkYellow';  Rgb = @(128,128,0);   Sgr = 33 }
        @{ Name = 'Gray';        Rgb = @(192,192,192); Sgr = 37 }
        @{ Name = 'DarkGray';    Rgb = @(128,128,128); Sgr = 90 }
        @{ Name = 'Blue';        Rgb = @(0,0,255);     Sgr = 94 }
        @{ Name = 'Green';       Rgb = @(0,255,0);     Sgr = 92 }
        @{ Name = 'Cyan';        Rgb = @(0,255,255);   Sgr = 96 }
        @{ Name = 'Red';         Rgb = @(255,0,0);     Sgr = 91 }
        @{ Name = 'Magenta';     Rgb = @(255,0,255);   Sgr = 95 }
        @{ Name = 'Yellow';      Rgb = @(255,255,0);   Sgr = 93 }
        @{ Name = 'White';       Rgb = @(255,255,255); Sgr = 97 }
    )
}
```

```powershell
# Private/ConvertTo-GenAINearest16.ps1
function ConvertTo-GenAINearest16 {
    <#
    .SYNOPSIS
        Returns the ConsoleColor (name + 4-bit SGR) nearest to an RGB triple.
    .DESCRIPTION
        Pure. Squared-RGB-distance nearest match against Get-GenAIConsoleColorTable. Used to degrade
        truecolor theme colors to the 16-color palette (non-truecolor terminals and Write-Host paths).
    .PARAMETER Rgb
        @(r,g,b), each 0-255.
    .EXAMPLE
        ConvertTo-GenAINearest16 -Rgb @(10,250,250)   # -> @{ Name='Cyan'; Sgr=96 }
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([int[]]$Rgb = @(0,0,0))
    $r = [int]$Rgb[0]; $g = [int]$Rgb[1]; $b = [int]$Rgb[2]
    $best = $null; $bestD = [double]::MaxValue
    foreach ($c in Get-GenAIConsoleColorTable) {
        $dr = $r - [int]$c.Rgb[0]; $dg = $g - [int]$c.Rgb[1]; $db = $b - [int]$c.Rgb[2]
        $d = ($dr * $dr) + ($dg * $dg) + ($db * $db)
        if ($d -lt $bestD) { $bestD = $d; $best = $c }
    }
    @{ Name = [string]$best.Name; Sgr = [int]$best.Sgr }
}
```

- [ ] **Step 4: Run tests; expect PASS. Lint both files (0 Errors).**
- [ ] **Step 5: Commit** — `git add Private/Get-GenAIConsoleColorTable.ps1 Private/ConvertTo-GenAINearest16.ps1 tests/Private.Nearest16.Tests.ps1` ; message `feat: console-color table + nearest-16 quantizer` + trailer.

---

### Task 2: `Get-GenAIThemeRegistry` — built-in themes

**Files:**
- Create: `Private/Get-GenAIThemeRegistry.ps1`
- Test: `tests/Private.ThemeRegistry.Tests.ps1`

**Interfaces:**
- Produces: `Get-GenAIThemeRegistry -> @{ <name> = @{ Name; Description; Roles = @{ <role> = @(r,g,b) } } }`. The `default` theme defines EVERY role in the vocabulary (canonical RGBs). Built-ins: `default, mono, high-contrast, nord, solarized-dark`.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.ThemeRegistry.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIThemeRegistry' {
    BeforeAll {
        $script:Roles = @('text','heading','code','fence','bold','glyph-ok','glyph-warn','glyph-err',
            'table-border','table-header','header-title','header-meta','separator','status','input',
            'user-echo','notice-info','notice-warn','notice-error','notice-dim')
    }
    It 'contains the expected built-ins' {
        InModuleScope PowerGenAI {
            $r = Get-GenAIThemeRegistry
            'default','mono','high-contrast','nord','solarized-dark' | ForEach-Object { $r.ContainsKey($_) | Should -BeTrue }
        }
    }
    It 'the default theme defines every role with an RGB triple' {
        InModuleScope PowerGenAI -Parameters @{ Roles = $script:Roles } {
            param($Roles)
            $def = (Get-GenAIThemeRegistry)['default']
            foreach ($role in $Roles) {
                $def.Roles.ContainsKey($role) | Should -BeTrue -Because "default must define '$role'"
                @($def.Roles[$role]).Count | Should -Be 3
            }
        }
    }
    It 'maps default heading to Yellow RGB and code to Cyan RGB' {
        InModuleScope PowerGenAI {
            $def = (Get-GenAIThemeRegistry)['default']
            $def.Roles['heading'] | Should -Be @(255,255,0)
            $def.Roles['code']    | Should -Be @(0,255,255)
        }
    }
}
```

- [ ] **Step 2: Run it; expect FAIL.**

- [ ] **Step 3: Implement** (the `default` theme uses the canonical RGBs that reproduce today's colors; the others override a subset — unspecified roles inherit `default` via `Resolve-GenAITheme` in Task 3):

```powershell
# Private/Get-GenAIThemeRegistry.ps1
function Get-GenAIThemeRegistry {
    <#
    .SYNOPSIS
        The built-in theme definitions (role -> RGB), default first.
    .DESCRIPTION
        Pure. 'default' defines every role with canonical RGBs that reproduce today's colors exactly.
        Other built-ins override a subset; missing roles inherit 'default' (see Resolve-GenAITheme).
    .EXAMPLE
        (Get-GenAIThemeRegistry)['nord']
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param()
    $default = @{
        Name = 'default'; Description = "PowerGenAI's standard palette"
        Roles = @{
            'text' = @(192,192,192); 'heading' = @(255,255,0); 'code' = @(0,255,255)
            'fence' = @(128,128,128); 'bold' = @(255,255,255); 'glyph-ok' = @(0,255,0)
            'glyph-warn' = @(255,255,0); 'glyph-err' = @(255,0,0); 'table-border' = @(128,128,128)
            'table-header' = @(255,255,255); 'header-title' = @(0,255,255); 'header-meta' = @(128,128,128)
            'separator' = @(128,128,128); 'status' = @(128,128,128); 'input' = @(255,255,255)
            'user-echo' = @(128,128,128); 'notice-info' = @(0,255,255); 'notice-warn' = @(255,255,0)
            'notice-error' = @(255,0,0); 'notice-dim' = @(128,128,128)
        }
    }
    $mono = @{
        Name = 'mono'; Description = 'Grayscale only'
        Roles = @{
            'text' = @(192,192,192); 'heading' = @(255,255,255); 'code' = @(192,192,192)
            'fence' = @(128,128,128); 'bold' = @(255,255,255); 'glyph-ok' = @(255,255,255)
            'glyph-warn' = @(192,192,192); 'glyph-err' = @(255,255,255); 'table-border' = @(128,128,128)
            'table-header' = @(255,255,255); 'header-title' = @(255,255,255); 'header-meta' = @(128,128,128)
            'separator' = @(128,128,128); 'status' = @(128,128,128); 'input' = @(255,255,255)
            'user-echo' = @(128,128,128); 'notice-info' = @(192,192,192); 'notice-warn' = @(192,192,192)
            'notice-error' = @(255,255,255); 'notice-dim' = @(128,128,128)
        }
    }
    $hc = @{
        Name = 'high-contrast'; Description = 'Maximum-contrast bright palette'
        Roles = @{
            'text' = @(255,255,255); 'heading' = @(255,255,0); 'code' = @(0,255,255)
            'bold' = @(255,255,255); 'glyph-ok' = @(0,255,0); 'glyph-warn' = @(255,255,0)
            'glyph-err' = @(255,0,0); 'table-border' = @(192,192,192); 'table-header' = @(255,255,0)
            'header-title' = @(0,255,255); 'header-meta' = @(192,192,192); 'separator' = @(192,192,192)
            'status' = @(192,192,192); 'input' = @(255,255,255); 'user-echo' = @(192,192,192)
            'notice-info' = @(0,255,255); 'notice-warn' = @(255,255,0); 'notice-error' = @(255,0,0)
            'notice-dim' = @(192,192,192)
        }
    }
    $nord = @{
        Name = 'nord'; Description = 'Nord (arctic) palette'
        Roles = @{
            'text' = @(216,222,233); 'heading' = @(136,192,208); 'code' = @(163,190,140)
            'fence' = @(76,86,106); 'bold' = @(236,239,244); 'glyph-ok' = @(163,190,140)
            'glyph-warn' = @(235,203,139); 'glyph-err' = @(191,97,106); 'table-border' = @(76,86,106)
            'table-header' = @(136,192,208); 'header-title' = @(136,192,208); 'header-meta' = @(97,110,136)
            'separator' = @(76,86,106); 'status' = @(97,110,136); 'input' = @(236,239,244)
            'user-echo' = @(97,110,136); 'notice-info' = @(136,192,208); 'notice-warn' = @(235,203,139)
            'notice-error' = @(191,97,106); 'notice-dim' = @(97,110,136)
        }
    }
    $sol = @{
        Name = 'solarized-dark'; Description = 'Solarized Dark palette'
        Roles = @{
            'text' = @(131,148,150); 'heading' = @(181,137,0); 'code' = @(42,161,152)
            'fence' = @(88,110,117); 'bold' = @(147,161,161); 'glyph-ok' = @(133,153,0)
            'glyph-warn' = @(181,137,0); 'glyph-err' = @(220,50,47); 'table-border' = @(88,110,117)
            'table-header' = @(38,139,210); 'header-title' = @(38,139,210); 'header-meta' = @(88,110,117)
            'separator' = @(88,110,117); 'status' = @(88,110,117); 'input' = @(147,161,161)
            'user-echo' = @(88,110,117); 'notice-info' = @(38,139,210); 'notice-warn' = @(181,137,0)
            'notice-error' = @(220,50,47); 'notice-dim' = @(88,110,117)
        }
    }
    @{ 'default' = $default; 'mono' = $mono; 'high-contrast' = $hc; 'nord' = $nord; 'solarized-dark' = $sol }
}
```

- [ ] **Step 4: Run tests; PASS. Lint (0 Errors).**
- [ ] **Step 5: Commit** — `feat: built-in theme registry (default + mono/high-contrast/nord/solarized-dark)` + trailer.

---

### Task 3: `Resolve-GenAITheme` — merge a theme over default

**Files:** Create `Private/Resolve-GenAITheme.ps1` ; Test `tests/Private.ResolveTheme.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIThemeRegistry` (Task 2); `$script:GenAIThemes` if present (user themes, added in Task 7) else the registry.
- Produces: `Resolve-GenAITheme -Name <string> -> @{ Name; Description; Roles = @{ every-role = @(r,g,b) } }` — the named theme with every missing role filled from `default`. Unknown name → the `default` theme.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.ResolveTheme.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Resolve-GenAITheme' {
    It 'fills missing roles from default (partial theme inherits)' {
        InModuleScope PowerGenAI {
            $hc = Resolve-GenAITheme -Name 'high-contrast'
            $hc.Roles['fence'] | Should -Be @(128,128,128)   # not defined in high-contrast -> from default
            $hc.Roles['text']  | Should -Be @(255,255,255)   # high-contrast override wins
        }
    }
    It 'returns default for an unknown name' {
        InModuleScope PowerGenAI {
            (Resolve-GenAITheme -Name 'does-not-exist').Name | Should -Be 'default'
        }
    }
    It 'default resolves to itself with all roles' {
        InModuleScope PowerGenAI {
            (Resolve-GenAITheme -Name 'default').Roles['code'] | Should -Be @(0,255,255)
        }
    }
}
```

- [ ] **Step 2: Run it; FAIL.**

- [ ] **Step 3: Implement**

```powershell
# Private/Resolve-GenAITheme.ps1
function Resolve-GenAITheme {
    <#
    .SYNOPSIS
        Returns a theme by name with every missing role inherited from the default theme.
    .DESCRIPTION
        Pure-ish. Looks the name up in $script:GenAIThemes (built-ins + user themes, if loaded) or the
        built-in registry, then fills any role the theme omits from 'default'. Unknown name -> default.
    .PARAMETER Name
        Theme name.
    .EXAMPLE
        Resolve-GenAITheme -Name 'nord'
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([string]$Name = 'default')
    $reg = if ($script:GenAIThemes) { $script:GenAIThemes } else { Get-GenAIThemeRegistry }
    $default = $reg['default']; if (-not $default) { $default = (Get-GenAIThemeRegistry)['default'] }
    $theme = $reg[$Name]; if (-not $theme) { $theme = $default }
    $roles = @{}
    foreach ($k in $default.Roles.Keys) { $roles[$k] = $default.Roles[$k] }
    foreach ($k in $theme.Roles.Keys) { $roles[$k] = $theme.Roles[$k] }
    @{ Name = [string]$theme.Name; Description = [string]$theme.Description; Roles = $roles }
}
```

- [ ] **Step 4: Run; PASS. Lint.**
- [ ] **Step 5: Commit** — `feat: Resolve-GenAITheme merges a theme over default` + trailer.

---

### Task 4: `Get-GenAIThemeColorMap` — resolved theme → token→SGR map

**Files:** Create `Private/Get-GenAIThemeColorMap.ps1` ; Test `tests/Private.ThemeColorMap.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIConsoleColorTable`, `ConvertTo-GenAINearest16` (Task 1).
- Produces: `Get-GenAIThemeColorMap -Theme <resolved> -TrueColor:<bool> -> @{ <token> = <sgr-string> }` containing every role token AND the 16 literal ConsoleColor names. SGR rule: a role whose RGB exactly matches a canonical color → that color's 4-bit code (string) even with `-TrueColor`; else `"38;2;r;g;b"` when `-TrueColor`, else nearest-16 code. The 16 literal names always map to their canonical 4-bit code.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.ThemeColorMap.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIThemeColorMap' {
    It 'default theme reproduces 4-bit codes even with -TrueColor' {
        InModuleScope PowerGenAI {
            $m = Get-GenAIThemeColorMap -Theme (Resolve-GenAITheme -Name 'default') -TrueColor
            $m['heading'] | Should -Be '93'   # Yellow canonical -> 4-bit, not 38;2;...
            $m['code']    | Should -Be '96'    # Cyan
            $m['Cyan']    | Should -Be '96'    # literal name still present
        }
    }
    It 'emits truecolor for a non-canonical role RGB when -TrueColor' {
        InModuleScope PowerGenAI {
            $m = Get-GenAIThemeColorMap -Theme (Resolve-GenAITheme -Name 'nord') -TrueColor
            $m['heading'] | Should -Be '38;2;136;192;208'
        }
    }
    It 'degrades a non-canonical role to nearest-16 when not truecolor' {
        InModuleScope PowerGenAI {
            $m = Get-GenAIThemeColorMap -Theme (Resolve-GenAITheme -Name 'nord') -TrueColor:$false
            $m['heading'] | Should -Match '^\d+$'   # a plain 4-bit code, not 38;2;...
        }
    }
    It 'includes all 16 literal names and every role' {
        InModuleScope PowerGenAI {
            $m = Get-GenAIThemeColorMap -Theme (Resolve-GenAITheme -Name 'default') -TrueColor:$false
            $m['DarkGray'] | Should -Be '90'
            $m['table-border'] | Should -Be '90'
            $m['notice-error'] | Should -Be '91'
        }
    }
}
```

- [ ] **Step 2: Run it; FAIL.**

- [ ] **Step 3: Implement**

```powershell
# Private/Get-GenAIThemeColorMap.ps1
function Get-GenAIThemeColorMap {
    <#
    .SYNOPSIS
        Builds the token->SGR-string map for a resolved theme (roles + the 16 literal color names).
    .DESCRIPTION
        Pure. For each role: if its RGB exactly equals a canonical ConsoleColor RGB, use that color's
        4-bit code (even with -TrueColor); else "38;2;r;g;b" when -TrueColor, otherwise the nearest-16
        code (ConvertTo-GenAINearest16). The 16 literal ConsoleColor names always map to their 4-bit
        code (back-compat for any literal-color call site). Values are the SGR substring between ESC[ and m.
    .PARAMETER Theme
        A resolved theme (@{ Roles = @{ role = @(r,g,b) } }) from Resolve-GenAITheme.
    .PARAMETER TrueColor
        Emit 24-bit sequences for non-canonical role colors.
    .EXAMPLE
        Get-GenAIThemeColorMap -Theme (Resolve-GenAITheme -Name 'nord') -TrueColor
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Theme, [switch]$TrueColor)

    $table = Get-GenAIConsoleColorTable
    $canon = @{}   # "r,g,b" -> sgr code, for exact-match detection
    $map = @{}
    foreach ($c in $table) {
        $key = ($c.Rgb -join ','); $canon[$key] = [int]$c.Sgr
        $map[[string]$c.Name] = [string]([int]$c.Sgr)   # 16 literal names
    }
    foreach ($role in $Theme.Roles.Keys) {
        $rgb = @($Theme.Roles[$role]); $key = ($rgb -join ',')
        if ($canon.ContainsKey($key)) {
            $map[[string]$role] = [string]$canon[$key]
        } elseif ($TrueColor) {
            $map[[string]$role] = '38;2;' + [int]$rgb[0] + ';' + [int]$rgb[1] + ';' + [int]$rgb[2]
        } else {
            $map[[string]$role] = [string]([int](ConvertTo-GenAINearest16 -Rgb $rgb).Sgr)
        }
    }
    $map
}
```

- [ ] **Step 4: Run; PASS. Lint.**
- [ ] **Step 5: Commit** — `feat: Get-GenAIThemeColorMap (role+literal token -> SGR, truecolor/degrade)` + trailer.

---

### Task 5: `Get-GenAIThemeConsoleColor` — role → ConsoleColor

**Files:** Create `Private/Get-GenAIThemeConsoleColor.ps1` ; Test `tests/Private.ThemeConsoleColor.Tests.ps1`

**Interfaces:**
- Consumes: `Resolve-GenAITheme`-shaped theme, `ConvertTo-GenAINearest16`.
- Produces: `Get-GenAIThemeConsoleColor -Theme <resolved> -Role <token> -> <ConsoleColor name>` for `Write-Host -ForegroundColor`. Unknown role → `'Gray'`.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.ThemeConsoleColor.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIThemeConsoleColor' {
    It 'returns the canonical ConsoleColor for a default role' {
        InModuleScope PowerGenAI {
            Get-GenAIThemeConsoleColor -Theme (Resolve-GenAITheme -Name 'default') -Role 'heading' | Should -Be 'Yellow'
            Get-GenAIThemeConsoleColor -Theme (Resolve-GenAITheme -Name 'default') -Role 'code'    | Should -Be 'Cyan'
        }
    }
    It 'quantizes a truecolor role to the nearest ConsoleColor' {
        InModuleScope PowerGenAI {
            $c = Get-GenAIThemeConsoleColor -Theme (Resolve-GenAITheme -Name 'nord') -Role 'glyph-err'
            $c | Should -BeIn @('Red','DarkRed','Magenta')   # nord red #BF616A nearest
        }
    }
    It 'falls back to Gray for an unknown role' {
        InModuleScope PowerGenAI {
            Get-GenAIThemeConsoleColor -Theme (Resolve-GenAITheme -Name 'default') -Role 'nope' | Should -Be 'Gray'
        }
    }
}
```

- [ ] **Step 2: Run it; FAIL.**

- [ ] **Step 3: Implement**

```powershell
# Private/Get-GenAIThemeConsoleColor.ps1
function Get-GenAIThemeConsoleColor {
    <#
    .SYNOPSIS
        Resolves a role to a ConsoleColor name for Write-Host paths (nearest-16 of the theme's RGB).
    .DESCRIPTION
        Pure. Looks up the role's RGB in the resolved theme and quantizes to the nearest of the 16
        ConsoleColors. Unknown role -> 'Gray'.
    .PARAMETER Theme
        A resolved theme from Resolve-GenAITheme.
    .PARAMETER Role
        A role token.
    .EXAMPLE
        Get-GenAIThemeConsoleColor -Theme (Resolve-GenAITheme -Name 'nord') -Role 'heading'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Theme, [string]$Role = 'text')
    if (-not $Theme.Roles.ContainsKey($Role)) { return 'Gray' }
    (ConvertTo-GenAINearest16 -Rgb @($Theme.Roles[$Role])).Name
}
```

- [ ] **Step 4: Run; PASS. Lint.**
- [ ] **Step 5: Commit** — `feat: Get-GenAIThemeConsoleColor (role -> nearest ConsoleColor)` + trailer.

---

### Task 6: `ConvertFrom-GenAIThemeFile` — parse one JSON theme file

**Files:** Create `Private/ConvertFrom-GenAIThemeFile.ps1` ; Test `tests/Private.ThemeFile.Tests.ps1`

**Interfaces:**
- Produces: `ConvertFrom-GenAIThemeFile -Path <file> -> @{ Name; Description; Roles = @{ role = @(r,g,b) } }` or `$null` on unreadable/invalid. Accepts JSON `{ "name", "description", "roles": { "<role>": "#RRGGBB" | [r,g,b] } }`. Validates: name from `name` or filename; only legal role keys kept (unknown dropped); each color parsed to `@(r,g,b)` clamped 0-255; malformed entries skipped with `Write-Warning` (never throws).

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.ThemeFile.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'ConvertFrom-GenAIThemeFile' {
    It 'parses hex and array colors and uses the filename as the name' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'ocean.json'
            Set-Content -LiteralPath $p -Value '{ "description":"d", "roles": { "heading":"#10A0FF", "code":[0,200,100] } }'
            $t = ConvertFrom-GenAIThemeFile -Path $p
            $t.Name | Should -Be 'ocean'
            $t.Roles['heading'] | Should -Be @(16,160,255)
            $t.Roles['code']    | Should -Be @(0,200,100)
        }
    }
    It 'drops unknown role keys and clamps out-of-range values' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'weird.json'
            Set-Content -LiteralPath $p -Value '{ "roles": { "bogus":"#FFFFFF", "text":[300,-5,40] } }'
            $t = ConvertFrom-GenAIThemeFile -Path $p
            $t.Roles.ContainsKey('bogus') | Should -BeFalse
            $t.Roles['text'] | Should -Be @(255,0,40)
        }
    }
    It 'returns $null for invalid JSON without throwing' {
        InModuleScope PowerGenAI {
            $p = Join-Path $TestDrive 'bad.json'
            Set-Content -LiteralPath $p -Value '{ not valid'
            { ConvertFrom-GenAIThemeFile -Path $p } | Should -Not -Throw
            (ConvertFrom-GenAIThemeFile -Path $p) | Should -BeNullOrEmpty
        }
    }
}
```

- [ ] **Step 2: Run it; FAIL.**

- [ ] **Step 3: Implement**

```powershell
# Private/ConvertFrom-GenAIThemeFile.ps1
function ConvertFrom-GenAIThemeFile {
    <#
    .SYNOPSIS
        Parses and validates one JSON theme file into a theme object.
    .DESCRIPTION
        Reads { name?, description?, roles: { role: "#RRGGBB" | [r,g,b] } }. Name defaults to the file
        base name. Only legal role tokens are kept (unknown dropped); colors parse to @(r,g,b) clamped
        0-255; malformed entries are skipped with a warning. Returns the theme object, or $null if the
        file can't be read or parsed (never throws).
    .PARAMETER Path
        Path to the .json theme file.
    .EXAMPLE
        ConvertFrom-GenAIThemeFile -Path ~/AppData/Roaming/PowerGenAI/Themes/ocean.json
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)

    $legal = @('text','heading','code','fence','bold','glyph-ok','glyph-warn','glyph-err',
        'table-border','table-header','header-title','header-meta','separator','status','input',
        'user-echo','notice-info','notice-warn','notice-error','notice-dim')
    try { $raw = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop } catch { return $null }
    try { $obj = $raw | ConvertFrom-Json -ErrorAction Stop } catch { Write-Warning "Theme '$Path': invalid JSON"; return $null }

    $clamp = { param($v) [Math]::Max(0, [Math]::Min(255, [int]$v)) }
    $parseColor = {
        param($val)
        if ($val -is [string] -and $val -match '^#?([0-9a-fA-F]{6})$') {
            $h = $Matches[1]
            return @([Convert]::ToInt32($h.Substring(0,2),16), [Convert]::ToInt32($h.Substring(2,2),16), [Convert]::ToInt32($h.Substring(4,2),16))
        }
        $arr = @($val)
        if ($arr.Count -eq 3) { return @((& $clamp $arr[0]), (& $clamp $arr[1]), (& $clamp $arr[2])) }
        return $null
    }

    $roles = @{}
    if ($obj.roles) {
        foreach ($prop in $obj.roles.PSObject.Properties) {
            if ($legal -notcontains $prop.Name) { continue }
            $rgb = & $parseColor $prop.Value
            if ($null -eq $rgb) { Write-Warning "Theme '$Path': bad color for '$($prop.Name)'"; continue }
            $roles[$prop.Name] = $rgb
        }
    }
    $name = if ($obj.name) { [string]$obj.name } else { [IO.Path]::GetFileNameWithoutExtension($Path) }
    @{ Name = $name; Description = [string]$obj.description; Roles = $roles }
}
```

- [ ] **Step 4: Run; PASS. Lint.**
- [ ] **Step 5: Commit** — `feat: ConvertFrom-GenAIThemeFile (JSON theme parser/validator)` + trailer.

---

### Task 7: `Import-GenAITheme` + loader wiring

**Files:** Create `Private/Import-GenAITheme.ps1` ; Modify `PowerGenAI.psm1` ; Test `tests/Private.ImportTheme.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIThemeRegistry` (Task 2), `ConvertFrom-GenAIThemeFile` (Task 6).
- Produces: `Import-GenAITheme [-UserPath <dir>]` populates `$script:GenAIThemes` (built-ins, then user themes override/add by name). Called from `PowerGenAI.psm1` at load with the default user path `%APPDATA%\PowerGenAI\Themes`.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.ImportTheme.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Import-GenAITheme' {
    It 'loads built-ins and user theme files into $script:GenAIThemes' {
        InModuleScope PowerGenAI {
            $dir = Join-Path $TestDrive 'Themes'; New-Item -ItemType Directory -Path $dir | Out-Null
            Set-Content -LiteralPath (Join-Path $dir 'ocean.json') -Value '{ "roles": { "heading":"#10A0FF" } }'
            Import-GenAITheme -UserPath $dir
            $script:GenAIThemes.ContainsKey('default') | Should -BeTrue
            $script:GenAIThemes.ContainsKey('nord')    | Should -BeTrue
            $script:GenAIThemes.ContainsKey('ocean')   | Should -BeTrue
            $script:GenAIThemes['ocean'].Roles['heading'] | Should -Be @(16,160,255)
        }
    }
    It 'tolerates a missing user themes directory' {
        InModuleScope PowerGenAI {
            { Import-GenAITheme -UserPath (Join-Path $TestDrive 'nope') } | Should -Not -Throw
            $script:GenAIThemes.ContainsKey('default') | Should -BeTrue
        }
    }
}
```

- [ ] **Step 2: Run it; FAIL.**

- [ ] **Step 3: Implement**

```powershell
# Private/Import-GenAITheme.ps1
function Import-GenAITheme {
    <#
    .SYNOPSIS
        Populates $script:GenAIThemes with built-in themes plus user theme files.
    .DESCRIPTION
        Loads Get-GenAIThemeRegistry, then merges any *.json under -UserPath (default
        %APPDATA%\PowerGenAI\Themes) via ConvertFrom-GenAIThemeFile (a user theme overrides/adds by
        name). Tolerates a missing directory. Re-runnable (called at module load and by /reload).
    .PARAMETER UserPath
        Directory of user theme files. Defaults to %APPDATA%\PowerGenAI\Themes.
    .EXAMPLE
        Import-GenAITheme
    .NOTES
        PowerShell 7.6+. Private (not exported). Reads the themes directory.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Populates the in-memory theme table; no system state changes.')]
    [CmdletBinding()]
    param([string]$UserPath)

    if ([string]::IsNullOrWhiteSpace($UserPath)) {
        $base = $env:APPDATA; if ([string]::IsNullOrWhiteSpace($base)) { $base = $env:USERPROFILE }
        $UserPath = Join-Path $base 'PowerGenAI\Themes'
    }
    $themes = @{}
    foreach ($kv in (Get-GenAIThemeRegistry).GetEnumerator()) { $themes[$kv.Key] = $kv.Value }
    if (Test-Path -LiteralPath $UserPath) {
        foreach ($f in @(Get-ChildItem -LiteralPath $UserPath -Filter '*.json' -File -ErrorAction SilentlyContinue)) {
            $t = ConvertFrom-GenAIThemeFile -Path $f.FullName
            if ($t -and $t.Name) { $themes[[string]$t.Name] = $t }
        }
    }
    $script:GenAIThemes = $themes
}
```

In `PowerGenAI.psm1`, after the `Import-GenAISkill` line, add:
```powershell
# Discover built-in + user themes (%APPDATA%\PowerGenAI\Themes).
Import-GenAITheme
```

- [ ] **Step 4: Run the new test + the full suite (no regression). Lint.**
- [ ] **Step 5: Commit** — `feat: Import-GenAITheme + loader wiring` + trailer.

---

### Task 8: `Get-GenAITuiFrame` resolves colors via `$State.ColorMap`

**Files:** Modify `Private/Get-GenAITuiFrame.ps1` ; Test: append to `tests/Private.TuiFrame.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIThemeColorMap` (Task 4), `Resolve-GenAITheme` (Task 3).
- Produces: the frame uses `$State.ColorMap` (a token→SGR map) for all color resolution when present; otherwise it builds the default map once: `Get-GenAIThemeColorMap -Theme (Resolve-GenAITheme -Name 'default') -TrueColor:$false`. No behavior change for existing states (default map contains the 16 literal names AND role tokens).

- [ ] **Step 1: Write the failing test (append)**

```powershell
Describe 'Get-GenAITuiFrame theming' {
    It 'uses a custom State.ColorMap to recolor a role token' {
        InModuleScope PowerGenAI {
            $st = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new(); ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 40; Height = 10; NewWhileScrolled = 0; Status = ''; InputPrompt = '> '
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
                ColorMap = @{ heading = '38;2;1;2;3'; Gray = '37' }
            }
            $st.Lines.Add(@{ Text = 'Hi'; Color = 'heading' })
            $f = Get-GenAITuiFrame -State $st
            $e = [char]27
            ($f.Rows -join "`n") | Should -Match "$e\[38;2;1;2;3m"
        }
    }
    It 'still renders literal color names when no ColorMap is present (back-compat)' {
        InModuleScope PowerGenAI {
            $st = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new(); ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 40; Height = 10; NewWhileScrolled = 0; Status = ''; InputPrompt = '> '
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
            }
            $st.Lines.Add(@{ Text = 'x'; Color = 'Cyan' })
            $f = Get-GenAITuiFrame -State $st
            $e = [char]27
            ($f.Rows -join "`n") | Should -Match "$e\[96m"
        }
    }
}
```

- [ ] **Step 2: Run `tests/Private.TuiFrame.Tests.ps1`; the new 'custom ColorMap' test FAILS (frame ignores State.ColorMap); existing tests still pass.**

- [ ] **Step 3: Modify `Get-GenAITuiFrame.ps1`** — replace the hardcoded `$colorMap = @{ … }` literal with:

```powershell
    $colorMap = if ($State.ColorMap) { $State.ColorMap } else { Get-GenAIThemeColorMap -Theme (Resolve-GenAITheme -Name 'default') -TrueColor:$false }
```

Everything else (the `$colorRow`, the segment/selection code that reads `$colorMap[...]`) stays — it already treats the value as the SGR substring, and `Format-GenAISegmentRow` is passed `$colorMap`, so it works unchanged. (The default map yields the same `'96'`/`'90'`/… values the literal did, so existing tests are unaffected.)

- [ ] **Step 4: Run `tests/Private.TuiFrame.Tests.ps1` + `tests/Private.SegmentRow.Tests.ps1` + `tests/Private.TuiAutocomplete.Tests.ps1` + the full suite — all green. Lint.**
- [ ] **Step 5: Commit** — `feat: Get-GenAITuiFrame resolves colors via State.ColorMap (default fallback)` + trailer.

---

### Task 9: `Get-GenAILineColor` → role tokens

**Files:** Modify `Private/Get-GenAILineColor.ps1` ; Test: update `tests/Private.GetGenAILineColor.Tests.ps1`

**Interfaces:**
- Produces: `Get-GenAILineColor -Line -InCodeBlock -> @{ Color = <role>; InCodeBlock = <bool> }` where Color is a role: fence line → `'fence'`; in code block → `'code'`; heading → `'heading'`; bold line → `'bold'`; else `'text'`.

- [ ] **Step 1: Update the test file** to assert roles (replace the color-name expectations):

```powershell
# tests/Private.GetGenAILineColor.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAILineColor (roles)' {
    It 'a code fence toggles the block and is the fence role' {
        InModuleScope PowerGenAI {
            $tick = [string]([char]96) * 3
            $r = Get-GenAILineColor -Line $tick -InCodeBlock $false
            $r.Color | Should -Be 'fence'; $r.InCodeBlock | Should -BeTrue
        }
    }
    It 'lines inside a code block are the code role' {
        InModuleScope PowerGenAI { (Get-GenAILineColor -Line 'x=1' -InCodeBlock $true).Color | Should -Be 'code' }
    }
    It 'headings are the heading role' {
        InModuleScope PowerGenAI { (Get-GenAILineColor -Line '# H' -InCodeBlock $false).Color | Should -Be 'heading' }
    }
    It 'bold lines are the bold role' {
        InModuleScope PowerGenAI { (Get-GenAILineColor -Line 'a **b** c' -InCodeBlock $false).Color | Should -Be 'bold' }
    }
    It 'plain lines are the text role' {
        InModuleScope PowerGenAI { (Get-GenAILineColor -Line 'plain' -InCodeBlock $false).Color | Should -Be 'text' }
    }
}
```

- [ ] **Step 2: Run it; FAIL (current code returns 'DarkGray'/'Cyan'/'Yellow'/'White'/'Gray').**

- [ ] **Step 3: Modify `Get-GenAILineColor.ps1`** — change the four return colors to roles:
  - fence line: `@{ Color = 'fence'; InCodeBlock = (-not $InCodeBlock) }`
  - in code block: `@{ Color = 'code'; InCodeBlock = $true }`
  - heading: `@{ Color = 'heading'; InCodeBlock = $false }`
  - bold: `@{ Color = 'bold'; InCodeBlock = $false }`
  - default: `@{ Color = 'text'; InCodeBlock = $false }`

  Update the `.DESCRIPTION` to say it returns role tokens.

- [ ] **Step 4: Run the file; PASS. Then run `tests/Private.ConvertToGenAIStreamLine.Tests.ps1`, `tests/Private.FormatAIResponse.Tests.ps1`, and the full suite.** Some of those assert old color names on Lines — update those assertions to the new roles (`text`/`heading`/`code`/`fence`/`bold`) as needed, preserving each test's intent. Document any test you change in your report. Lint.
- [ ] **Step 5: Commit** — `feat: Get-GenAILineColor returns semantic role tokens` + trailer.

---

### Task 10: `Get-GenAIInlineSegment` → role tokens (`-BaseRole`)

**Files:** Modify `Private/Get-GenAIInlineSegment.ps1` ; update call sites in `Private/Format-GenAITable.ps1` and `Private/ConvertTo-GenAIStreamLine.ps1` ; Test: update `tests/Private.InlineSegment.Tests.ps1`

**Interfaces:**
- Produces: `Get-GenAIInlineSegment -Line -BaseRole <role> [-InCodeBlock] -> @( @{ Text; Color=<role> } )`. Inline code → `'code'`, bold → `'bold'`, glyphs → `'glyph-ok'/'glyph-warn'/'glyph-err'`, other text → the passed `BaseRole`. The parameter is renamed `-BaseColor` → `-BaseRole`.

- [ ] **Step 1: Update the test file** to roles (rename param, assert role tokens):

```powershell
# tests/Private.InlineSegment.Tests.ps1  (replace the bodies that used -BaseColor / asserted color names)
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIInlineSegment (roles)' {
    It 'returns one base-role segment for plain text' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'hello world' -BaseRole 'text')
            $s.Count | Should -Be 1; $s[0].Text | Should -Be 'hello world'; $s[0].Color | Should -Be 'text'
        }
    }
    It 'inline code uses the code role and strips backticks' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'run `Get-Date` now' -BaseRole 'text')
            ($s | ForEach-Object Text) -join '' | Should -Be 'run Get-Date now'
            ($s | Where-Object Color -eq 'code').Text | Should -Be 'Get-Date'
        }
    }
    It 'bold uses the bold role' {
        InModuleScope PowerGenAI {
            ($(@(Get-GenAIInlineSegment -Line 'a **b** c' -BaseRole 'text') | Where-Object Color -eq 'bold').Text) | Should -Be 'b'
        }
    }
    It 'glyphs use glyph roles' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line ([char]0x2705 + ' ' + [char]0x26A0 + ' ' + [char]0x274C) -BaseRole 'text')
            ($s | Where-Object Color -eq 'glyph-ok').Count   | Should -BeGreaterThan 0
            ($s | Where-Object Color -eq 'glyph-warn').Count | Should -BeGreaterThan 0
            ($s | Where-Object Color -eq 'glyph-err').Count  | Should -BeGreaterThan 0
        }
    }
    It 'in a code block returns one base-role segment unparsed' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'x = `y`' -BaseRole 'code' -InCodeBlock)
            $s.Count | Should -Be 1; $s[0].Color | Should -Be 'code'
        }
    }
}
```

- [ ] **Step 2: Run it; FAIL (param is -BaseColor; colors are 'Cyan'/'White'/'Green'…).**

- [ ] **Step 3: Modify `Get-GenAIInlineSegment.ps1`:** rename `-BaseColor` → `-BaseRole`; change span colors: inline code `'Cyan'`→`'code'`, bold `'White'`→`'bold'`, glyph Yellow→`'glyph-warn'`, glyph Red→`'glyph-err'`, glyph else→`'glyph-ok'`; base text uses `$BaseRole`; the `-InCodeBlock` early-return uses `$BaseRole`. Update `.DESCRIPTION`/`.PARAMETER`.

  Then update the two callers:
  - `Format-GenAITable.ps1`: `$plainOf` and `$cellSegs` call `Get-GenAIInlineSegment -Line … -BaseColor 'Gray'` → `-BaseRole 'text'`. (The truncation fallback `$forceColor ?? 'Gray'` and the pad-segment color `$bColor`/`'Gray'` will be migrated to roles in Task 11 — for THIS task just fix the param name and base role so the call works; leave border/header literals as-is until Task 11.)
  - `ConvertTo-GenAIStreamLine.ps1`: the `$emitNormal` scriptblock calls `Get-GenAIInlineSegment -Line $line -BaseColor ([string]$col.Color) -InCodeBlock:$code` → `-BaseRole ([string]$col.Color)` ( `$col.Color` is already a role after Task 9 ).

- [ ] **Step 4: Run `tests/Private.InlineSegment.Tests.ps1`, `tests/Private.FormatTable.Tests.ps1`, `tests/Private.ConvertToGenAIStreamLine.Tests.ps1`, and the full suite.** Update any assertions that referenced the old inline colors to the new roles, preserving intent; document changes in your report. Lint.
- [ ] **Step 5: Commit** — `feat: Get-GenAIInlineSegment returns role tokens (-BaseRole)` + trailer.

---

### Task 11: `Format-GenAITable` → role tokens

**Files:** Modify `Private/Format-GenAITable.ps1` ; Test: update `tests/Private.FormatTable.Tests.ps1`

**Interfaces:**
- Produces: table segment-lines whose border segments use role `'table-border'`, header cells use role `'table-header'`, and body cells keep their inline roles (via `Get-GenAIInlineSegment -BaseRole 'text'`). Truncated-cell fallback color → `'text'` (or the forced header role). `$Mono` switch → all cell text role `'text'` (the theme, not this switch, now drives palette; keep `-Mono` for the no-color/ASCII path but map to `'text'`).

- [ ] **Step 1: Update the test file** — change the border/header color assertions to roles:

```powershell
# In tests/Private.FormatTable.Tests.ps1, ADD:
    It 'uses table-border and table-header roles' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:rows } {
            param($R)
            $out = @(Format-GenAITable -Rows $R -Width 60)
            # top border line is one segment in the table-border role
            $out[0].Segments[0].Color | Should -Be 'table-border'
            # header row contains a table-header colored cell
            ($out[1].Segments | Where-Object Color -eq 'table-header').Count | Should -BeGreaterThan 0
        }
    }
```
(Keep the existing structural tests — top `┌`, equal width, plain-text invariant, ellipsis, ASCII — they remain valid.)

- [ ] **Step 2: Run it; FAIL (borders are 'DarkGray', header 'White').**

- [ ] **Step 3: Modify `Format-GenAITable.ps1`:** set `$bColor = 'table-border'`; the header `$mkRow $header (... 'White')` → use `'table-header'` (and the `$Mono` branch → `'text'`); `$plainOf`/`$cellSegs` use `-BaseRole 'text'`; the truncation fallback `($forceColor ?? 'Gray')` → `($forceColor ?? 'text')`; pad-segment color stays `$bColor` (now `'table-border'`). Update `.DESCRIPTION`.

- [ ] **Step 4: Run `tests/Private.FormatTable.Tests.ps1` + the full suite. Lint.**
- [ ] **Step 5: Commit** — `feat: Format-GenAITable uses table-border/table-header roles` + trailer.

---

### Task 12: `/theme` command + startup + TUI ColorMap + chrome roles

**Files:** Create `Public/Set-GenAITheme.ps1` ; Modify `Public/Start-GenAIChat.ps1`, `Private/Invoke-GenAITuiLoop.ps1` ; Test `tests/Public.Theme.Tests.ps1`

**Interfaces:**
- Consumes: `Resolve-GenAITheme`, `Get-GenAIThemeColorMap`, `Get-GenAITerminalCapability`.
- Produces: `Set-GenAITheme -CommandInput <name|''>` (registered `/theme`): no arg → list themes (active marked) + current; arg → if known, set `$script:genAIActiveTheme = (Resolve-GenAITheme -Name <name>)`, recompute `$script:genAITuiState.ColorMap` (when the TUI is live) and set `$script:genAITuiForceRepaint = $true`; unknown → a warning. Startup: `Start-GenAIChat` sets `$script:genAIActiveTheme` from `$POWERGENAI_THEME` (default `default`). `Invoke-GenAITuiLoop` sets `$state.ColorMap` from the active theme + truecolor capability and uses role tokens for its system lines.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Public.Theme.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Set-GenAITheme (/theme)' {
    It 'registers the theme command' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.Keys | Should -Contain 'theme' }
    }
    It 'switches the active theme by name' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAITuiState = $null
            Set-GenAITheme -CommandInput 'nord'
            $script:genAIActiveTheme.Name | Should -Be 'nord'
        }
    }
    It 'warns and does not change on an unknown name' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAIActiveTheme = Resolve-GenAITheme -Name 'default'
            Set-GenAITheme -CommandInput 'bogus'
            $script:genAIActiveTheme.Name | Should -Be 'default'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'bogus|Unknown|not found' } -Times 1
        }
    }
    It 'lists themes (with the active one) on no arg' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAIActiveTheme = Resolve-GenAITheme -Name 'default'
            Set-GenAITheme -CommandInput ''
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'nord' } -Times 1
        }
    }
    It 'recomputes the live TUI ColorMap and requests a repaint' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $script:genAITuiState = @{ Width = 40 }
            $script:genAITuiForceRepaint = $false
            Set-GenAITheme -CommandInput 'mono'
            $script:genAITuiState.ColorMap | Should -Not -BeNullOrEmpty
            $script:genAITuiForceRepaint | Should -BeTrue
        }
    }
}
```

- [ ] **Step 2: Run it; FAIL.**

- [ ] **Step 3: Implement `Public/Set-GenAITheme.ps1`:**

```powershell
function Set-GenAITheme {
    <#
    .SYNOPSIS
        Lists themes, or switches the active color theme (the /theme command).
    .DESCRIPTION
        With no argument, lists available themes (the active one marked) and the current theme. With a
        name, switches: sets $script:genAIActiveTheme (resolved), and when the TUI is live recomputes
        $script:genAITuiState.ColorMap from the theme + truecolor capability and requests a repaint.
        An unknown name prints a warning and changes nothing.
    .PARAMETER CommandInput
        A theme name, or empty to list.
    .EXAMPLE
        Set-GenAITheme -CommandInput 'nord'
    .NOTES
        PowerShell 7.6+. Registered as the /theme slash command. Startup theme: $POWERGENAI_THEME.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Sets the in-memory active theme; no system state changes.')]
    [CmdletBinding()]
    param([string]$CommandInput)

    $reg = if ($script:GenAIThemes) { $script:GenAIThemes } else { Get-GenAIThemeRegistry }
    $arg = ([string]$CommandInput).Trim()
    $current = if ($script:genAIActiveTheme) { [string]$script:genAIActiveTheme.Name } else { 'default' }

    if ([string]::IsNullOrWhiteSpace($arg)) {
        Write-Host "`nThemes (current: $current):" -ForegroundColor Cyan
        foreach ($name in ($reg.Keys | Sort-Object)) {
            $mark = if ($name -eq $current) { '* ' } else { '  ' }
            Write-Host ("  " + $mark + $name + "   " + [string]$reg[$name].Description) -ForegroundColor Gray
        }
        Write-Host "  Switch with /theme <name>.`n" -ForegroundColor DarkGray
        return
    }
    if (-not $reg.ContainsKey($arg)) {
        Write-Host ("`n• Unknown theme '" + $arg + "'. Type /theme to list.`n") -ForegroundColor Yellow
        return
    }
    $script:genAIActiveTheme = Resolve-GenAITheme -Name $arg
    if ($script:genAITuiState) {
        $tc = $false; try { $tc = [bool](Get-GenAITerminalCapability).TrueColor } catch { $tc = $false }
        $script:genAITuiState.ColorMap = Get-GenAIThemeColorMap -Theme $script:genAIActiveTheme -TrueColor:$tc
        $script:genAITuiForceRepaint = $true
    }
    Write-Host ("`n• Theme switched to: " + $arg + "`n") -ForegroundColor Cyan
}

Register-GenAISlashCommand -Name 'theme' -Description 'List or switch the color theme (e.g. /theme nord)' -Type 'Action' -Action {
    param($CommandInput)
    Set-GenAITheme -CommandInput $CommandInput
}
```

- [ ] **Step 3b: `Start-GenAIChat.ps1`** — after the provider block (before `$useTui`), set the startup theme:
```powershell
    # Active color theme: $POWERGENAI_THEME selects at startup (default 'default').
    $themeName = if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_THEME)) { $env:POWERGENAI_THEME } else { 'default' }
    $script:genAIActiveTheme = Resolve-GenAITheme -Name $themeName
```

- [ ] **Step 3c: `Invoke-GenAITuiLoop.ps1`** — in the initial `$state = @{ … }`, add a ColorMap built from the active theme:
```powershell
        ColorMap = (Get-GenAIThemeColorMap -Theme $(if ($script:genAIActiveTheme) { $script:genAIActiveTheme } else { Resolve-GenAITheme -Name 'default' }) -TrueColor:$([bool](Get-GenAITerminalCapability).TrueColor))
```
  And change the loop's literal system-line colors to roles: the welcome line `-Color 'DarkGray'` → `'notice-dim'`; the `# memory` notes `'Cyan'`/`'Yellow'` → `'notice-info'`/`'notice-warn'`; the user-echo `Add-GenAITuiLine -Text ('> ' + $userInput) -Color 'DarkGray'` → `'user-echo'`; help header `'Yellow'`→`'notice-warn'`, help body `'Gray'`→`'text'`; unknown-command `'Red'`→`'notice-error'`; `Processing /…` `'Cyan'`→`'notice-info'`. (The frame resolves these roles via `$state.ColorMap`.)

- [ ] **Step 4: Run `tests/Public.Theme.Tests.ps1`, `tests/Public.StartGenAIChat.Tests.ps1`, and the full suite.** Update the Start-GenAIChat init-order regression test only if needed (the new theme line sits among the other session-init lines). Lint all changed files.
- [ ] **Step 5: Commit** — `feat: /theme command + startup theme + TUI ColorMap + chrome roles` + trailer.

---

### Task 13: classic role→ConsoleColor, banner accent, deprecation, role-coverage, docs

**Files:** Modify `Private/Format-AIResponse.ps1`, `Private/Format-GenAIBanner.ps1`, `Public/Start-GenAIChat.ps1` (the `/classic` registration) ; Test `tests/Private.RoleCoverage.Tests.ps1`, update `tests/Private.FormatAIResponse.Tests.ps1` ; Docs `docs/claude-code-parity.md`, `docs/ui-target.md`, `CLAUDE.md`, `README.md`

**Interfaces:**
- Consumes: `Resolve-GenAITheme`, `Get-GenAIThemeConsoleColor` (Task 5).
- Produces: `Format-AIResponse` resolves each segment/line role to a ConsoleColor (active theme) for `Write-Host`; the banner accent uses `header-title`; `/classic` notes deprecation; a role-coverage test guards the role vocabulary.

- [ ] **Step 1: Write the role-coverage test + the Format-AIResponse role test**

```powershell
# tests/Private.RoleCoverage.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Role coverage' {
    It 'the default theme defines every role any colorizer can emit' {
        InModuleScope PowerGenAI {
            $emitted = @('text','heading','code','fence','bold','glyph-ok','glyph-warn','glyph-err',
                'table-border','table-header','header-title','header-meta','separator','status','input',
                'user-echo','notice-info','notice-warn','notice-error','notice-dim')
            $def = Resolve-GenAITheme -Name 'default'
            foreach ($role in $emitted) { $def.Roles.ContainsKey($role) | Should -BeTrue -Because "default must map '$role'" }
        }
    }
}
```
```powershell
# Append to tests/Private.FormatAIResponse.Tests.ps1
Describe 'Format-AIResponse theming' {
    It 'resolves the code role to a ConsoleColor for Write-Host' {
        InModuleScope PowerGenAI {
            $script:genAIActiveTheme = Resolve-GenAITheme -Name 'default'
            $script:calls = @()
            Mock Write-Host { $script:calls += @{ Object = $Object; Color = $ForegroundColor } }
            Format-AIResponse -Text 'use `Get-Date` now'
            ($script:calls | Where-Object { $_.Color -eq 'Cyan' -and $_.Object -eq 'Get-Date' }).Count | Should -BeGreaterThan 0
        }
    }
}
```

- [ ] **Step 2: Run both; the Format-AIResponse one FAILS (it currently passes the role token 'code' to Write-Host -ForegroundColor, which errors or mis-renders).** The role-coverage test should PASS already (guard).

- [ ] **Step 3: Modify `Format-AIResponse.ps1`** — resolve roles to ConsoleColors before Write-Host:
```powershell
    param ([string]$Text)
    $theme = if ($script:genAIActiveTheme) { $script:genAIActiveTheme } else { Resolve-GenAITheme -Name 'default' }
    $r = ConvertTo-GenAIStreamLine -State $null -Text ($Text + "`n")
    $end = ConvertTo-GenAIStreamLine -State $r.State -Flush
    foreach ($line in (@($r.Lines) + @($end.Lines))) {
        if ($line.Segments) {
            foreach ($seg in @($line.Segments)) {
                Write-Host -NoNewline ([string]$seg.Text) -ForegroundColor (Get-GenAIThemeConsoleColor -Theme $theme -Role ([string]$seg.Color))
            }
            Write-Host ''
        } else {
            Write-Host ([string]$line.Text) -ForegroundColor (Get-GenAIThemeConsoleColor -Theme $theme -Role ([string]$line.Color))
        }
    }
    Write-Host ''
```

- [ ] **Step 3b: `Format-GenAIBanner.ps1`** — if the banner currently colors its wordmark with a fixed code, resolve the accent from the active theme's `header-title` via `Get-GenAIThemeConsoleColor`/`Get-GenAIThemeColorMap` (best-effort; if the banner is plain-text-gated, leave that path). Keep the plain-text fallback unchanged. (Read the file first; make the minimal accent change.)

- [ ] **Step 3c: `/classic` registration in `Start-GenAIChat.ps1`** — update its description and message to note deprecation, e.g. message `"`n• Classic mode is deprecated and will be removed in a future version.`n"`.

- [ ] **Step 4: Run the new tests + `tests/Private.FormatAIResponse.Tests.ps1` + the FULL suite (`pwsh -NoProfile -File ./build.ps1 -Task Test`) + `pwsh -NoProfile -File ./build.ps1 -Task Lint` — all green, 0 lint errors.**

- [ ] **Step 5: Update docs** — `docs/claude-code-parity.md` §"Remaining": mark themes shipped (date 2026-06-18, `/theme`, built-ins + user files), note classic deprecated; `docs/ui-target.md`: note output-styles/themes implemented; `CLAUDE.md`: add `/theme`, `$POWERGENAI_THEME`, the theme helpers, and the role-based color model; `README.md`: add `/theme` to the command table + a short "Themes" section + the `POWERGENAI_THEME` env var.

- [ ] **Step 6: Commit** — `feat: classic role->ConsoleColor, themed banner, /theme docs, role-coverage` + trailer.

---

## Self-Review (author)

- **Spec coverage:** roles (T9–T11 emit; T2 default defines; T13 coverage test), theme model + merge (T2/T3), resolution/degradation incl. canonical→4-bit & truecolor (T1/T4/T5), user theme files (T6/T7), `/theme` + startup (T12), frame ColorMap + backward-compat fallback (T8), classic role→ConsoleColor + decommission notice (T13), banner accent (T13), docs (T13). Covered.
- **Type consistency:** the color-map value is an SGR **string** everywhere (`'96'`, `'38;2;…'`); roles are the fixed vocabulary in Global Constraints, used identically across T2/T4/T5/T6/T9/T10/T11/T13; `Resolve-GenAITheme` output shape (`@{ Name; Description; Roles }`) is consumed unchanged by T4/T5/T12/T13.
- **Backward-compat watch points (called out in-task):** T8's default-map fallback keeps existing frame tests green; T9/T10/T11 require updating colorizer-test assertions from color names to roles (mechanical; default colors unchanged). T12 must not disturb the Start-GenAIChat session-init-order regression test.
- **Risk:** an unmapped role → blank color; the T13 role-coverage test guards it. The quantizer + colormap are the load-bearing pure pieces and are unit-tested in T1/T4/T5.
