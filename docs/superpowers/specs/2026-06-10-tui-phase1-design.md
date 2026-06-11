# TUI Phase 1 — Core Engine Design

**Date:** 2026-06-10
**Status:** Approved
**Goal:** Turn the PowerGenAI REPL into a full-screen TUI (alternate screen buffer) with a
persistent header, an owned conversation buffer with keyboard + full mouse scrolling,
drag-selection with copy, and a pinned input row — TUI by default with a `/classic` escape hatch.

This is Phase 1 of a three-phase program the user approved:
- **Phase 1 (this spec):** core engine — screen, native input, state machine, rendering,
  selection/copy, lifecycle, fallback.
- **Phase 2 (later spec):** command-surface conversion (colored output sink, TUI prompts replacing
  the shell-out modal, header enrichment).
- **Phase 3 (later spec):** the four approved visuals folded into the TUI (spinner in status bar,
  gradient shimmer + Sixel logo in the header), optional mouse polish.

## Decisions already made by the user

- TUI is the DEFAULT; `-Classic` switch and `/classic` command drop to today's line REPL.
- FULL mouse from day one: wheel scrolling and drag-selection across scrolled-off history via
  Win32 `ReadConsoleInput` (P/Invoke) — not VT escape parsing.
- Sequencing confirmed; the standalone visual-polish spec is superseded by this program.
- Environment: PowerShell 7.6 floor (already merged, v2.0.0) + Windows Terminal everywhere.

## Constraints (unchanged)

- One gateway path (`Invoke-GenAIRestCall`/`Invoke-GenAIStreamCall`); raw hashtable bodies; no
  hardcoded model ids; IL5: `/buildfeature` confirm gate + audit untouched, `/run` and `!`
  human-typed only, nothing executes generated code.
- Tests never hit the network or require a real console: the TUI brain is pure functions fed
  fake events; only the thin native/render layers are CI-untested (house rendering convention).
- Known interaction: when an app captures mouse input, Windows Terminal routes all mouse events
  to it; users get WT-native selection of visible text via **Shift+drag** (documented).

## Design

### 1. Screen architecture

Alternate screen (`ESC[?1049h` enter / `ESC[?1049l` leave). Fixed regions for a terminal of
height H, width W:
- **Header**: rows 1-3 — row 1: `PowerGenAI v<version>` + mode hint; row 2: `Model: <id>` +
  turns count + total tokens when known; row 3: horizontal rule. (Enriched in Phases 2/3.)
- **Viewport**: rows 4 .. H-2 — the conversation window.
- **Status row**: H-1 — scroll indicator (`TOP`/`x%`/`LIVE`), `[N new]` counter when output
  arrives while scrolled up, transient hints (`copied`, `Ctrl+C again to clear input`).
- **Input row**: H — `> ` prompt + the line editor view (input longer than the row h-scrolls
  so the cursor stays visible).

Cursor hidden during redraws (`ESC[?25l` / shown at the input position after each frame);
every frame write wrapped in synchronized output (`ESC[?2026h` ... `ESC[?2026l`).

### 2. Native input layer

One embedded C# type compiled with `Add-Type` at TUI start (cached per session), exposed as
`[PowerGenAI.TuiNative]`:
- `Initialize()` — captures the original input/output console modes, then sets input mode:
  +`ENABLE_MOUSE_INPUT` +`ENABLE_WINDOW_INPUT` +`ENABLE_EXTENDED_FLAGS`,
  -`ENABLE_QUICK_EDIT_MODE` (else the console eats mouse events), -`ENABLE_PROCESSED_INPUT`
  (Ctrl+C arrives as a key event we own), -`ENABLE_LINE_INPUT`, -`ENABLE_ECHO_INPUT`.
- `ReadEvent(int timeoutMs)` — `WaitForSingleObject` on the input handle then
  `ReadConsoleInputW` one record; returns a flat managed object (or null on timeout):
  `Kind` (Key|Mouse|Resize), `KeyDown`, `VirtualKey`, `Char`, `Ctrl`, `Shift`, `Alt`,
  `MouseX`, `MouseY`, `MouseButton` (1=left), `WheelDelta` (signed), `Moved` (mouse-move flag),
  `Width`, `Height`.
