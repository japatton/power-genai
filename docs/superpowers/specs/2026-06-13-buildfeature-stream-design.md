# buildfeature Streams In-TUI Design (output sink + uncaptured interactive dispatch)

**Date:** 2026-06-13
**Status:** Approved
**Goal:** Bring the TUI to feature parity with classic for the one remaining interactive command:
`/buildfeature` streams its progress live inside the TUI (status, preview, spinner, inline
prompts) instead of flashing to the classic screen via the modal. Establish the general
mechanism so future interactive commands are TUI-native for free.

## Decisions (user)

- Approach A (output sink + uncaptured dispatch), not token-streaming the generation (B) or
  keeping the modal (C).
- Scope "all interactive commands now": convert every command that prompts mid-flight. A repo
  audit (2026-06-13) found buildfeature is the ONLY such command — no raw Read-Host anywhere
  (every prompt already routes through Read-GenAIPrompt), and Read-GenAIPrompt's only callers
  are New-GenAIFeature's two prompts. So the full interactive set today = {buildfeature}; the
  sink + interactive-set are built general so the answer holds as the set grows.
- Keep Invoke-GenAITuiModal dormant (off the command list, retained as a safety net).
- NOT in scope: the full ~150-call-site Write-Host -> sink migration of non-interactive
  commands (they batch-render correctly via the captured path; that sweep is a separate large
  project, YAGNI against the parity goal).

## Constraints

- IL5: the /buildfeature confirm-before-save gate and append-only audit are unchanged in
  SEMANTICS - only how the surrounding text renders changes. No generated code executes.
- Classic mode unchanged: the sink falls through to Write-Host when the TUI is not active, so
  /buildfeature in classic (and -Classic / non-TUI hosts) behaves exactly as today.
- An UNCAPTURED command must emit ONLY through the sink. Any raw Write-Host (or Out-Host /
  Format-* to the host) under the alt-screen corrupts the TUI - the conversion of the
  interactive command's call tree must be complete. The audit gives the full surface:
  New-GenAIFeature's own Write-Host calls + the Get-GenAIDiffPreview print loop in its caller
  (Get-GenAIDiffPreview itself RETURNS lines; the caller prints them).
- Pure/thin split: the sink's classic branch is unit-testable; its TUI render branch is the
  existing thin/untested render boundary. The spinner-around-generation is thin glue.

## Design

### 1. Output sink - `Write-GenAIOutput`

New Private `Write-GenAIOutput -Text <string> -Color <string='Gray'>`:
- TUI live path (`$script:genAITuiActive` AND `$script:genAITuiState`): split `$Text` on
  newlines; for each line `Add-GenAITuiLine -State $script:genAITuiState -Text <line> -Color
  $Color`; then re-render once: `$script:genAITuiPrevRows = Invoke-GenAITuiRender
  -PreviousRows $script:genAITuiPrevRows -Frame (Get-GenAITuiFrame -State
  $script:genAITuiState)`. (Render once per call, not per line, to limit flicker on
  multi-line writes.)
- Classic/fallback path: `Write-Host -Object $Text -ForegroundColor $Color`.
- Empty/whitespace `$Text` still emits one (blank) line in both modes, preserving spacing the
  current Write-Host blank lines provide.

This mirrors the streaming chat callback's append-then-render exactly, so it composes with the
loop's render bookkeeping. In tests and classic, it IS Write-Host - existing mocks unaffected.

### 2. Uncaptured interactive dispatch

In `Invoke-GenAITuiLoop`, add `$script:genAIInteractiveCommands = @('buildfeature')` (defined
once near the modal-list init in Start-GenAIChat, alongside `$GenAITuiModalCommands`). In the
slash-command dispatch, BEFORE the modal/Prompt/Action branches, add an interactive branch:
when `@($script:genAIInteractiveCommands) -contains $cmdName`, run the action UNCAPTURED:
```
try { & $cmdInfo.Action $cmdArgs } catch { Write-GenAIOutput -Text ("Command failed: " + $_) -Color 'Red' }
$script:genAITuiForceRepaint = $true
```
No `*>&1`, no ConvertTo-GenAITuiCapturedLine - the command renders itself live via the sink.
The force-repaint after return reconciles any final state. buildfeature is REMOVED from
`$GenAITuiModalCommands` (the list becomes empty again; the modal machinery stays).

### 3. buildfeature conversion + spinner

