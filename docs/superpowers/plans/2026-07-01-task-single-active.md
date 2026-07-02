# Single-active-task Semantics Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Enforce that at most one Task is `Status='active'` at a time — selecting a non-terminal task makes it the sole active task and auto-pauses the previously-active one; selecting a terminal task only views it.

**Architecture:** All logic folds into the existing single select choke point `Switch-GenAITaskTo` in `Public/Set-GenAITask.ps1` (both `/task new` and `/task switch` route through it). It branches on whether the target is terminal (`done`/`abandoned`): non-terminal → demote every other stored-`active` task to `paused` (audited `auto-paused`) then activate the target; terminal → select for viewing only, status untouched. Pure registry data + audit writes; executes nothing.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer.

## Global Constraints

- **PowerShell 7.6+ only** (`??`, `?.`, ternary welcome). UTF-8, BOM optional — do not churn existing BOMs.
- **No code execution.** This feature writes registry data and audit lines only; nothing is ever run. IL5 golden rule 5 stands.
- **Pure-copy discipline:** never mutate an input task record. Produce new snapshots via `Set-GenAITaskState -Task <t> [-Status <s>] -Now <iso>`; `Switch-GenAITaskTo` must not assign onto its `$Task` parameter.
- **Invariant:** after any `Switch-GenAITaskTo` call, **≤ 1** task on disk has `Status='active'`.
- **Terminal states** are exactly `done` and `abandoned`. Non-terminal = `new`, `paused`, `active`.
- **Audit event name** for an auto-demotion is the exact string `auto-paused` (distinct from a user `pause`).
- `•` (U+2022) is the established bullet glyph in `Write-Host` notices — keep it.
- Each `Public\*.ps1` self-registers its slash command (already done for `/task`; unchanged here).
- **Subagent task commits omit the Co-Authored-By trailer** (plain messages).

---

## File Structure

- `Public/Set-GenAITask.ps1` — MODIFY. Rewrite `Switch-GenAITaskTo` to enforce single-active; drop the now-redundant `$rec.Status = 'active'` line in the `new` subcommand.
- `tests/Public.TaskDispatch.Tests.ps1` — MODIFY. Add five cases covering demotion, terminal view-only, `new`-demotes, the `auto-paused` audit line, and idempotent self-switch.
- `CLAUDE.md` — MODIFY (Task 2). One sentence on single-active added to the Tasks bullet.

---

## Task 1: Single-active enforcement in `Switch-GenAITaskTo` + `/task new` cleanup + tests

**Files:**
- Modify: `Public/Set-GenAITask.ps1` (the `Switch-GenAITaskTo` function, currently ~lines 116-134; and the `new` subcommand line `$rec.Status = 'active'`, currently ~line 55)
- Test: `tests/Public.TaskDispatch.Tests.ps1`

**Interfaces:**
- Consumes (all existing, unchanged signatures):
  - `Get-GenAITaskList [-Root <string>]` → array of task records (hashtables), each with `Name`, `Status`, `LastUsed`, etc. No `-Root` → reads `Get-GenAITaskPath`.
  - `Set-GenAITaskState -Task <hashtable> [-Status <string>] [-Steps <object[]>] -Now <string>` → **new** record copy (pure; input untouched). Omitting `-Status` keeps the input's status.
  - `Save-GenAITask -Task <hashtable> [-Root <string>]` → writes `<Root>\<safe>\task.json`. No `-Root` → `Get-GenAITaskPath`.
  - `Add-GenAITaskAuditRecord -Name <string> -Record <hashtable> [-Root <string>]` → appends one JSON line to `<Root>\<safe>\task-audit.jsonl`; never throws. No `-Root` → `Get-GenAITaskPath`.
- Produces: `Switch-GenAITaskTo -Task <hashtable>` — same signature as today; new behavior is the single-active enforcement described above. Sets `$script:genAITaskActive` to the resulting snapshot.

