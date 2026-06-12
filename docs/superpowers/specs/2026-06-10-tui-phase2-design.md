# TUI Phase 2 — Command-Surface Conversion Design

**Date:** 2026-06-10
**Status:** Approved
**Goal:** Colored command output in the TUI via InformationRecord color recovery (no command
migration), TUI-native prompts replacing the /buildfeature shell-out modal, and a live enriched
header — Phase 2 of the three-phase TUI program (Phase 1 merged as 82c5cfe; Phase 3 = visuals).

## Decisions made by the user

- Color mechanism: **Approach A — InformationRecord recovery** (PS7's Write-Host emits
  InformationRecords whose HostInformationMessage carries ForegroundColor/NoNewline), NOT a
  Write-GenAIOutput sink migration. Zero changes to command files; classic untouched.
- Header line 2 shows ALL FOUR: live model + stream state, last-turn timing, token totals +
  turns, JSON-mode badge.
- /buildfeature moves to TUI-native prompts via a Read-GenAIPrompt abstraction; the shell-out
  modal machinery is RETAINED (empty modal list) for future odd cases.
- The Phase 1 manual smoke has NOT yet run; any findings the user reports before Phase 2
  execution completes are folded in as fix tasks.

## Constraints (unchanged)

- IL5: /buildfeature's human confirm gate + append-only audit stay (the y/N prompt remains
  human-typed input — only its rendering moves in-TUI); /run + ! human-typed only; nothing
  executes generated code; single gateway path; no hardcoded model ids.
- Classic mode remains byte-equivalent for everything it does today except the two
  Read-Host call sites in New-GenAIFeature, which become Read-GenAIPrompt — whose classic
  branch IS Read-Host (same prompts, same answers).
- Tests: pure functions tested with constructed records/fake state; thin TUI glue CI-untested
  per house convention; gateway always mocked.

## Design

### 1. Colored captured output — `ConvertTo-GenAITuiCapturedLine` (pure)

New Private pure helper: object[] (a `*>&1` capture) -> ordered `@{ Text; Color }[]` lines.

- **InformationRecord** (Write-Host under PS7): `MessageData` is `HostInformationMessage` —
  use `.Message` text, `.ForegroundColor` (ConsoleColor; absent/null -> 'Gray'), honor
  `.NoNewline` by accumulating fragments into a pending line that flushes when a record
  without NoNewline arrives (the fragment's color = the FIRST fragment's color; embedded
  newlines inside a message split into multiple lines). `MessageData` that is a plain string
  (Write-Information) -> Gray.
- **ErrorRecord** -> `($rec | Out-String)` split lines (blank-trimmed), Red.
- **WarningRecord** -> `.Message`, Yellow.
- **VerboseRecord / DebugRecord** -> skipped.
- **Anything else** (objects, strings from the success stream) -> `Out-String` split lines
  (trailing blank lines dropped), Gray.
- A trailing pending NoNewline fragment is flushed at the end.

The TUI loop's capture sites switch from `... *>&1 | Out-String` + manual splitting to
`$captured = @(& ... *>&1)` + `ConvertTo-GenAITuiCapturedLine` + `Add-GenAITuiLine` per line:
1. native `!` commands, 2. Action slash commands, 3. **Prompt slash commands** — the action is
captured once; STRINGS in the capture are the returned prompt (`Select-Object -Last 1` of the
strings, as today), all OTHER records render as colored notice lines first. This makes
`/retry`'s "nothing to retry" and similar Write-Host notices visible in the TUI (fixing a
documented Phase 1 degradation) while preserving the empty-prompt opt-out contract.

### 2. TUI-native prompts — `Read-GenAIPrompt` (+ nested prompt loop)

New Private `Read-GenAIPrompt -Prompt <string>` -> string:
- **Classic branch** (when `$script:genAITuiActive` is not true OR `$script:genAITuiState` is
  missing): `return Read-Host -Prompt $Prompt`. Defensive fallback keeps every non-TUI caller
  byte-identical to today.
- **TUI branch**: against the live `$script:genAITuiState`: save the current `Input` state and
  `InputPrompt`; set `InputPrompt = $Prompt + ': '` and a fresh empty `Input`; run a nested
  mini event loop (render-on-dirty via the standard frame/render pipeline; `Read-GenAITuiEvent`;
  `Convert-GenAITuiEvent`; process ONLY `EditorKey`, `CopyOrClear` (clears the prompt input),
  and `Resize` actions — scroll/selection actions are ignored during a prompt; the editor
  Context uses EMPTY `History` and `CommandNames` so Up/Down recall and Tab slash-completion
  are inert while prompting); on the `SubmitLine` effect: restore the saved
  `Input`/`InputPrompt`, render once, return the submitted text (empty string allowed — the
  CALLER decides defaults, same as Read-Host).
- `New-GenAIFeature`: its two `Read-Host` calls become `Read-GenAIPrompt` with the same prompt
  text (minus the bullet decoration, which Read-GenAIPrompt does not add). The e2e tests
  re-mock `Read-GenAIPrompt` in place of `Read-Host` with the same ParameterFilter pattern.
- `Start-GenAIChat`: `$script:GenAITuiModalCommands = @()` (empty list; the modal machinery,
  `Invoke-GenAITuiModal`, is retained unused for future cases).

### 3. Header enrichment (live)

- `Header` state gains: `StreamOn` ([bool]), `JsonMode` ('on'|'off'|'?'), `LastTurnSeconds`
  ([double] or $null). Existing `Version`/`Model`/`Turns`/`Tokens` stay.