- `Restore()` — restores the captured modes. Called from the lifecycle `finally`; failing to
  restore breaks the user's shell (QuickEdit/Ctrl+C), so it is non-negotiable teardown.

The PS wrapper `Private/Initialize-GenAITuiInput.ps1` owns the Add-Type + thin
`Read-GenAITuiEvent` / `Restore-GenAITuiInput` functions. This layer is CI-untested; everything
above consumes hashtable-shaped fake events.

### 3. State machine (pure)

One state hashtable:

```powershell
@{
    Lines        = [System.Collections.Generic.List[hashtable]]   # each @{ Text; Color } (Color = ConsoleColor name)
    ScrollOffset = 0          # visual lines up from the live tail; 0 = pinned live
    Selection    = @{ Active = $false; Dragging = $false; Anchor = @{ Line = 0; Char = 0 }; Focus = @{ Line = 0; Char = 0 } }
    Input        = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }   # Step-GenAILineEditor state
    Width        = 0; Height = 0
    NewWhileScrolled = 0
    Status       = ''         # transient status text
    Header       = @{ Version = ''; Model = ''; Turns = 0; Tokens = 0 }
}
```

Buffer cap: 5000 logical lines (oldest trimmed; selection cleared on trim).

Two pure functions drive everything:
- **`Convert-GenAITuiEvent`** (raw event + state -> semantic action). Vocabulary:
  `EditorKey` (vk/char passthrough to the line editor), `Submit`, `ScrollUp`/`ScrollDown`
  (PgUp/PgDn = viewport-page, wheel = 3), `ScrollTop`/`ScrollBottom` (Ctrl+Home / Ctrl+End —
  plain Home/End stay with the input editor), `SelectStart`/`SelectExtend`/`SelectEnd`
  (left button down/move-while-dragging/up, viewport rows only), `CopyOrClear` (Ctrl+C:
  copy when a selection is active, else clear input, twice = `/exit` hint), `Resize`, `None`.
- **`Update-GenAITuiState`** (state + action + `-Context @{ History; CommandNames }` ->
  `@{ State; Effects }`). Effects are descriptors the impure loop executes:
  `@{ Type='Copy'; Text=... }`, `@{ Type='SubmitLine'; Text=... }`, `@{ Type='Bell' }`.
  Editor keys route through the EXISTING `Step-GenAILineEditor` reducer unchanged — Context
  supplies its `-History`/`-CommandNames` arguments (its Submit action becomes the
  `SubmitLine` effect). Scrolling clamps to
  [0, maxOffset]; any new buffer line while `ScrollOffset -gt 0` increments `NewWhileScrolled`
  (cleared on `ScrollBottom`); selection lifecycle: start anchors, extend moves focus,
  Ctrl+C-copy or any buffer append clears `Dragging`, Escape/new-click clears `Active`.

### 4. Layout + rendering (pure compose, thin write)

- **`ConvertTo-GenAITuiVisualLine`** (pure): Lines + Width -> ordered visual rows
  `@{ LineIndex; CharStart; Length; Text; Color }` — hard-wrap at width (no word-aware wrap in
  Phase 1). The SAME map answers selection mapping: (viewport row, column) + scroll state ->
  (LineIndex, CharOffset), and back. Logical line identity survives wrapping, so selections
  span wrapped rows correctly.
- **`Get-GenAITuiFrame`** (pure): state -> `@{ Rows = [string[]]; CursorCol = [int] }` with
  EXACTLY Height rows, each padded to Width (padding instead of erase keeps the diff pure):
  header rows (cyan wordmark, dim metadata), viewport window (per-line ConsoleColor -> 4-bit
  ANSI, selection spans wrapped in inverse video `ESC[7m`), status row, input row (editor
  buffer h-scrolled so the cursor stays visible; `CursorCol` tells the writer where to park).