- [ ] **Step 1: Write the failing tests**

Add these five `It` blocks inside the existing `Describe 'Set-GenAITask (/task)' { ... }` in `tests/Public.TaskDispatch.Tests.ps1` (place them after the existing `'switch activates an existing task'` test). The `BeforeEach` already mocks `Get-GenAITaskPath` → `$script:taskRoot`, mocks `Write-Host`, and nulls `$script:genAITaskActive`.

```powershell
    It 'switch to a non-terminal task activates it and demotes the previously-active task to paused' {
        InModuleScope PowerGenAI {
            $a = New-GenAITaskRecord -Name 'a' -Goal 'ga' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00'
            $a.Status = 'active'
            Save-GenAITask -Root $script:taskRoot -Task $a
            $b = New-GenAITaskRecord -Name 'b' -Goal 'gb' -WorkingDir $TestDrive -Now '2026-06-30T08:00:00'
            $b.Status = 'paused'
            Save-GenAITask -Root $script:taskRoot -Task $b

            Set-GenAITask -CommandInput 'switch b'

            $script:genAITaskActive.Name | Should -Be 'b'
            (Import-GenAITask -Name 'b' -Root $script:taskRoot).Status | Should -Be 'active'
            (Import-GenAITask -Name 'a' -Root $script:taskRoot).Status | Should -Be 'paused'
        }
    }
    It 'switch to a terminal (done) task selects it for viewing and leaves the active task untouched' {
        InModuleScope PowerGenAI {
            $a = New-GenAITaskRecord -Name 'a' -Goal 'ga' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00'
            $a.Status = 'active'
            Save-GenAITask -Root $script:taskRoot -Task $a
            $d = New-GenAITaskRecord -Name 'd' -Goal 'gd' -WorkingDir $TestDrive -Now '2026-06-30T08:00:00'
            $d.Status = 'done'
            Save-GenAITask -Root $script:taskRoot -Task $d

            Set-GenAITask -CommandInput 'switch d'

            $script:genAITaskActive.Name | Should -Be 'd'
            (Import-GenAITask -Name 'd' -Root $script:taskRoot).Status | Should -Be 'done'
            (Import-GenAITask -Name 'a' -Root $script:taskRoot).Status | Should -Be 'active'
        }
    }
    It 'new while another task is active demotes the previous active task to paused' {
        InModuleScope PowerGenAI {
            $a = New-GenAITaskRecord -Name 'a' -Goal 'ga' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00'
            $a.Status = 'active'
            Save-GenAITask -Root $script:taskRoot -Task $a

            $script:pq = [System.Collections.Queue]::new()
            $script:pq.Enqueue('goal for b'); $script:pq.Enqueue(''); $script:pq.Enqueue('')
            Mock Read-GenAIPrompt { $script:pq.Dequeue() }

            Set-GenAITask -CommandInput 'new b'

            $script:genAITaskActive.Name | Should -Be 'b'
            $script:genAITaskActive.Status | Should -Be 'active'
            (Import-GenAITask -Name 'a' -Root $script:taskRoot).Status | Should -Be 'paused'
        }
    }
    It 'writes an auto-paused audit record for the demoted task' {
        InModuleScope PowerGenAI {
            $a = New-GenAITaskRecord -Name 'a' -Goal 'ga' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00'
            $a.Status = 'active'
            Save-GenAITask -Root $script:taskRoot -Task $a
            $b = New-GenAITaskRecord -Name 'b' -Goal 'gb' -WorkingDir $TestDrive -Now '2026-06-30T08:00:00'
            $b.Status = 'paused'
            Save-GenAITask -Root $script:taskRoot -Task $b

            Set-GenAITask -CommandInput 'switch b'

            $safe = ConvertTo-GenAITaskSafeName -Name 'a'
            $auditPath = Join-Path (Join-Path $script:taskRoot $safe) 'task-audit.jsonl'
            (Get-Content -LiteralPath $auditPath -Raw) | Should -Match 'auto-paused'
        }
    }
    It 'switching to the already-active task leaves it active with no spurious demotion' {
        InModuleScope PowerGenAI {
            $a = New-GenAITaskRecord -Name 'a' -Goal 'ga' -WorkingDir $TestDrive -Now '2026-06-30T09:00:00'
            $a.Status = 'active'
            Save-GenAITask -Root $script:taskRoot -Task $a

            Set-GenAITask -CommandInput 'switch a'

            $script:genAITaskActive.Name | Should -Be 'a'
            $script:genAITaskActive.Status | Should -Be 'active'
            (Import-GenAITask -Name 'a' -Root $script:taskRoot).Status | Should -Be 'active'
        }
    }
```

