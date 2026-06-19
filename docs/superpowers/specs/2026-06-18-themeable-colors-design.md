# Themeable colors (semantic roles + truecolor themes) — Design

**Date:** 2026-06-18
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Tracks:** `docs/claude-code-parity.md` "output styles / themes" (UI-polish bucket). Builds on the
segment/color layer from `2026-06-18-rich-segment-lines-design.md`.

## Problem

PowerGenAI's colors are hardcoded ConsoleColor names scattered across the colorizers
(`Get-GenAILineColor`, `Get-GenAIInlineSegment`, `Format-GenAITable`) and the TUI chrome
(`Get-GenAITuiFrame` header/status, system-notice lines in `Invoke-GenAITuiLoop`). There is no way to
recolor the UI. Users want selectable themes (recolor headings, mono, high-contrast, and rich schemes
like Nord/Solarized).

## Goals

- A **theme** remaps the UI's colors. Switchable at runtime (`/theme`) and at startup
  (`$POWERGENAI_THEME`).
- **Semantic roles:** the UI is colored by role (heading, code, border, glyph-warn, header-title, …),
  and a theme maps role→color — so every element can be themed independently.
- **Truecolor** themes (24-bit RGB) in the TUI, degrading to the nearest of the 16 ConsoleColors on
  non-truecolor terminals and for `Write-Host` paths.
- **Built-in themes + user theme files** (`%APPDATA%\PowerGenAI\Themes\*.json`), mirroring the
  Roles/Skills extensibility pattern.
- The **default theme reproduces today's colors exactly** — no visual change unless a theme is chosen.
- Decision logic **pure and unit-tested**; backward-compatible so the existing suite stays green.

## Non-goals (v1)

