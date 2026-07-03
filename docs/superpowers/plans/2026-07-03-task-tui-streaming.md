# /task TUI Live-Streaming (Fast-follow D) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `/task` stream live in the TUI — convert every `Write-Host` in the `/task` runtime path to the dual-mode sink `Write-GenAIOutput`, then add `/task` to the interactive-commands list so it runs uncaptured.

**Architecture:** A mechanical output-sink swap (`Write-Host` → `Write-GenAIOutput`) across the `/task` family + one dispatch-list membership. No behavior change headless (the sink delegates to `Write-Host` when the TUI is inactive). No new execution/gates.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only.** UTF-8, BOM optional — no encoding churn.
- **No new execution / no new gates / no logic or message change.** Only the output SINK changes
  (`Write-Host` → `Write-GenAIOutput`) plus the interactive-list membership. Every gate, prompt, audit, and the
  verify sink are untouched.
- **`Write-GenAIOutput -Text <string> -Color <ConsoleColorName>`** is the dual-mode sink: TUI active →
  `Add-GenAITuiLine` + render (live); else → `Write-Host -Object <line> -ForegroundColor <Color>`. So the
  non-TUI fallback IS `Write-Host` — the existing `/task` `Mock Write-Host { }` still catches it, and the suite
  stays green with **no test rewrites**.
- **Completeness is mandatory:** after Task 1, `Write-Host` occurs **0** times in `Public/Set-GenAITask.ps1`
  and `Private/Invoke-GenAIApplyFromInstruction.ps1` (a single residual raw `Write-Host` would corrupt the
  uncaptured TUI). Enforced by a guardrail test.
- `•`/`✓`/`■`/`⏸` glyphs preserved verbatim in the converted text. Subagent task commits omit the trailer.

---

## File Structure

- Modify: `Public/Set-GenAITask.ps1` (82 `Write-Host` → `Write-GenAIOutput`), `Private/Invoke-GenAIApplyFromInstruction.ps1` (4 → 0).
- Modify: `Public/Start-GenAIChat.ps1` (add `'task'` to `$genAIInteractiveCommands`).
- Create: `tests/Public.TaskStreaming.Tests.ps1` (the no-`Write-Host` guardrail).
- Modify: `CLAUDE.md`.

---

## Task 1: Convert the `/task` family's `Write-Host` → `Write-GenAIOutput`

**Files:** Modify `Public/Set-GenAITask.ps1`, `Private/Invoke-GenAIApplyFromInstruction.ps1`. Test: `tests/Public.TaskStreaming.Tests.ps1`.

**Interfaces:** no signature change to any function; only the output calls change. `Write-GenAIOutput` is already loaded (Private; used by `/buildfeature`).

- [ ] **Step 1: Write the failing guardrail test** — create `tests/Public.TaskStreaming.Tests.ps1`:

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'The /task family streams via Write-GenAIOutput (no raw Write-Host)' {
    It 'Public/Set-GenAITask.ps1 contains no Write-Host' {
        $f = Join-Path $PSScriptRoot '..\Public\Set-GenAITask.ps1'
        @(Select-String -Path $f -Pattern 'Write-Host' -SimpleMatch).Count | Should -Be 0
    }
    It 'Private/Invoke-GenAIApplyFromInstruction.ps1 contains no Write-Host' {
        $f = Join-Path $PSScriptRoot '..\Private\Invoke-GenAIApplyFromInstruction.ps1'
        @(Select-String -Path $f -Pattern 'Write-Host' -SimpleMatch).Count | Should -Be 0
    }
}
```

- [ ] **Step 2: Run it, verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.TaskStreaming.Tests.ps1 -Output Detailed"`
Expected: both tests FAIL (`Should -Be 0` gets 82 and 4).

- [ ] **Step 3: Convert every `Write-Host` in the two files, applying these EXACT rules**

Apply to **every** `Write-Host` occurrence in `Public/Set-GenAITask.ps1` and `Private/Invoke-GenAIApplyFromInstruction.ps1`. The message text and any expressions are copied **verbatim** — only the cmdlet name and the color parameter change:

| Before | After |
|---|---|
| `Write-Host <text> -ForegroundColor <LiteralColor>` | `Write-GenAIOutput -Text <text> -Color '<LiteralColor>'` |
| `Write-Host <text> -ForegroundColor <expr>` | `Write-GenAIOutput -Text <text> -Color <expr>` |
| `Write-Host <text>` (no color) | `Write-GenAIOutput -Text <text>` |
| `Write-Host ''` (blank line) | `Write-GenAIOutput -Text ''` |

- `<LiteralColor>` = a bareword ConsoleColor (`Yellow`, `Green`, `Cyan`, `Red`, `Gray`, `DarkGray`, `DarkYellow`, …) → **quote it**: `-Color 'Yellow'`.
- `<expr>` = an expression (e.g. `$ln.Color`, `$(if ($val) { 'Yellow' } else { 'DarkGray' })`) → pass **unquoted**: `-Color $ln.Color`.
- `<text>` is copied byte-for-byte, including `` "`n…" `` newlines, `(… + $x + …)` concatenations, and the `•`/`✓`/`■`/`⏸` glyphs.
- Do **not** change any other code, message wording, gate, prompt, or audit. Do **not** leave the word
  `Write-Host` anywhere in either file — if a comment mentions it, reword the comment (the guardrail counts all
  occurrences).