- [ ] **Step 2: Run the tests to verify they fail**

Run:
```powershell
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.TaskDispatch.Tests.ps1 -Output Detailed"
```
Expected: the new demotion/terminal/audit tests FAIL (today `Switch-GenAITaskTo` never changes `Status`, so `a` stays `active` after switching to `b`, and no `auto-paused` line is written). The existing tests still pass. (The idempotent-self-switch test may already pass — that is fine.)

- [ ] **Step 3: Rewrite `Switch-GenAITaskTo` to enforce single-active**

Replace the entire existing `Switch-GenAITaskTo` function in `Public/Set-GenAITask.ps1` with:

```powershell
function Switch-GenAITaskTo {
    <#
    .SYNOPSIS
        Selects the given task as the active task ($script:genAITaskActive); enforces single-active.
    .DESCRIPTION
        Single-active semantics. A NON-terminal target (new/paused/active) becomes the sole active task
        and every OTHER task stored as active is demoted to paused (audited 'auto-paused'); a TERMINAL
        target (done/abandoned) is selected for viewing only - its status is kept and the currently
        active task is left undisturbed. Pure-copy via Set-GenAITaskState (never mutates the input).
        Bumps LastUsed; saves. Does NOT change the host cwd or the active session.
    .PARAMETER Task
        The target task record.
    .EXAMPLE
        Switch-GenAITaskTo -Task $rec
    .NOTES
        PowerShell 7.6+. Lives with Set-GenAITask. No code execution.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Sets in-memory active-task state and persists task records; no code execution.')]
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$Task)
    $now = (Get-Date).ToString('o')
    $terminal = ([string]$Task.Status -in @('done', 'abandoned'))
    if (-not $terminal) {
        foreach ($t in @(Get-GenAITaskList)) {
            if (([string]$t.Status -eq 'active') -and ([string]$t.Name -ne [string]$Task.Name)) {
                $paused = Set-GenAITaskState -Task $t -Status 'paused' -Now $now
                Save-GenAITask -Task $paused
                Add-GenAITaskAuditRecord -Name ([string]$paused.Name) -Record @{ time = $now; event = 'auto-paused'; user = $env:USERNAME; reason = 'another task activated' }
            }
        }
        $snap = Set-GenAITaskState -Task $Task -Status 'active' -Now $now
    } else {
        $snap = Set-GenAITaskState -Task $Task -Now $now
    }
    $script:genAITaskActive = $snap
    Save-GenAITask -Task $snap
}
```

- [ ] **Step 4: Drop the redundant status stamp in the `new` subcommand**

In the `'new'` case of `Set-GenAITask`, delete the line that pre-stamps the status (currently right after the `New-GenAITaskRecord` assignment):

```powershell
            $rec.Status = 'active'
```

