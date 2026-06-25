# Graceful TUI Degradation (broken-ConPTY hosts) — Design

**Date:** 2026-06-25
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Source:** Workaround research for the known pwsh 7.6 / .NET 10 + outdated-ConPTY console crash
(`.git/sdd/known-issue-research.md`, `.git/sdd/workaround-research.md`). This implements the two
app-side workarounds: **A1** (graceful fall-back to classic) and **A2** (a no-alt-screen "Safe" TUI).

## Problem

PowerShell **7.6.x on .NET 10** with an **outdated Windows conhost/ConPTY pair** crashes a full-screen
console TUI: under Windows Terminal a `FailFast` (`0x80131623` / Win32 `0xE9` "No process is on the
other end of the pipe" at `GetConsoleScreenBufferInfo` -> `get_CursorPosition`), and under standalone
conhost a `STATUS_HEAP_CORRUPTION` (`0xC0000374`). The documented root cause is a conhost/ConPTY
version skew (fixed by updating ConPTY to `1.24.260402001`; 7.5.x is unaffected) — **not** PowerGenAI
code. The Terminal face is provoked by **alternate-screen toggling** (`ESC[?1049h/l`) plus the host's
own cursor-position queries; PowerGenAI's TUI uses alt-screen but — verified — its render layer never
reads the cursor (it positions purely by VT `ESC[<row>;<col>H` and tracks `CursorCol` internally; the
only cursor GETs in the module are in the classic line reader `Read-GenAILine.ps1`). On a locked-down
IL5 box the user can't update Windows/ConPTY, so PowerGenAI must degrade gracefully on its own.

## Goals

- **A1:** On affected hosts, automatically run a confirmed-crash-free mode (classic line mode) instead
  of crashing. Classic and headless are already crash-free on the box.
- **A2:** Offer a **Safe TUI** mode that keeps the full-screen TUI but **does not toggle the alternate
  screen buffer** (the documented trigger), so the TUI can survive the common (Windows Terminal) crash
  face while preserving the experience.
- Make the choice automatic with clear environment overrides; preserve all current behavior on
  unaffected hosts.

## Non-goals

- Fixing the Windows/conhost/ConPTY bug itself (out of our control; the on-box fix is updating ConPTY
  or using 7.5.x).
- Relaxing the `PowerShell 7.6+` manifest floor (separate follow-up; the portable-7.5 workaround needs
  its own manifest + test changes).
- Eliminating the standalone-conhost heap-corruption face if it survives Safe mode (Classic is the
  floor for that case; if it persists post-ConPTY-update it is a new upstream bug to file).
- The native console-input interop rewrite (the earlier marshalling theory was unsupported by research
  — abandoned).

## Decisions (resolved in brainstorm)

1. **Three modes:** `Full` (alt-screen TUI, today), `Safe` (TUI, no alt-screen), `Classic` (line mode).
2. **Default on pwsh 7.6.x = `Safe`** (keep the TUI, dodge the alt-screen trigger), with **`Classic` as
   the floor** for boxes where Safe still crashes (e.g. the conhost heap face). `Safe` is "likely" but
   unconfirmed; `Classic`/headless are confirmed-safe.
3. **The held `feature/remove-classic-ui` branch is abandoned.** A1 depends on classic existing;
   classic line mode is a permanent, supported fallback. Do not merge that branch.
4. **Env overrides:** `POWERGENAI_NOCOLOR` (existing) -> `Classic`; `POWERGENAI_FORCE_TUI` (new) ->
   `Full` (override the 7.6 Safe-degrade for known-good hosts). Neither overrides the hard
   can't-TUI conditions (redirected I/O / no RawUI / native-compile failure -> always `Classic`).

## Architecture

### Mode resolver — `Get-GenAITuiMode` (replaces the boolean gate)

New private policy function returning `'Full' | 'Safe' | 'Classic'`. Decision order (first match wins):

1. **Hard `Classic`:** `$env:POWERGENAI_NOCOLOR` set, OR `[Console]::IsOutputRedirected/IsInputRedirected`,
   OR no `$Host.UI.RawUI`, OR `Initialize-GenAITuiType` returns `$false`. (These are exactly today's
   `Test-GenAITuiSupported` `$false` conditions.)
2. **`Full`** if `$env:POWERGENAI_FORCE_TUI` is truthy (user override for a known-good host).
3. **`Safe`** if pwsh is 7.6.x (`$PSVersionTable.PSVersion.Major -eq 7 -and .Minor -eq 6`).
4. **`Full`** otherwise.

`Test-GenAITuiSupported` is kept as a thin shim — `(Get-GenAITuiMode) -ne 'Classic'` — so existing
call sites/tests that ask the yes/no question keep working; `Start-GenAIChat` switches on the mode.

### `Start-GenAIChat` wiring

Replace the `Test-GenAITuiSupported` boolean branch: `$mode = Get-GenAITuiMode`. `Classic` -> the
existing classic loop; `Full`/`Safe` -> the TUI loop, threading the mode so the TUI knows whether to
use the alternate screen. The mode is stored on the live session state (`$script:genAITuiMode`) before
`Invoke-GenAITuiLoop`, which reads it.

### Safe mode = no alternate screen — `Enter-GenAITui` / `Exit-GenAITui`

The four alt-screen writes (`Enter-GenAITui.ps1:22,45,73,80`) split into two concerns: alt-screen
toggle (`ESC[?1049h` / `ESC[?1049l`) and cursor hide/show + reset (`ESC[?25l` / `ESC[?25h` / `ESC[0m`).
In **Safe** mode, the alt-screen toggles are replaced by a plain VT clear:

- Enter (`:22`): `Full` emits `ESC[?1049h ESC[?25l` (today); `Safe` emits `ESC[2J ESC[H ESC[?25l`
  (clear + home + hide cursor — no alt-screen).
- Exit (`:45`) and the modal-out (`:73`): `Full` emits `ESC[0m ESC[?25h ESC[?1049l`; `Safe` emits
  `ESC[0m ESC[?25h` (reset + show cursor — no alt-screen pop; the screen is left as drawn).
- Modal re-enter (`:80`): mirror the enter rule for the active mode.

The mode is read from `$script:genAITuiMode` (default `Full` when unset, so existing tests/callers are
unaffected). The frame renderer (`Invoke-GenAITuiRender`) is **unchanged** — it already positions by
absolute VT and reads no cursor, so frames render identically on the main buffer.

### Guarantee: the TUI path performs no cursor GET

A regression test asserts the TUI source (`Invoke-GenAITuiRender.ps1`, `Get-GenAITuiFrame.ps1`,
`Invoke-GenAITuiLoop.ps1`, `Enter-GenAITui.ps1`) contains no `$Host.UI.RawUI.CursorPosition` read,
no `[Console]::GetCursorPosition()/CursorTop/CursorLeft`, and never emits a DSR cursor query
(`ESC[6n`). This locks the property the Safe-mode fix depends on so it can't silently regress.

## Data flow

`Start-GenAIChat` -> `Get-GenAITuiMode` -> {`Classic` -> classic loop} | {`Full`/`Safe` ->
`$script:genAITuiMode = $mode`; `Invoke-GenAITuiLoop` -> `Enter-GenAITui` (alt-screen only in `Full`) ->
render loop (identical) -> `Exit-GenAITui` (alt-screen pop only in `Full`)}.

## Error handling

- If `Enter-GenAITui` throws in either TUI mode, the existing fallback applies (it returns `$false`;
  the loop shows the unavailable notice). Unchanged.
- A hard process crash (FailFast/heap corruption) cannot be caught; the user's recourse is
  `POWERGENAI_NOCOLOR` (Classic floor) — documented.
- Unknown/edge pwsh versions fall to `Full` (step 4), preserving today's behavior.

## Behavior preservation

- Non-7.6 hosts: `Full` (unchanged) unless `NOCOLOR`.
- 7.6 hosts: now default to `Safe` (no alt-screen) instead of `Full`; `POWERGENAI_FORCE_TUI` restores
  `Full`. The visible difference in `Safe` is only the lack of alt-screen save/restore (chat renders on
  the main buffer; on exit the last frame is left in scrollback rather than the prior screen restored)
  and possible mild flicker on full clears.

## Governance / deploy (IL5)

All `Private/`/`Public/` PowerShell; no binaries, no native changes. Ships to IL5. Classic line mode
is retained as a supported fallback (the classic-removal branch is abandoned).

## Testing

- **`Get-GenAITuiMode` unit tests:** `NOCOLOR` -> `Classic`; redirected/no-RawUI -> `Classic`;
  `FORCE_TUI` -> `Full`; pwsh 7.6 (mock `$PSVersionTable`) -> `Safe`; pwsh 7.5/7.7 -> `Full`; hard
  conditions beat `FORCE_TUI`. Mock `Initialize-GenAITuiType`/env as needed; no real console.
- **`Test-GenAITuiSupported` shim:** still returns `$false` exactly when mode is `Classic` (keeps the
  existing `Start-GenAIChat` tests green).
- **`Enter-GenAITui` Safe mode:** with `$script:genAITuiMode = 'Safe'`, the captured `[Console]::Write`
  output contains **no** `ESC[?1049h/l` and **does** contain `ESC[2J`/`ESC[H`; in `Full` mode the
  alt-screen sequences are present (today's behavior). (Capture via a `[Console]::Write` seam/mock; the
  native lifecycle stays CI-untested.)
- **No-cursor-GET regression:** the static source assertion described above.
- **`Start-GenAIChat` routing:** mode `Classic` -> classic path; `Safe`/`Full` -> `Invoke-GenAITuiLoop`
  with the mode set (extend the existing mocked-loop tests).
- Full Pester suite + lint (0 Errors). No network/host/real-console in tests.

## Out of scope / future

Relaxing the 7.6+ manifest floor (to enable portable-7.5); auto-detecting ConPTY version (not feasible
under lockdown); any change to the standalone-conhost heap face beyond the Classic floor.