- Background-color theming (PowerGenAI renders on the terminal's native background; no bg painting).
- Persisting the selected theme to disk beyond `$POWERGENAI_THEME` (no general config file yet).
- Theming the decorative sixel logo and the entry gradient shimmer (left as-is).
- Investing in classic-mode theming polish — classic mode is being **decommissioned** (see below).

## Decisions (resolved in brainstorm)

1. **Semantic roles** (not palette-swap): colorizers return role tokens; a theme maps role→color.
2. **Truecolor RGB** themes with **RGB→nearest-16** degradation (non-truecolor TUI and `Write-Host`).
3. **Built-ins + user theme files** as JSON in `%APPDATA%\PowerGenAI\Themes\`.
4. **Classic mode is decommissioned**: mark it deprecated now (a `/classic` notice) and keep it from
   breaking under roles via the role→ConsoleColor quantizer; do not add classic theming. Actual
   removal of the classic REPL is a separate future task.
5. Built-in set: `default, mono, high-contrast, nord, solarized-dark`. User theme files are JSON.

## Architecture

### Role vocabulary (the tokens colorizers/chrome emit)

Content roles: `text`, `heading`, `code`, `fence`, `bold`, `glyph-ok`, `glyph-warn`, `glyph-err`,
`table-border`, `table-header`.
Chrome roles: `header-title`, `header-meta`, `separator`, `status`, `input`, `user-echo`,
`notice-info`, `notice-warn`, `notice-error`, `notice-dim`.

The **default theme** maps each role to its current color (e.g. `heading`→Yellow's RGB,
`code`→Cyan's RGB, `table-border`→DarkGray's RGB, `header-title`→Cyan, …) so default rendering is
byte-identical to today.

### Theme model

```
@{ Name = 'nord'; Description = '...'; Roles = @{ heading = @(143,188,187); code = @(136,192,208); ... } }
```

RGB is stored as `@(r,g,b)` (0–255). A theme may define a **subset** of roles; unspecified roles
inherit the **default** theme (`Resolve-GenAITheme` merges over default). Theme files use
`"#RRGGBB"` or `[r,g,b]`; the loader normalizes to `@(r,g,b)`.

### Resolution & degradation (pure core)

- `ConvertTo-GenAINearest16 -Rgb @(r,g,b)` → `@{ Name=<ConsoleColor>; Sgr=<int> }` — nearest of the
  16 ConsoleColors by squared RGB distance against their canonical RGB values. Pure, table-tested.
- `Get-GenAIThemeColorMap -Theme <resolved> -TrueColor:<bool>` → a **token→SGR-string** hashtable
  (the value is the part between `ESC[` and `m`, e.g. `"96"` or `"38;2;143;188;187"`):
  - every **role**: if its RGB exactly equals one of the 16 canonical ConsoleColor RGBs, emit that
    color's **4-bit code** (e.g. `"96"`) — even in truecolor mode; otherwise emit `"38;2;r;g;b"` when
    `-TrueColor`, else the nearest-16 SGR code. *(The 4-bit-for-canonical rule makes the default theme
    byte-identical to today's escapes and avoids needless truecolor sequences for named colors.)*
  - **plus** the 16 literal ConsoleColor names → their standard 4-bit SGR codes (back-compat: any call
    site still passing a literal color name renders correctly).
  This map replaces the hardcoded `$colorMap` literal inside `Get-GenAITuiFrame`.
- `Get-GenAIThemeConsoleColor -Theme <resolved> -Role <token>` → a ConsoleColor name (via the
  quantizer) for the `Write-Host -ForegroundColor` paths (`Format-AIResponse`, used by
  `Invoke-GenAIQuery`).

Capability: `Get-GenAITerminalCapability.TrueColor` decides truecolor vs nearest-16.
`POWERGENAI_NOCOLOR` / no VT → plain text (themes inert), unchanged from today.

### Built-ins + user theme files

- `Get-GenAIThemeRegistry` returns the built-in themes (defined inline as RGB), `default` first.
- `ConvertFrom-GenAIThemeFile -Path` parses one JSON theme file → a theme object; validates: name from
  filename or `name` field, RGB from `#RRGGBB`/`[r,g,b]` (clamp 0–255), **ignore unknown role keys**,
  drop malformed entries with a warning (do not throw).
- `Import-GenAITheme -BuiltinPath ...` discovers built-ins + `%APPDATA%\PowerGenAI\Themes\*.json`,
  registering each into `$script:GenAIThemes` (mirrors `Import-GenAISkill`). Re-run by `/reload`.

### `/theme` command + startup

- `Set-GenAITheme` (registered `/theme`): no arg → list themes (active marked) + current; arg → switch
  by name. Switching sets `$script:genAIActiveTheme` (the resolved theme) and, when the TUI is active,
  recomputes `$script:genAITuiState.ColorMap` and forces a repaint (`$script:genAITuiForceRepaint`).
  Unknown name → a `notice-warn` message; no change.
- `$POWERGENAI_THEME` selects the startup theme (default `default`); bad value falls back to `default`
  with a notice (mirrors `$POWERGENAI_PROVIDER`).

### Wiring & backward-compatibility

- `Get-GenAILineColor` → returns role tokens (`heading`/`code`/`fence`/`bold`/`text`).
- `Get-GenAIInlineSegment` → returns role tokens (`code`/`bold`/`glyph-*`, base role passed in);
  its `-BaseColor` parameter becomes `-BaseRole`.
- `Format-GenAITable` → `table-border` / `table-header` / inline roles.
- `Get-GenAITuiFrame` → uses `$State.ColorMap` (token→SGR) when present, **else falls back to
  `Get-GenAIThemeColorMap` for the default theme** (which contains both role tokens and the 16 literal
  names). This keeps existing frame tests (which build State without `ColorMap` and pass literal
  `'Gray'`/`'Cyan'`) green, while pipeline-produced role tokens resolve. Header/status/system literals
  in the frame and `Invoke-GenAITuiLoop` become role tokens.
- `Invoke-GenAITuiLoop`: set `$state.ColorMap` at init (from active theme + capability); the
  welcome/help/error `Add-GenAITuiLine -Color` literals become role tokens (`notice-*`, `user-echo`).
- Banner accent (`Format-GenAIBanner`) themed from `header-title` (best-effort; plain-text fallback
  unchanged).
- `Format-AIResponse` (classic / `Invoke-GenAIQuery`): resolve role→ConsoleColor via
  `Get-GenAIThemeConsoleColor` for `Write-Host`. Minimal — no per-theme classic work.

### Classic decommission (small, in-scope)

`/classic`'s registered notice and the TUI→classic fallthrough message state classic is **deprecated
and slated for removal**. `Format-AIResponse` keeps working via the quantizer. No further classic
investment. Removing the classic REPL (Read-GenAILine, the classic loop, their tests) is a separate
future task.

## Components

| Component | New/Change | Purity | Responsibility |
|---|---|---|---|
| `ConvertTo-GenAINearest16` | new | pure | RGB → nearest ConsoleColor (name + 4-bit SGR). |
| `Get-GenAIThemeRegistry` | new | pure | Built-in themes (RGB), default first. |
| `ConvertFrom-GenAIThemeFile` | new | pure-ish (reads one path) | Parse+validate one JSON theme file → theme object. |
| `Import-GenAITheme` | new | impure (FS) | Discover built-ins + user themes → `$script:GenAIThemes`. |
| `Resolve-GenAITheme` | new | pure | Theme by name, merged over default for missing roles. |
| `Get-GenAIThemeColorMap` | new | pure | Resolved theme + truecolor flag → token→SGR map (roles + 16 literals). |
| `Get-GenAIThemeConsoleColor` | new | pure | Resolved theme + role → ConsoleColor (for Write-Host). |
| `Set-GenAITheme` (`/theme`) | new (Public) | impure | List/switch the active theme; repaint. |
| `Get-GenAILineColor` | change | pure | Return role tokens. |
| `Get-GenAIInlineSegment` | change | pure | Return role tokens; `-BaseRole`. |
| `Format-GenAITable` | change | pure | Role tokens for border/header/cells. |
| `Get-GenAITuiFrame` | change | pure | Resolve via `$State.ColorMap` (fallback = default theme map); chrome uses roles. |
| `Invoke-GenAITuiLoop` | change | impure | Set `$state.ColorMap`; system lines use role tokens. |
| `Format-GenAIBanner` | change | pure-ish | Accent from `header-title`. |
| `Format-AIResponse` | change | impure | role→ConsoleColor for Write-Host. |
| `PowerGenAI.psm1` | change | — | Call `Import-GenAITheme` at load (like `Import-GenAISkill`). |
| `Start-GenAIChat` | change | impure | Resolve `$POWERGENAI_THEME` at startup; `/classic` deprecation notice. |

## Testing

Pure functions, fully unit-tested, no console:
- `ConvertTo-GenAINearest16`: exact colors map to themselves; known midpoints map to the expected
  nearest; black/white/grays.
- `ConvertFrom-GenAIThemeFile`: `#RRGGBB` and `[r,g,b]` parsing, clamping, unknown-role drop, malformed
  entries warned-not-thrown, name resolution.
- `Resolve-GenAITheme`: partial theme merges over default (defined roles win, missing inherit).
- `Get-GenAIThemeColorMap`: a canonical-RGB role → its 4-bit code even in truecolor; a custom-RGB role
  → `38;2;…` (truecolor) or nearest-16 (else); includes all roles AND the 16 literal names; the
  **default theme reproduces today's exact 4-bit SGR codes** in both truecolor and non-truecolor modes.
- `Get-GenAIThemeConsoleColor`: role → expected ConsoleColor under default + a custom theme.
- **Role-coverage test:** enumerate every role any colorizer can emit and assert the default theme
  defines it (guards against an unmapped role).
- Colorizer tests (`Get-GenAILineColor`, `Get-GenAIInlineSegment`, `Format-GenAITable`) updated to
  assert **role tokens**; the default-theme map still yields the prior SGR so the frame output is
  unchanged.
- Frame regression: a State without `ColorMap` still renders (default-map fallback); a State with a
  custom `ColorMap` recolors a role.

Thin native/render layers remain CI-untested.

## Risks & mitigations

- **Broad-but-shallow ripple** from the role rename: many colorizer tests change from color-name to
  role-token assertions. → Mechanical; the default theme keeps colors identical, so only the *token
  strings* change, not the visual result.
- **An unmapped role** (a colorizer emits a token the default theme lacks) → blank/fallback color. →
  The role-coverage test enumerates and asserts.
- **Frame back-compat:** existing tests build State without `ColorMap`. → The default-map fallback in
  `Get-GenAITuiFrame` resolves both roles and literal names.
- **Quantizer accuracy:** nearest-16 can pick a surprising color. → Canonical 16-color RGB table +
  squared-distance, unit-tested against known inputs; acceptable for degradation.

## Deploy boundary

All new/changed code is `Private/` + one `Public/` command + the loader — ships to IL5 as part of the
module. Built-in themes ship; `Themes\` user dir is runtime user data (like `conversations\`). No
network, no execution. `docs/` and `tests/` remain dev-only.

## Out of scope / future

Background theming, persisted theme selection, theming the sixel/gradient, classic-mode theming,
removal of the classic REPL, and a `/theme`-driven live preview.
