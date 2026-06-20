# Header battery readout — Design

**Date:** 2026-06-20
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).

## Problem

The user runs `pwsh` as their login shell (no `explorer.exe`), so PowerGenAI's TUI is effectively their
desktop. On a laptop there is no taskbar battery indicator. They want their battery level visible from
inside PowerGenAI — a live readout that stays current while the shell is open.

## Goal

A live, color-coded battery percentage in the persistent TUI header (the `h2` line, alongside
model/stream/JSON/turns/tokens/timing), refreshed on a throttle so it stays current without slowing
the repaint loop. Degrades to nothing on machines without a battery.

## Non-goals

- The static startup banner (a snapshot frozen at launch is not useful for a long-running shell).
- Estimated time-remaining / wattage / health (the runtime estimate is unreliable; YAGNI).
- A dedicated battery theme role / new theme colors (reuse existing semantic roles).
- Cross-platform battery on Linux/macOS (target is Windows/IL5; absent battery degrades to nothing).
- Per-turn or env-configurable throttle interval (fixed 30s is fine).
- Per-battery breakdown (e.g. "tablet 40% / base 90%") — a single combined system figure is the goal.

## Decisions (resolved in brainstorm)

1. **Live TUI header**, not the static banner.
2. **Color by level**, reusing existing roles: `glyph-ok` (green) ≥40%, `notice-warn` (amber) 20–39%,
   `notice-error` (red) <20%. A `⚡ ` prefix when charging/on-AC.