- **`Get-GenAITuiRowDiff`** (pure): previous string[] + next string[] -> `@( @{ Row; Text } )`.
- **`Invoke-GenAITuiRender`** (thin, untested): writes diffs inside a synchronized-output
  bracket — position (`ESC[<row>;1H`), write row, finally park+show the cursor at the input
  column.

### 5. Selection + copy

Left-drag in the viewport selects across the WRAP MAP (so dragging over wrapped rows and into
scrolled history works — dragging to the top/bottom viewport edge scrolls 1 line per mouse-move
event in Phase 1, no timer). `Get-GenAITuiSelectionText` (pure) extracts the ordered text
(anchor/focus normalized, slices logical lines, joins with newlines). Ctrl+C with an active
selection -> `Copy` effect -> `Set-Clipboard`, status shows `copied`. `/copy` copies the last
assistant reply from the conversation history (works in classic mode too). Shift+drag is
documented as WT-native selection of visible text.

### 6. Dispatcher integration (Start-GenAIChat)

- New `[switch]$Classic`. Default path: capability check IN THIS ORDER — Interactive
  (output not redirected + RawUI present) FIRST, then ANSI, then native `Initialize()` —
  so headless/CI hosts short-circuit to classic without ever touching the native layer
  (a redirected console can report a "successful" Initialize and then hang on ReadEvent).
  ANY failure -> classic with a one-line notice. All existing dispatcher tests pass
  `-Classic` explicitly (they also pass via the auto-fallback, but explicit keeps them
  deterministic).
- TUI loop: `Read-GenAITuiEvent 50` -> convert -> update -> execute effects -> render-on-change.
  `SubmitLine` echoes `> <text>` into the buffer (DarkGray) and runs the SAME dispatcher logic
  as classic (`!` native, `/` registry, else AI), with two output adaptations:
  - **Action commands** run as `& $action $args *>&1 | Out-String` — `Write-Host` is the
    Information stream, so command output is captured and appended to the buffer (plain text
    in Phase 1; Phase 2 adds a colored sink). `/help`, `/models`, `/skills` etc. all work.
  - **Interactive commands** (Phase 1 list: `buildfeature`) run through
    `Invoke-GenAITuiModal`: restore console modes + leave alt screen, run the command exactly
    as classic (its `Read-Host` prompts and colors work natively), then re-init input,
    re-enter the alt screen, full redraw. The lazygit shell-out pattern.
- **AI path**: identical request building (`Limit-GenAIHistory`, knobs, history-commit rules).
  Streaming: extract the existing chunk-buffer line-splitting logic from `Start-GenAIChat`
  into a shared pure reducer **`ConvertTo-GenAIStreamLine`** (stream-buffer state + new text ->
  completed lines + new state, colorized via `Get-GenAILineColor`); classic keeps Write-Host
  rendering, TUI appends lines to the buffer (live tail re-renders per chunk; if scrolled up,
  `[N new]` increments instead). Buffered fallback appends `Format-AIResponse`-equivalent
  lines via the same per-line colorizer.
- New commands: `/classic` (teardown TUI, continue the session in line mode), `/copy`.
  `/exit` works in both modes. Header data refreshes after each turn (model, turns, tokens
  from `$script:genAILastUsage` accumulation when available).
- Ctrl+C semantics (TUI): selection -> copy; no selection -> clear input (status hint);
  second consecutive with empty input -> status hint `type /exit to quit` (never hard-kills).

### 7. Lifecycle + crash safety

`Enter-GenAITui` / `Exit-GenAITui` (thin): enter = native init + alt screen + hide cursor +
initial frame; exit = leave alt screen + show cursor + `ESC[0m` + `Restore()`. The TUI loop
body runs inside `try/finally { Exit-GenAITui }` — a thrown error lands the user back on a
working terminal with the error visible in classic scrollback. `/classic` and `/exit` route
through the same teardown. `Exit-GenAITui` is idempotent (safe double-call).

## Components