- `New-GenAIFeature`: every `Write-Host ... -ForegroundColor X` becomes `Write-GenAIOutput
  -Text ... -Color X`. This covers the per-attempt "Generating..." line, the numbered preview
  block, the diff-preview print loop (`Get-GenAIDiffPreview ... | ForEach-Object { Write-Host
  $_ }` -> `... | ForEach-Object { Write-GenAIOutput -Text $_ -Color 'Gray' }` or a color that
  matches today), the testHint line, error/notice lines, and the cli-provider/abort notices.
  Read-GenAIPrompt calls (name, y/N) are UNCHANGED - they already render inline in the TUI.
- Spinner over the silent generation: wrap the `Invoke-GenAIBuildCall` (and the JSON-mode
  `Invoke-GenAIRestCall` branch) generation call with `Start-GenAISpinner` /
  `Stop-GenAISpinner` (row = state height - 1, col 3 - the same site the chat turns use),
  guarded by a `$script:genAITuiActive` check so classic mode is unaffected. The spinner stops
  before the preview renders (the first Write-GenAIOutput after generation, plus a finally).
- The confirm gate and audit-record write are untouched except that any Write-Host around them
  becomes the sink.

### 4. Components

| File | Change |
|---|---|
| `Private/Write-GenAIOutput.ps1` | NEW - the dual-mode sink |
| `Public/New-GenAIFeature.ps1` | MOD - Write-Host -> Write-GenAIOutput throughout; spinner around the generation call (TUI-gated) |
| `Public/Start-GenAIChat.ps1` | MOD - `$GenAITuiModalCommands = @()`; add `$genAIInteractiveCommands = @('buildfeature')` |
| `Private/Invoke-GenAITuiLoop.ps1` | MOD - interactive dispatch branch (uncaptured + force-repaint) |
| `tests/Private.WriteGenAIOutput.Tests.ps1` | NEW |
| `tests/Public.NewGenAIFeature.Tests.ps1` | MOD if any assertion pins exact Write-Host shape (the sink falls through to Write-Host in tests, so most pass unchanged) |
| `tests/Public.StartGenAIChat.Tests.ps1` | MOD - interactive-set registration + modal list now empty |
| `CLAUDE.md` | MOD - the parity note (buildfeature streams in-TUI; modal dormant) |

### Testing strategy

- `Write-GenAIOutput` classic branch: `genAITuiActive=$false` -> Write-Host with the right
  -Object/-ForegroundColor (mock Write-Host, assert text + color); multi-line input splits to
  multiple Write-Host calls; blank line preserved.
- `Write-GenAIOutput` TUI branch: `genAITuiActive=$true` + a fake `$script:genAITuiState`
  (Lines list + dims) and a mocked `Invoke-GenAITuiRender` -> asserts each line was appended
  via Add-GenAITuiLine (state.Lines grows) and a render was invoked once.
- buildfeature e2e (`Public.NewGenAIFeature.Tests.ps1`): green UNCHANGED - in tests
  genAITuiActive is false so the sink is Write-Host and the existing mocks/ParameterFilters
  still match. Fix only assertions that pin a now-removed exact call shape; report each.
- Dispatch: buildfeature is in `$genAIInteractiveCommands` and NOT in `$GenAITuiModalCommands`
  (assert both); the interactive branch runs the action uncaptured (a unit test on the loop's
  dispatch is hard - the loop is thin/untested; instead pin the SET membership and that the
  modal list no longer contains buildfeature).
- Full suite green; lint at the 5-finding/0-error baseline.

### Out of scope

Token-streaming the generation; converting non-interactive commands to the sink; removing the
modal machinery; any change to Read-GenAIPrompt; the classic-mode buildfeature experience
(unchanged by construction).

### Acceptance criteria

1. Full CI green; lint baseline 5/0.
2. `Write-GenAIOutput` dual-mode unit-proven: Write-Host in classic/tests, append+render in
   the TUI; multi-line + blank-line handling.
3. `New-GenAIFeature` emits ALL its output through the sink - zero raw Write-Host remain in the
   file (grep-proven) so it is safe to run uncaptured under the alt-screen.
4. Dispatch: buildfeature in `$genAIInteractiveCommands`, absent from `$GenAITuiModalCommands`;
   the interactive branch runs uncaptured with a force-repaint.
5. Spinner wraps the generation call, TUI-gated; classic unaffected.
6. IL5 invariants intact (gate + audit semantics unchanged; no generated-code execution);
   buildfeature e2e green; classic buildfeature behavior unchanged.
7. CLAUDE.md notes the parity (buildfeature streams in-TUI; modal dormant).