- New Private `Update-GenAITuiHeader -State` (pure given script state as inputs — reads
  `$script:genAIActiveModel`, `$script:genAIStreamEnabled`, `$script:genAIJsonModeSupported`
  ($null -> '?', $true -> 'on', $false -> 'off'), recomputes `Turns` from
  `$script:genAIChatHistory`): called by the loop at the top of every render pass, so `/model`
  and `/stream` mid-session reflect immediately. It NEVER triggers the JSON probe (display
  only). `Tokens` accumulation and `LastTurnSeconds` (measured around each
  `Invoke-GenAIChatTurn` call with Get-Date spans) remain loop-owned.
- `Get-GenAITuiFrame` header line 2 becomes:
  `  Model: <m>   STREAM <on|off>   JSON <on|off|?>   turns N[   tokens N][   last X.Xs]`
  (tokens segment only when > 0, last segment only when measured; X.X = one decimal).

### 4. State/loop plumbing

- The loop publishes its state: `$script:genAITuiState = $state` immediately after state init
  (mutate-in-place contract makes the alias safe); cleared (`$null`) in the loop's finally.
- State gains `InputPrompt` (default `'> '`). `Get-GenAITuiFrame`'s input row renders
  `$State.InputPrompt` instead of the literal `'> '`; the h-scroll `avail` and `CursorCol`
  math use the prompt's length (clipped: a prompt longer than Width-10 is truncated with
  `...` so at least 10 input columns remain).
- `Invoke-GenAITuiLoop` state init sets the new fields (`InputPrompt = '> '`, header additions).

### 5. Components

| File | Change |
|---|---|
| `Private/ConvertTo-GenAITuiCapturedLine.ps1` | NEW — pure capture-to-lines converter |
| `Private/Read-GenAIPrompt.ps1` | NEW — Read-Host in classic; nested TUI prompt loop |
| `Private/Update-GenAITuiHeader.ps1` | NEW — live header refresh from script state |
| `Private/Get-GenAITuiFrame.ps1` | MOD — InputPrompt label + CursorCol; header line 2 badges |
| `Private/Invoke-GenAITuiLoop.ps1` | MOD — publish $script:genAITuiState; InputPrompt/header init; capture sites use the converter; turn timing; header refresh per render |
| `Public/New-GenAIFeature.ps1` | MOD — two Read-Host -> Read-GenAIPrompt |
| `Public/Start-GenAIChat.ps1` | MOD — modal list emptied |
| `tests/Private.TuiCapturedLines.Tests.ps1` | NEW |
| `tests/Private.ReadGenAIPrompt.Tests.ps1` | NEW (classic branch + fallback) |
| `tests/Private.TuiFrame.Tests.ps1` | MOD — InputPrompt + header badge tests |
| `tests/Private.TuiHeader.Tests.ps1` | NEW — Update-GenAITuiHeader tests |
| `tests/Public.NewGenAIFeature.Tests.ps1` | MOD — Read-GenAIPrompt mocks |

### Testing strategy

- Converter: construct real `InformationRecord`/`HostInformationMessage` (PS7 types are
  directly constructible: `[System.Management.Automation.HostInformationMessage]` +
  `[System.Management.Automation.InformationRecord]::new($msg,'src')`), ErrorRecords via
  try/catch, warnings via record construction — cover color recovery, NoNewline merging,
  embedded newlines, error/warning mapping, skip rules, plain objects, trailing fragment.
- Frame: custom InputPrompt rendering + CursorCol with longer label; long-prompt truncation;
  header badges (STREAM on/off, JSON ?, last-turn formatting, tokens visibility rule).
- Update-GenAITuiHeader: script-state-driven assertions (model switch, stream toggle, probe
  tri-state) via InModuleScope.
- Read-GenAIPrompt: classic branch returns Read-Host result (mocked); fallback path when TUI
  state missing. The nested TUI loop is thin CI-untested glue (its pieces are tested).
- Buildfeature e2e: green with Read-GenAIPrompt mocks; assert /buildfeature is NOT in the
  modal list; gate + audit behavior unchanged.
- Full suite green under pwsh; lint 0 errors at the 5-finding baseline.

### Out of scope (Phase 3 / later)

- Spinner, gradient shimmer, Sixel logo (Phase 3); mouse polish (drag auto-scroll timers,
  classic-mode mouse); colored /help redesign beyond record recovery; scrollback persistence;
  background-color recovery (foreground only in Phase 2).

### Acceptance criteria

1. Full suite green under pwsh (`./build.ps1 -Task CI`), lint at the 5-finding/0-error baseline.
2. `ConvertTo-GenAITuiCapturedLine` recovers Write-Host foreground colors incl. NoNewline
   merging and embedded newlines (unit-proven with real record objects).
3. Prompt-command notices (e.g. /retry's "nothing to retry") render in the TUI as colored
   lines while the empty-prompt opt-out still skips the gateway (test-proven at the converter/
   contract level).
4. `Read-GenAIPrompt` classic branch is a Read-Host passthrough (tested); New-GenAIFeature e2e
   green with the new mocks; `/buildfeature` absent from `$script:GenAITuiModalCommands`; the
   confirm gate + audit unchanged.
5. Frame renders a custom InputPrompt with correct CursorCol (incl. truncation rule) and the
   enriched header line (all four data points, correct visibility rules) — unit-proven.
6. IL5 invariants intact; classic dispatcher untouched beyond the two prompt call sites.
7. User smoke addendum delivered: colored /models output, /buildfeature prompts in-TUI without
   the classic flash, live header badges when /model//stream toggle mid-session.