The surrounding lines stay:
```powershell
            $rec = New-GenAITaskRecord -Name $name -Goal $goal -WorkingDir ((Resolve-Path -LiteralPath $dir).Path) -VerifyCommand $verify -Model $model -Provider $prov -Role $role -Now $now
            Switch-GenAITaskTo -Task $rec
            Add-GenAITaskAuditRecord -Name $name -Record @{ time = $now; event = 'created'; user = $env:USERNAME; goal = $goal; workingDir = $rec.WorkingDir; verify = $verify }
```
`New-GenAITaskRecord` returns `Status='new'` (non-terminal), so `Switch-GenAITaskTo` now activates it. `$rec.WorkingDir` is still valid for the audit record and the notice.

- [ ] **Step 5: Run the tests to verify they pass**

Run:
```powershell
pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.TaskDispatch.Tests.ps1 -Output Detailed"
```
Expected: PASS — all five new tests and all pre-existing `Set-GenAITask (/task)` tests (including `'new creates, selects, and persists a task'` which asserts `Status = 'active'`, and `'switch activates an existing task'`).

- [ ] **Step 6: Commit**

```powershell
git add Public/Set-GenAITask.ps1 tests/Public.TaskDispatch.Tests.ps1
git commit -m "feat(task): single active task - activate on select, auto-pause the prior"
```

---

## Task 2: Document single-active in CLAUDE.md + full suite + lint

**Files:**
- Modify: `CLAUDE.md` (the Tasks bullet under "## Architecture")

**Interfaces:**
- Consumes: nothing new.
- Produces: nothing new. Documentation + green suite/lint gate only.

- [ ] **Step 1: Add the single-active sentence to the Tasks bullet**

Open `CLAUDE.md`, locate the bullet that begins `- Tasks (orchestrator **sub-project 1**):` under the `## Architecture` heading. It currently ends with the sentence `Active-first then LastUsed-desc listing, mirroring the session store.` Append this sentence immediately after it (same bullet, one space after the period):

```
**At most one task is `active` at a time:** selecting a non-terminal task (via `/task new` or `/task switch`) makes it the sole active task and auto-pauses the previously-active one (audited `auto-paused`); selecting a `done`/`abandoned` task only selects it for viewing and leaves the active task alone.
```

Make no other edits to the bullet or file.

- [ ] **Step 2: Run the full Pester suite**

Run:
```powershell
./build.ps1 -Task Test
```
Expected: the entire suite passes (0 failed). Record the pass count.

- [ ] **Step 3: Run the linter**

Run:
```powershell
./build.ps1 -Task Lint
```
Expected: **0 Error-severity** findings. Pre-existing Warning-severity findings are acceptable (the build fails only on Error). Do not introduce any new Error-severity finding.

- [ ] **Step 4: Commit**

```powershell
git add CLAUDE.md
git commit -m "docs: note single-active task semantics in CLAUDE.md"
```

---

## Self-Review (author checklist — completed)

**Spec coverage:** (1) non-terminal activates + demotes others → Task 1 Step 3 loop + test 1; (2) terminal view-only, active untouched → Task 1 Step 3 `else` branch + test 2; (3) `/task new` demotes prior active → Step 4 cleanup + test 3; (4) `auto-paused` audit event → Step 3 audit call + test 4; (5) idempotent self-switch → `Name -ne` guard + test 5; (6) invariant ≤1 active → enforced by the demote loop, covered by tests 1/3; (7) governance no-execution → no execution sink added; (8) CLAUDE.md note → Task 2. All spec sections map to a task.

**Placeholder scan:** none — every code and test block is complete; every command has an expected result.

**Type consistency:** `Switch-GenAITaskTo -Task <hashtable>` signature unchanged; `Set-GenAITaskState -Status`/`-Now`, `Get-GenAITaskList`, `Save-GenAITask`, `Add-GenAITaskAuditRecord -Name -Record`, `ConvertTo-GenAITaskSafeName -Name`, `Import-GenAITask -Name -Root` all match their definitions in `Private/`. Test seams (`$script:taskRoot`, `Read-GenAIPrompt` queue mock) match the existing `Public.TaskDispatch.Tests.ps1` conventions.