| File | Change |
|---|---|
| `Private/Initialize-GenAITuiInput.ps1` | NEW — embedded C# (TuiNative), Read/Restore wrappers |
| `Private/ConvertTo-GenAITuiVisualLine.ps1` | NEW — pure wrap map + coordinate mapping |
| `Private/Get-GenAITuiFrame.ps1` | NEW — pure frame composer (+cursor column) |
| `Private/Get-GenAITuiRowDiff.ps1` | NEW — pure row differ |
| `Private/Invoke-GenAITuiRender.ps1` | NEW — thin writer (sync output, untested) |
| `Private/Convert-GenAITuiEvent.ps1` | NEW — pure event->action |
| `Private/Update-GenAITuiState.ps1` | NEW — pure reducer (+Effects) |
| `Private/Get-GenAITuiSelectionText.ps1` | NEW — pure selection extraction |
| `Private/ConvertTo-GenAIStreamLine.ps1` | NEW — pure stream chunk->lines reducer (shared) |
| `Private/Enter-GenAITui.ps1` (+`Exit-GenAITui`, `Invoke-GenAITuiModal` in same file) | NEW — lifecycle |
| `Public/Start-GenAIChat.ps1` | MOD — `-Classic`, TUI loop, capture/modal dispatch, stream reducer adoption, `/classic` `/copy` registration |
| `tests/Private.Tui*.Tests.ps1` (5 files) | NEW — visual lines, frame, row diff, events, state |
| `tests/Private.ConvertToGenAIStreamLine.Tests.ps1` | NEW |
| `tests/Public.StartGenAIChat.Tests.ps1` | MOD — `-Classic` explicit |
| `CLAUDE.md` | MOD — TUI architecture, /classic, testing conventions |

## Testing strategy

- The state machine, wrap/coordinate map, frame composer, row differ, event converter,
  selection extraction, and stream reducer are pure: exhaustive unit tests with fake events
  and fixed dimensions (incl. edge cases: empty buffer, one-char width... minimum sane W=20/H=8
  guard, exact-width lines, selection across wrapped rows, scroll clamping, trim-at-cap).
- Native input, render writer, lifecycle, and modal are thin and CI-untested (documented),
  consistent with the existing rendering convention.
- All existing tests stay green (dispatcher tests forced `-Classic`).
- A manual smoke checklist ships in the plan's final task for the user to run in Windows
  Terminal: launch (TUI by default), header persists, wheel + PgUp/PgDn + Ctrl+Home/End,
  drag-select incl. wrapped lines + Ctrl+C copy, Shift+drag native, `/copy`, streaming tail +
  `[N new]` while scrolled, `/help` captured output, `/buildfeature` modal round-trip,
  `/classic` drop-out, Ctrl+C semantics, resize redraw, `/exit` restores the terminal, and a
  forced-error restore check.

## Out of scope (Phases 2/3)

- Colored output sink for action commands (Phase 1 captures plain via `*>&1`).
- TUI-native prompts replacing the shell-out modal; header enrichment beyond version/model/
  turns/tokens; word-aware wrapping.
- Spinner/shimmer/Sixel (Phase 3, inside the TUI); drag auto-scroll timers; mouse support in
  classic mode; scrollback persistence to disk.

## Acceptance criteria

1. Full suite green under pwsh (existing 210 with `-Classic` + the new pure-function suites).
2. TUI init failure (headless/no ANSI/native failure) auto-falls back to classic with a notice
   — provable in CI (headless pwsh run of `Start-GenAIChat` with mocked input reaching the
   classic path).
3. The pure state machine covers: scroll clamp both ends, `[N new]` accounting, selection
   lifecycle incl. wrapped-row mapping round-trip, Ctrl+C copy-vs-clear branching, resize
   re-wrap, buffer trim at cap.
4. `ConvertTo-GenAIStreamLine` adopted by BOTH classic and TUI streaming paths (single source
   of truth; classic behavior unchanged — existing streaming tests still green).
5. IL5 invariants untouched (buildfeature runs via modal with its gate + audit intact).
6. Manual smoke checklist delivered and user-runnable; crash-safety try/finally verified.