3. **30-second throttle** on the probe (cached between probes).
4. **Dropped first** when the terminal is too narrow to fit the header line.
5. **Combined system figure via Windows itself** — `[System.Windows.Forms.SystemInformation]::PowerStatus`
   `.BatteryLifePercent`, which is the taskbar number already weighted across ALL batteries (correct on
   the user's two-battery Surface Book 2). Not a manual per-instance combine.

## Architecture

Pure core + thin probe, matching the project's split. Header data flows
`Get-GenAIBatteryStatus` (probe) → `Format-GenAIBattery` (pure) → `$State.Header.Battery*` →
`Get-GenAITuiFrame` (pure render).

### `Get-GenAIBatteryStatus` (Private, IO — thin, CI-untested)

```
Get-GenAIBatteryStatus -> @{ Present = [bool]; Percent = [int]; Charging = [bool] }
```
- `Add-Type -AssemblyName System.Windows.Forms` (idempotent; no-op if already loaded), then read the
  static `$ps = [System.Windows.Forms.SystemInformation]::PowerStatus`. This is the same combined,
  capacity-weighted figure Windows shows in the taskbar, so **two batteries (Surface Book 2 tablet +
  base) are aggregated by Windows** — no manual per-instance math.
- `Present` = NOT `($ps.BatteryChargeStatus.HasFlag([System.Windows.Forms.BatteryChargeStatus]::NoSystemBattery))`.
- `Percent` = `[int][Math]::Round([double]$ps.BatteryLifePercent * 100)` (the property is a 0.0–1.0
  Single), clamped to `0..100`.
- `Charging` = `($ps.PowerLineStatus -eq [System.Windows.Forms.PowerLineStatus]::Online)` (Online =
  plugged in / on AC).
- Wrapped in `try/catch` (assembly unavailable on non-Windows / Server Core / locked-down hosts) →
  `@{ Present = $false; Percent = 0; Charging = $false }`. Never throws.
- This function only reads a .NET static and maps it; it cannot be cleanly mocked, so — like
  `Invoke-LatencyTest` — it is **intentionally CI-untested**. All display logic lives in the pure
  `Format-GenAIBattery`, which IS tested.

### `Format-GenAIBattery` (Private, PURE)

```
Format-GenAIBattery -Percent <int> -Charging <bool> -Present <bool> -> @{ Text = <string>; Role = <string> }
```
- `Present = $false` → `@{ Text = ''; Role = '' }` (nothing rendered).
- Else: `Text` = (`'⚡ '` when `Charging` else `''`) + `"$Percent%"`; clamp `Percent` to `0..100`.
- `Role`: `Percent -lt 20` → `'notice-error'`; `Percent -lt 40` → `'notice-warn'`; else → `'glyph-ok'`.
  (Charging does not change the level color — a charging-but-critical battery still shows red, per the
  approved preview `⚡ 8%` in red.)
- Pure: same inputs → same output; no I/O, no `Get-Date`.

### Throttled refresh — `Update-GenAITuiHeader` (Private)

`Update-GenAITuiHeader` runs before each render. It gains a throttled battery refresh:
- Module-scoped cache `$script:genAIBatteryProbe = @{ At = [datetime]; Status = @{...} }`.
- Re-probe (`Get-GenAIBatteryStatus`) only when the cache is empty OR `(Get-Date) - At` ≥ 30s; otherwise
  reuse the cached `Status`. Then `Format-GenAIBattery` the status and set
  `$State.Header.BatteryText` / `$State.Header.BatteryRole`.
- The probe call (`Get-GenAIBatteryStatus`) is mockable, so the existing `Update-GenAITuiHeader` tests
  mock it; the throttle uses real elapsed time (no `Get-Date` mock needed — two quick calls stay inside
  the 30s window, and a test can pre-age `$script:genAIBatteryProbe.At` to force a re-probe).

### Header state — `Invoke-GenAITuiLoop` (Private)

The initial `$state.Header` hashtable gains `BatteryText = ''; BatteryRole = ''` so the first frame
(before any refresh) and any state lacking these keys render with no battery.

### Rendering — `Get-GenAITuiFrame` (Private, PURE)

The `h2` header line is currently built as one `header-meta`-colored, logo-offset, width-padded string.
Change: when `$State.Header.BatteryText` is non-empty, append `   <BatteryText>` and color that trailing
span in `$State.Header.BatteryRole` while the rest of the line stays `header-meta`.

Implementation outline (keeps visible-width padding correct with two colors):
- Build the existing meta text (`  Model: … turns N <tok> <last>`) as `$metaText`.
- `$battText = if (BatteryText) { '   ' + BatteryText } else { '' }`.
- Compute the combined visible string `$metaText + $battText`, then apply the SAME logo-offset +
  `hdrW` truncate/pad logic already used for `h2`, but emit it as: `metaSGR + metaPart + battSGR +
  battPart + reset + trailingPadSpaces`. If the line must be truncated to fit `hdrW`, truncate the
  battery span first (drop it entirely if there is no room), so the model/turns info is never lost.
- Colors resolved via the existing `$colorMap` (`header-meta`, and `BatteryRole`). A missing/empty
  `BatteryRole` falls back to `header-meta`.

Regression: a state without `BatteryText` (every current frame test) yields `$battText = ''` and the
exact prior `h2` string — byte-identical output.

## Testing

Pure + IO-via-mock, no network/host/real battery:
- `Format-GenAIBattery`: charging+healthy → `⚡ 87%` / `glyph-ok`; 23% → `notice-warn`; 8% →
  `notice-error`; charging+8% → `⚡ 8%` / `notice-error`; not present → empty text+role; clamps >100/<0.
- `Get-GenAIBatteryStatus` is NOT unit-tested (reads a .NET static that can't be mocked; see above) —
  its mapping is trivial and the display logic it feeds is covered by `Format-GenAIBattery`.
- `Get-GenAITuiFrame`: with `Header.BatteryText`/`BatteryRole` set, `h2` contains the battery text AND
  the level-role SGR; with the keys absent, `h2` is byte-identical to today (regression); battery is
  dropped (not the model info) at a width too narrow to fit both.
- `Update-GenAITuiHeader`: with `Get-GenAIBatteryStatus` mocked, sets `BatteryText`/`BatteryRole`; the
  throttle re-probes only once across two quick calls (assert `Should -Invoke Get-GenAIBatteryStatus
  -Times 1`), and re-probes after `$script:genAIBatteryProbe.At` is pre-aged past 30s.

`Invoke-GenAITuiLoop` header-init and the live loop remain CI-untested glue (verified by module load +
full suite).

## Risks & mitigations

- **Probe latency on every repaint** → 30s throttle + cache; repaint-per-keystroke reuses the cached value.
- **`System.Windows.Forms` availability** → present in the Windows Desktop runtime that pwsh 7 references
  on Windows (the user's target). `Add-Type` is wrapped in `try/catch`; on any host where it fails
  (non-Windows, Server Core) the probe returns `Present=$false` and nothing renders.
- **Two-battery aggregation** → delegated to Windows (`PowerStatus.BatteryLifePercent`), so the Surface
  Book 2's tablet + base batteries are combined exactly as the OS reports them; no fragile per-instance
  capacity math.
- **Emoji/double-width `⚡`** misaligning the fixed-width header → battery sits at the end of the line and
  is dropped first on truncation, so any width miscount can only eat trailing padding, never the model
  info. (If it proves problematic on a host, the glyph is a single literal easy to change.)
- **No battery / non-Windows** → `Present=$false` → nothing rendered; desktops and CI are unaffected.
- **Existing header/frame tests** → battery is additive and guarded on `BatteryText`; absent keys =
  prior behavior; `Update-GenAITuiHeader` tests mock the probe.

## Deploy boundary

All changes are `Private/` (two new helpers + edits to `Update-GenAITuiHeader`, `Get-GenAITuiFrame`,
`Invoke-GenAITuiLoop`) — ships to IL5. `SystemInformation.PowerStatus` is a local, read-only OS query
via an in-box .NET assembly; no network, no code execution. `docs/`/`tests/` stay dev-only.

## Out of scope / future

Static-banner battery snapshot; time-remaining/health; a dedicated themeable battery role; Linux/macOS
battery sources; a configurable refresh interval or low-battery alert.
