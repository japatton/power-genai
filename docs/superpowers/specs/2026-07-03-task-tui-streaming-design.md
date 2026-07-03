# Orchestrator — D: TUI live-streaming of `/task` — Design

**Date:** 2026-07-03
**Status:** Approved (brainstorm). Next: implementation plan (writing-plans).
**Branch:** `feature/task-tui-streaming` (off `main`).

## Context

The last deferred orchestrator fast-follow. In the TUI, non-interactive slash commands run **captured**
(`*>&1`, `Write-Host` recovered via InformationRecord) and their output appears only **after** the command
returns. `/task` is not in the interactive list, so `/task run all`'s per-step progress and diffs buffer until
the whole run finishes — undercutting SP5's live-progress feature. This makes `/task` **stream live**, like
`/buildfeature`.

## Problem

To stream, `/task` must join `$script:genAIInteractiveCommands` (run **uncaptured**, output via
`Write-GenAIOutput`). But an uncaptured command that still calls raw `Write-Host` writes outside the TUI's
owned frame model and corrupts the display. So it is **all-or-nothing**: adding `/task` to the interactive
list REQUIRES converting every `Write-Host` reachable during a `/task` command to `Write-GenAIOutput`.

## Goals

- `/task` (all subcommands, incl. `run`/`run all`/`verify`/`plan`) streams its output live in the TUI, so
  `run all` progress + diffs render as they happen.
- No behavior change in headless / non-TUI use, and the full test suite stays green with no test rewrites.
- No new execution, no new gates — purely an output-sink swap + a dispatch-list membership.

## Non-goals

- No change to what `/task` prints, its gates, prompts, or logic — only the sink (`Write-Host` →
  `Write-GenAIOutput`) and the interactive-list membership.
- No deeper TUI-engine change (no incremental flush of the capture buffer).

## The sink — `Write-GenAIOutput` (existing, `Private/`)

`Write-GenAIOutput -Text <string='',AllowEmptyString> -Color <ConsoleColorName='Gray'>`: splits `-Text` on
newlines; when the TUI is active (`$script:genAITuiActive -and $script:genAITuiState`) it appends each line
via `Add-GenAITuiLine` + re-renders (live); otherwise it falls back to `Write-Host -Object $ln -ForegroundColor
$Color`. Its `-Color` takes the same ConsoleColor names as `Write-Host -ForegroundColor`, and the non-TUI
fallback IS `Write-Host` — so a test `Mock Write-Host { }` still suppresses the delegated call. `/buildfeature`
already uses it exclusively.

## Architecture / changes

1. **Convert every `Write-Host` in the `/task` runtime path to `Write-GenAIOutput`** — mechanical:
   - `Write-Host <text> -ForegroundColor <LiteralColor>` → `Write-GenAIOutput -Text <text> -Color '<LiteralColor>'`
   - `Write-Host <text> -ForegroundColor <expr>` (e.g. `$ln.Color`, `$(if …)`) → `Write-GenAIOutput -Text <text> -Color <expr>` (no quotes on the expression)
   - `Write-Host <text>` (no color) → `Write-GenAIOutput -Text <text>`
   - `Write-Host ''` / blank → `Write-GenAIOutput -Text ''`
   - `<text>` (the message, including multi-line `"`n…"` and `(… + … )` concatenations) is copied verbatim.
   - **Files:** `Public/Set-GenAITask.ps1` (82 occurrences → 0) and `Private/Invoke-GenAIApplyFromInstruction.ps1`
     (4 → 0; reached during the verify fix loop). **Objective completeness check: `Write-Host` count in both
     files must be 0 afterward** (any residual would corrupt the uncaptured TUI).
2. **Add `/task` to the interactive list** — `Public/Start-GenAIChat.ps1`: `$script:genAIInteractiveCommands
   = @('buildfeature')` → `@('buildfeature', 'task')`.
3. **CLAUDE.md** — note that `/task` (like `/buildfeature`) runs uncaptured/streams live via `Write-GenAIOutput`.

The conversion and the list-add are **coupled** (a converted-but-not-listed `/task` would call
`Write-GenAIOutput` while still captured — `Write-GenAIOutput` renders live when the TUI is active, conflicting
with the capture). They land together in one branch; Task 1 (convert) is a CI-green intermediate, Task 2 flips
the list.

## Governance / deploy (IL5)

No execution-surface change: swapping an output sink and a dispatch-list membership. Every gate, prompt, audit,
and the single verify sink are untouched. Ships to IL5 with the verify flag still unset.

## Testing

- The full suite stays **green with no rewrites**: in tests the TUI is inactive (`genAITuiState = $null`), so
  `Write-GenAIOutput` delegates to `Write-Host`, which the existing `/task` `Mock Write-Host { }` still
  catches. Confirm every affected `/task` test file passes unchanged (TaskDispatch, TaskStep, TaskVerify,
  TaskRunAll, TaskPlan).
- **Objective completeness check:** after the conversion, `grep -c Write-Host` on both files is **0** — a
  hard guarantee that no raw `Write-Host` remains to corrupt the uncaptured TUI.
- The **interactive-list add** (`$genAIInteractiveCommands`) is set at `Start-GenAIChat` runtime (not module
  load), so it isn't cleanly unit-testable without launching the REPL; it is a one-line change verified by
  inspection and by the on-box check below (a brittle source-grep test would add little). The **live-streaming
  itself is CI-untested** (a real TUI is required — same class as the rest of the TUI native/render layer, per
  CLAUDE.md) and is **verified on-box** after merge/redeploy.
- Full Pester suite + PSScriptAnalyzer: **0 Error-severity**.

## Out of scope

Nothing further — this closes the orchestrator fast-follow list. On-box verification (progress + diffs
rendering live during `/task run all`) is a manual post-deploy step, not a CI gate.