Representative conversions (verbatim examples from the actual code):
```powershell
# before
Write-Host "`n• No active task. /task new <name> or /task switch <name> first.`n" -ForegroundColor Yellow
Write-Host ("`n• Applied step " + $stepNum + ' (' + $written.Count + ' file(s)).') -ForegroundColor Green
Write-Host $ln.Text -ForegroundColor $ln.Color
Write-Host "`nCritique:" -ForegroundColor Cyan
Write-Host ''
Write-Host ("`n• Verify execution " + $(if ($val) { 'ENABLED' } else { 'disabled' }) + " …`n") -ForegroundColor $(if ($val) { 'Yellow' } else { 'DarkGray' })
# after
Write-GenAIOutput -Text "`n• No active task. /task new <name> or /task switch <name> first.`n" -Color 'Yellow'
Write-GenAIOutput -Text ("`n• Applied step " + $stepNum + ' (' + $written.Count + ' file(s)).') -Color 'Green'
Write-GenAIOutput -Text $ln.Text -Color $ln.Color
Write-GenAIOutput -Text "`nCritique:" -Color 'Cyan'
Write-GenAIOutput -Text ''
Write-GenAIOutput -Text ("`n• Verify execution " + $(if ($val) { 'ENABLED' } else { 'disabled' }) + " …`n") -Color $(if ($val) { 'Yellow' } else { 'DarkGray' })
```

- [ ] **Step 4: Run the guardrail + a regression sweep, verify all pass**

Run the Step 2 command → both guardrail tests PASS (0 and 0).
Then run every affected `/task` test file to confirm no behavior regression (they pass **unchanged**, because
`Write-GenAIOutput` delegates to `Write-Host` in the non-TUI test environment, which the existing mocks catch):
```powershell
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.TaskDispatch.Tests.ps1,./tests/Public.TaskStep.Tests.ps1,./tests/Public.TaskVerify.Tests.ps1,./tests/Public.TaskRunAll.Tests.ps1,./tests/Public.TaskPlan.Tests.ps1 -Output Detailed"
```
Expected: all pass. If ANY `/task` test fails, STOP and report it (a conversion changed behavior — do not edit the test).

- [ ] **Step 5: Commit**

```powershell
git add Public/Set-GenAITask.ps1 Private/Invoke-GenAIApplyFromInstruction.ps1 tests/Public.TaskStreaming.Tests.ps1
git commit -m "refactor(task): stream /task output via Write-GenAIOutput (no raw Write-Host)"
```

---

## Task 2: Add `/task` to the interactive-commands list + docs

**Files:** Modify `Public/Start-GenAIChat.ps1`, `CLAUDE.md`.

- [ ] **Step 1: Add `'task'` to the interactive list** — in `Public/Start-GenAIChat.ps1`, change:

```powershell
    $script:genAIInteractiveCommands = @('buildfeature')
```
to:
```powershell
    $script:genAIInteractiveCommands = @('buildfeature', 'task')
```
(No other change. This makes the dispatcher run `/task` uncaptured so its now-`Write-GenAIOutput` output streams
live via `Add-GenAITuiLine`.)

- [ ] **Step 2: CLAUDE.md note** — in the Tasks bullet (or the TUI bullet, wherever `buildfeature`'s
streaming is described), note that `/task`, like `/buildfeature`, runs **uncaptured** in the TUI and streams
its output live via `Write-GenAIOutput` (so `/task run all` progress + diffs render as they happen). Add one
concise sentence; make no other edits.

- [ ] **Step 3: Full Pester suite**

Run `./build.ps1 -Task Test`. Expected: 0 failed (record the count — it should be the prior total + the 2 new guardrail tests).

- [ ] **Step 4: Lint**

Run `./build.ps1 -Task Lint`. Expected: **0 Error-severity**.

- [ ] **Step 5: Commit**

```powershell
git add Public/Start-GenAIChat.ps1 CLAUDE.md
git commit -m "feat(task): run /task uncaptured so its output streams live in the TUI"
```

---

## Self-Review (author checklist — completed)

**Spec coverage:** convert all `/task`-path `Write-Host` → `Write-GenAIOutput` (Task 1, both files, guardrail-enforced 0) → the spec's change #1; add `/task` to `$genAIInteractiveCommands` (Task 2 Step 1) → change #2; CLAUDE.md note (Task 2 Step 2) → change #3; suite-green-no-rewrites verified (Task 1 Step 4) + completeness check (the guardrail test) + on-box streaming verification (post-deploy, out of CI) → the spec's Testing section. No new execution/gates.

**Placeholder scan:** none — the conversion is rule-driven with verbatim examples; every command has an expected result.

**Type consistency:** `Write-GenAIOutput -Text <string> -Color <string>` matches the sink's signature (default `-Text ''`, `-Color 'Gray'`); literal colors quoted, expression colors passed through; message text unchanged. The guardrail test reads the source files via `Select-String … -SimpleMatch` and asserts count `0`. No function signature changes.
