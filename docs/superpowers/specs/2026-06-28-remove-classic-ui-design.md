# Remove the classic line-mode UI (TUI-only) — Design

**Date:** 2026-06-28
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Branch:** `feature/remove-classic-ui-v2` (off `main` @ 5c1e99d).

## Problem

PowerGenAI ships two interactive UI families today: the full-screen **TUI** (modes **Full**/**Safe** from
the graceful-degradation work) and a **classic line-mode REPL** (`Read-GenAILine` + a `while` loop in
`Start-GenAIChat`, `/classic`, the `-Classic` switch), plus **headless** (`-Prompt`). The classic line
mode is redundant maintenance surface: the TUI is the intended interactive UX and headless covers
scripted/non-interactive use. Keeping the classic reader, its multi-line continuation, the `/classic`
command, the `-Classic` switch, and their tests adds cost and behavioral divergence.

This change removes the classic UI entirely, making the **TUI the sole interactive UI** and **headless the
documented fallback** for hosts that cannot run a TUI.

### Context (and an accepted risk)

The recently-merged graceful-degradation feature added a `Full`/`Safe`/`Classic` resolver in which
`Classic` was the **floor** — the only confirmed-crash-free interactive path on a known broken-ConPTY IL5
host (a pwsh 7.6 / .NET 10 + outdated-ConPTY console crash; see `memory/tui-render-av-bug.md`). Attempts to
reproduce that crash off the box failed even with the exact confirmed-broken ConPTY pair
(`.git/sdd/conpty-repro-playbook.md`). The user has chosen to remove classic and accept **headless as the
fallback** for unsupported/broken hosts, with **on-box verification of Safe mode still pending**. Removing
the classic crash-floor is therefore a deliberate, **accepted risk** recorded here: if Safe mode does not
hold on the broken-ConPTY box, headless (`-Prompt`) is the only interactive recourse there.

## Goals

- Make the **TUI (Full + Safe) the sole interactive UI**; remove classic line mode entirely.
- Hosts that cannot run a TUI **hard-fail with an actionable notice** pointing to headless.
- **Preserve** the valuable graceful-degradation machinery: the pure mode resolver, **Safe** (no-alt-screen)
  mode, and the no-cursor-GET regression guard.
- **Keep** headless (`-Prompt` / `-OutputFormat`) and `Step-GenAILineEditor` (shared by the TUI input row).

## Non-goals

- Changing Safe/Full mode behavior or the TUI rendering pipeline.
- Restoring any non-TUI interactive fallback or a new crash floor (headless is the fallback; on-box Safe
  verification is tracked separately).
- Reworking the headless path.

## Decisions (resolved in brainstorm)

1. **Resolver shape `Full` / `Safe` / `Unsupported`.** Same signature and decision order as today's
   `Resolve-GenAITuiMode`; only the floor label changes `Classic → Unsupported`:
   - `if ($NoColor -or $Redirected -or -not $HasRawUI -or -not $NativeOk) { return 'Unsupported' }`
   - `if ($ForceTui) { return 'Full' }`
   - `if ($PSVersion.Major -eq 7 -and $PSVersion.Minor -eq 6) { return 'Safe' }`
   - `return 'Full'`
2. **`POWERGENAI_NOCOLOR`** keeps its escape-hatch meaning, now routing to **Unsupported → headless
   guidance** (not classic).
3. **Unsupported host → `Show-GenAITuiUnavailableNotice`** (guidance to headless) + clean return. The **same
   notice** is shown on a late TUI failure (the TUI loop returning `$false`, which previously meant
   `/classic` or late failure).
4. **`-Classic` switch and `/classic` command are hard-removed** (breaking change; a caller passing
   `-Classic` gets a parameter-binding error). Not kept as deprecated no-ops.
5. **`Test-GenAITuiSupported` retained** as a thin shim: `(Get-GenAITuiMode) -ne 'Unsupported'`.
6. **Delete** `Private/Read-GenAILine.ps1`, `Private/Resolve-GenAILineContinuation.ps1`, the classic
   `while` loop in `Start-GenAIChat`, and their tests. **Keep** `Step-GenAILineEditor` and headless.

## Architecture

### Mode resolver (unchanged shape, relabeled floor)

`Resolve-GenAITuiMode` (pure) keeps its parameters (`-NoColor -Redirected -HasRawUI -NativeOk -ForceTui
-PSVersion`) and decision order; the hard-conditions branch returns `'Unsupported'` instead of `'Classic'`.
`Get-GenAITuiMode` gather is unchanged except its `catch` returns `'Unsupported'`. `Test-GenAITuiSupported`
becomes `(Get-GenAITuiMode) -ne 'Unsupported'`.

### `Start-GenAIChat` interactive flow

```
$tuiMode = Get-GenAITuiMode
if ($tuiMode -eq 'Unsupported') { Show-GenAITuiUnavailableNotice; return }
# ... session activation + launch picker (always, since non-Unsupported = a TUI mode) ...
$script:genAITuiMode = $tuiMode
$finished = Invoke-GenAITuiLoop -Model $Model -MaxHistoryTokens $MaxHistoryTokens
if ($finished) { Save-GenAIActiveSession; Write-Host "Ending session. Goodbye!"; return }
Show-GenAITuiUnavailableNotice; return   # $false now = late TUI failure (no classic loop to fall to)
```

The entire classic `while ($true) { ... Read-GenAILine ... }` REPL block is deleted. The `[switch]$Classic`
parameter is removed. `Invoke-GenAITuiLoop` drops its `/classic` handling.

### New `Private/Show-GenAITuiUnavailableNotice.ps1`

A small guidance helper (writes to the host via `Write-Host`/`Write-GenAIOutput`). It explains the TUI
cannot run on this host and prints the headless recipe
(`Start-GenAIChat -Prompt "..." -OutputFormat text|markdown|json`) plus the `POWERGENAI_FORCE_TUI` hint for
known-good hosts that were misclassified. Adapts the prior `feature/remove-classic-ui` helper of the same
name (captured at `.git/sdd/prior-remove-classic-approach.diff`).

## Data flow

`Start-GenAIChat` → `Get-GenAITuiMode` →
{`Unsupported` → notice → return} |
{`Full`/`Safe` → session activate → `$script:genAITuiMode` → `Invoke-GenAITuiLoop` → late-fail → notice}.
Headless (`-Prompt`) still returns at the top of `Start-GenAIChat`, untouched.

## Error handling / edge cases

- **Unsupported host** (incl. `POWERGENAI_NOCOLOR`, redirected I/O, no RawUI, native-compile failure) →
  notice + clean return.
- **Late TUI failure** (`Enter-GenAITui` fails / loop returns `$false`) → same notice + return.
- **`-Classic` removed** → parameter-binding error for callers passing it (breaking; documented).
- **Crash floor removed** → if Safe does not hold on the broken-ConPTY box, headless is the only interactive
  recourse (accepted risk, documented).

## Behavior changes (breaking)

- `-Classic` switch removed (param-binding error if passed).
- `/classic` command removed.
- `POWERGENAI_NOCOLOR` now routes to the headless-guidance hard-fail instead of the classic line REPL.
- Hosts that cannot run a TUI no longer drop to a line REPL; they hard-fail with guidance. **Headless is the
  documented interactive-less fallback.**

## Governance / deploy (IL5)

All `Private/`/`Public/` PowerShell; no binaries or native changes. Ships to IL5. Removes the classic
crash-floor; headless is the fallback and on-box Safe verification is pending (accepted risk, above).

## Testing

- Update `Resolve-GenAITuiMode` / `Get-GenAITuiMode` tests: floor expectation `Classic → Unsupported`; the
  `Test-GenAITuiSupported` shim returns `$false` iff `Unsupported`.
- New `tests/Private.TuiUnavailableNotice.Tests.ps1`: the notice fires and mentions headless / `-Prompt`.
- `tests/Public.StartGenAIChat.Tests.ps1`: drop classic-routing cases; add `Unsupported → notice, no loop`
  and `Full`/`Safe → loop` cases.
- Delete `Read-GenAILine` and `Resolve-GenAILineContinuation` test files. Rework or remove the
  classic-`!`-dispatch test in `tests/Private.SessionDispatch.Tests.ps1`, ensuring the `!` working-dir
  behavior remains covered via the TUI dispatch path (or a focused unit test on the dispatch function).
- Keep `Step-GenAILineEditor` tests and the no-cursor-GET / TuiScreenControl tests.
- Full Pester suite + lint: **0 Error-severity**. No network/host/real-console in tests.

## Out of scope / future

- On-box verification that **Safe survives** the broken-ConPTY host (separate; the cheapest lead is updating
  pwsh `7.6.0.500 → 7.6.3` on the box — see `memory/tui-render-av-bug.md`).
- Re-introducing any non-TUI interactive fallback.
- Relaxing the PowerShell 7.6+ manifest floor.
