# Gated AI Distillation (Sub-project C) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a fast model propose candidate memories from the conversation, write none of them without a per-item human `y`, never let a model touch a human-authored fact, and audit every decision.

**Architecture:** Three pure units (prompt builder → response parser → target resolver) under one orchestrator that makes the model call, runs the per-item confirm, writes through Sub-project A's store, and audits. Wired into three triggers: `/memory distill`, pre-compaction in `/compact`, and the deliberate exit path.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer. Spec: `docs/superpowers/specs/2026-07-26-memory-distill-design.md`.

## Global Constraints

- **PowerShell 7.6+ only** (`pwsh`). Never invoke `powershell` (5.1).
- **This sub-project makes the memory feature's first AI call.** It goes through the existing choke point `Invoke-GenAIBuildCall` — never `Invoke-GenAIRestCall`/`Invoke-GenAIStreamCall` directly, and never a hardcoded model or endpoint. The model id comes from `Get-GenAIFastModel`.
- **Five governance invariants. Each needs a test that fails if the invariant is removed:**
  1. **The model's `source` is discarded, not read.** `distilled` is written unconditionally. A model must never be able to label its own output `human`.
  2. **A candidate matching a `source: human` fact is discarded and never presented.**
  3. **Nothing is written without a per-item `y`.** There is no bulk-accept affordance anywhere.
  4. **Every decision is audited** — `accepted`, `declined`, and `error`.
  5. **Exit is never blocked.** A failing or slow distillation at session close logs and exits.
- **Nothing generated is ever executed.** Distillation adds an AI call, not an execution capability.
- **Candidate cap: 5 per run**, enforced in the parser. This is what makes per-item confirmation tolerable.
- **Dedupe threshold: 12** (named constant), deliberately stricter than recall's 6 — a false dedupe match silently discards a real candidate or overwrites the wrong memory.
- **`/compact` distillation runs BEFORE the history is replaced.** Compaction summarizes detail away; distilling afterward extracts from a lossy transcript, which defeats the trigger's purpose.
- **Audit must never throw.** `Add-GenAIMemoryAuditRecord` swallows its own failures — a broken log must not abort or corrupt a write. Mirror `Private/Add-GenAIApplyAuditRecord.ps1`.
- **The full body is never logged.** Accepted bodies live in their memory file; logging declined bodies would copy rejected model text into a second location. Log the one-line `description`.
- **Redaction:** transcript text goes through the existing `Protect-GenAISensitiveText` before the model call.
- **Collection-return convention:** plain `return @(...)`; every call site wraps in `@()`. The leading-comma idiom is banned — it makes `@(f).Count` always 1.
- **Watch PowerShell's scalar collapse:** wrap collection results in `@()`. Four tasks in Sub-project A and several in B hit that bug; one indexed a *character* instead of a line.
- **Case-sensitivity:** a case-sensitive `HashSet[string]` beside case-insensitive PowerShell operators produced **four** separate bugs across A and B. Any new `HashSet` gets an explicit comparer, and any `-eq`/`-contains` on names is deliberate.
- **No `[StringBuilder]::AppendLine()`** in text destined for a file or an anchor-matched string — it emits CRLF on Windows, a bug that shipped and was caught only by Windows CI.
- **Never use a `'C:\...'` literal as a path a test joins onto** — `Join-Path` resolves the drive qualifier and throws `DriveNotFoundException` on macOS/Linux. Roots come from `$TestDrive`. A Windows-style string fed only to a name sanitizer is fine.
- **Never put `<angle brackets>` in a Pester `It` name** — Pester 5.7 parses `<...>` as a data-driven template placeholder and throws.
- **Put `BeforeEach`/`AfterEach` INSIDE a `Describe`**, never at file root — Pester 5.7 rejects root-level setup at discovery, masking the red-phase failure you are trying to observe.
- **Tests:** Pester 5, `InModuleScope PowerGenAI`, **no network** — mock `Invoke-GenAIBuildCall`, as `/buildfeature`'s tests do. No writes outside `$TestDrive`; every store call passes `-Root`.
- **Lint 0 Errors**, **one file per `-Path`** (PSScriptAnalyzer 1.25 rejects comma-separated lists).
- **Full suite:** `pwsh -NoProfile -File ./build.ps1 -Task Test`. Baseline at branch start: **1469 passing, 0 failing.**
- **Commits:** one per task; `git add` BOTH implementation and test files. End the message with the repo's co-author trailer naming the executing model.
- **No new slash command is registered** (`distill` is a `/memory` subcommand), so the `Docs.ReadmeCoverage` / `Docs.HelpCoverage` drift guards will **not** fire. README still must document it — `CLAUDE.md` requires docs in the same change.

## One spec row that is unimplementable as written

The spec's failure table lists "No fast model configured -> report it, audit `error`, write nothing". There is no such state: `Get-GenAIFastModel` returns `$env:GENAI_FAST_MODEL` when set and otherwise falls back to `Get-GenAIDefaultModel`, so a model id is always available. Do **not** write a branch for it. The real failure modes are the ones the plan does implement — the call throwing, and an unparseable envelope — and both are covered by Task 5's tests.

---

### Task 1: `Add-GenAIMemoryAuditRecord`

**Files:**
- Create: `Private/Add-GenAIMemoryAuditRecord.ps1`
- Test: `tests/Private.MemoryAudit.Tests.ps1`

**Interfaces:**
- Consumes: nothing.
- Produces: `Add-GenAIMemoryAuditRecord -Record <hashtable> [-Path <string>] -> <void>` — appends one compact JSON line. Defaults to `<moduleBase>\Logs\memory-audit.jsonl`. **Never throws.**

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryAudit.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Add-GenAIMemoryAuditRecord' {
    BeforeEach { $script:auditPath = Join-Path $TestDrive ((([guid]::NewGuid()).ToString('N')) + '\memory-audit.jsonl') }

    It 'appends one JSON line per record' {
        InModuleScope PowerGenAI -Parameters @{ P = $script:auditPath } {
            param($P)
            Add-GenAIMemoryAuditRecord -Record @{ decision = 'accepted'; name = 'a' } -Path $P
            Add-GenAIMemoryAuditRecord -Record @{ decision = 'declined'; name = 'b' } -Path $P
            $lines = @(Get-Content -LiteralPath $P)
            $lines.Count | Should -Be 2
            ($lines[0] | ConvertFrom-Json).decision | Should -Be 'accepted'
            ($lines[1] | ConvertFrom-Json).name | Should -Be 'b'
        }
    }
    It 'creates the directory when it does not exist' {
        InModuleScope PowerGenAI -Parameters @{ P = $script:auditPath } {
            param($P)
            Test-Path -LiteralPath (Split-Path $P -Parent) | Should -BeFalse
            Add-GenAIMemoryAuditRecord -Record @{ decision = 'accepted' } -Path $P
            Test-Path -LiteralPath $P | Should -BeTrue
        }
    }
    It 'writes one line even for a record with nested values' {
        InModuleScope PowerGenAI -Parameters @{ P = $script:auditPath } {
            param($P)
            Add-GenAIMemoryAuditRecord -Record @{ decision = 'error'; detail = @{ code = 5 } } -Path $P
            @(Get-Content -LiteralPath $P).Count | Should -Be 1
        }
    }
    It 'never throws when the path is unwritable' {
        InModuleScope PowerGenAI {
            # A path whose parent is a FILE cannot be created as a directory.
            $blocker = Join-Path $TestDrive 'blocker.txt'
            Set-Content -LiteralPath $blocker -Value 'x' -Encoding UTF8
            { Add-GenAIMemoryAuditRecord -Record @{ decision = 'accepted' } -Path (Join-Path $blocker 'a.jsonl') } |
                Should -Not -Throw
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryAudit.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Add-GenAIMemoryAuditRecord' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Add-GenAIMemoryAuditRecord.ps1
function Add-GenAIMemoryAuditRecord {
    <#
    .SYNOPSIS
        Appends one JSON line to the memory distillation audit log.
    .DESCRIPTION
        Mirrors Add-GenAIApplyAuditRecord: append-only JSONL at <moduleBase>\Logs\memory-audit.jsonl
        (override with -Path for tests), one compact object per line.

        This function NEVER throws. A distillation audit exists to record what a model proposed and
        what the human decided; a broken or unwritable log must not abort a write the user already
        confirmed, nor corrupt the memory store. Failures are swallowed deliberately.
    .PARAMETER Record
        The audit record. Callers supply timestampUtc, user, model, trigger, name, type, scope,
        disposition, decision, and description.
    .PARAMETER Path
        Override for the log path (tests pass a TestDrive path).
    .EXAMPLE
        Add-GenAIMemoryAuditRecord -Record @{ decision = 'declined'; name = 'x' }
    .NOTES
        PowerShell 7.6+. Private (not exported). Appends to the audit log; never throws.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Appends an audit line; failures are swallowed by design.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Record,
        [string]$Path
    )
    try {
        if ([string]::IsNullOrWhiteSpace($Path)) {
            $moduleBase = Split-Path -Path $PSScriptRoot -Parent
            $Path = Join-Path $moduleBase 'Logs\memory-audit.jsonl'
        }
        $dir = Split-Path -Path $Path -Parent
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Add-Content -Path $Path -Value ($Record | ConvertTo-Json -Depth 6 -Compress) -Encoding utf8
    } catch {
        # Audit must never abort a distillation the user already confirmed.
    }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryAudit.Tests.ps1 -Output Detailed"`
Expected: PASS, 4 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Add-GenAIMemoryAuditRecord.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Add-GenAIMemoryAuditRecord.ps1 tests/Private.MemoryAudit.Tests.ps1
git commit -m "feat(memory): append-only audit log for distillation decisions"
```

---

### Task 2: `ConvertTo-GenAIDistillPrompt`

**Files:**
- Create: `Private/ConvertTo-GenAIDistillPrompt.ps1`
- Test: `tests/Private.DistillPrompt.Tests.ps1`

**Interfaces:**
- Consumes: `Protect-GenAISensitiveText -Text <string> -> <string>` (existing).
- Produces: `ConvertTo-GenAIDistillPrompt -History <object[]> [-Index <string>] [-MaxMessages <int>] [-MaxCandidates <int>] -> <object[]>` — a messages array shaped for `Invoke-GenAIBuildCall` (`@(@{role='system';content=…}, @{role='user';content=…})`). Defaults `MaxMessages = 20`, `MaxCandidates = 5`.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.DistillPrompt.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertTo-GenAIDistillPrompt' {
    It 'returns a system and a user message' {
        InModuleScope PowerGenAI {
            $m = @(ConvertTo-GenAIDistillPrompt -History @(@{ role = 'user'; content = 'the build needs Pester 5' }))
            $m.Count | Should -Be 2
            $m[0].role | Should -Be 'system'
            $m[1].role | Should -Be 'user'
        }
    }
    It 'instructs the model to return JSON with the documented fields' {
        InModuleScope PowerGenAI {
            $m = @(ConvertTo-GenAIDistillPrompt -History @(@{ role = 'user'; content = 'x' }))
            $m[0].content | Should -Match 'json'
            $m[0].content | Should -Match 'candidates'
            $m[0].content | Should -Match 'name'
            $m[0].content | Should -Match 'type'
            $m[0].content | Should -Match 'body'
        }
    }
    It 'names the four allowed types and never mentions a source field' {
        InModuleScope PowerGenAI {
            $m = @(ConvertTo-GenAIDistillPrompt -History @(@{ role = 'user'; content = 'x' }))
            $m[0].content | Should -Match 'user'
            $m[0].content | Should -Match 'project'
            $m[0].content | Should -Match 'feedback'
            $m[0].content | Should -Match 'reference'
            # The model is never invited to set provenance; the store forces it.
            $m[0].content | Should -Not -Match 'source'
        }
    }
    It 'states the candidate cap' {
        InModuleScope PowerGenAI {
            (@(ConvertTo-GenAIDistillPrompt -History @(@{ role = 'user'; content = 'x' }) -MaxCandidates 5))[0].content |
                Should -Match '5'
        }
    }
    It 'includes the transcript with roles' {
        InModuleScope PowerGenAI {
            $m = @(ConvertTo-GenAIDistillPrompt -History @(
                @{ role = 'user'; content = 'ALPHA-TEXT' }
                @{ role = 'assistant'; content = 'BRAVO-TEXT' }
            ))
            $m[1].content | Should -Match 'ALPHA-TEXT'
            $m[1].content | Should -Match 'BRAVO-TEXT'
        }
    }
    It 'keeps only the last MaxMessages messages' {
        InModuleScope PowerGenAI {
            $hist = 1..30 | ForEach-Object { @{ role = 'user'; content = "msg$_" } }
            $m = @(ConvertTo-GenAIDistillPrompt -History $hist -MaxMessages 5)
            $m[1].content | Should -Match 'msg30'
            $m[1].content | Should -Not -Match 'msg1\b'
        }
    }
    It 'redacts secrets before they reach the model' {
        InModuleScope PowerGenAI {
            $m = @(ConvertTo-GenAIDistillPrompt -History @(@{ role = 'user'; content = 'password: hunter2' }))
            $m[1].content | Should -Match 'REDACTED'
            $m[1].content | Should -Not -Match 'hunter2'
        }
    }
    It 'includes the existing index when given, so known facts are not re-proposed' {
        InModuleScope PowerGenAI {
            $m = @(ConvertTo-GenAIDistillPrompt -History @(@{ role = 'user'; content = 'x' }) -Index 'KNOWN-INDEX-TEXT')
            $m[1].content | Should -Match 'KNOWN-INDEX-TEXT'
        }
    }
    It 'tolerates an empty history without throwing' {
        InModuleScope PowerGenAI {
            { ConvertTo-GenAIDistillPrompt -History @() } | Should -Not -Throw
            @(ConvertTo-GenAIDistillPrompt -History @()).Count | Should -Be 2
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.DistillPrompt.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'ConvertTo-GenAIDistillPrompt' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/ConvertTo-GenAIDistillPrompt.ps1
function ConvertTo-GenAIDistillPrompt {
    <#
    .SYNOPSIS
        Builds the fast-model prompt that extracts candidate memories from a conversation.
    .DESCRIPTION
        Pure helper (no I/O, no model call). Takes the last -MaxMessages messages, runs each through
        Protect-GenAISensitiveText so credentials in the transcript are redacted before leaving for
        the model, and asks for a JSON envelope of at most -MaxCandidates candidates.

        The prompt deliberately never mentions a 'source' field: provenance is forced to 'distilled'
        by the store layer, and inviting the model to express it would create a field a model could
        try to set to 'human'.

        Optionally embeds the existing memory index so the model can avoid re-proposing known facts -
        a cheap first-pass dedupe. The authoritative dedupe is Resolve-GenAIDistillTarget.
    .PARAMETER History
        Conversation messages, each with 'role' and 'content'.
    .PARAMETER Index
        The rendered memory index (Format-GenAIMemoryIndex output), or empty.
    .PARAMETER MaxMessages
        How many trailing messages to include (default 20).
    .PARAMETER MaxCandidates
        The cap stated to the model (default 5). Enforced again when parsing.
    .EXAMPLE
        ConvertTo-GenAIDistillPrompt -History $script:genAIChatHistory -Index $script:GenAIMemoryIndex
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [AllowEmptyCollection()][object[]]$History = @(),
        [AllowEmptyString()][string]$Index = '',
        [int]$MaxMessages = 20,
        [int]$MaxCandidates = 5
    )

    $sys = @(
        "You extract durable facts worth remembering from a conversation."
        "Return JSON only, no prose, shaped exactly: {""candidates"":[{""name"":"""",""description"":"""",""type"":"""",""body"":"""",""triggers"":[]}]}"
        "type must be exactly one of: user, project, feedback, reference."
        "  user      - a durable fact about the person (role, preferences)."
        "  project   - a fact about this codebase or repository."
        "  feedback  - guidance the person gave about how to work."
        "  reference - a pointer to an external resource."
        "name is a short kebab-case slug. description is one line. body is the fact in full."
        "triggers is a few lowercase keywords someone would use when this fact is relevant."
        "Return at most $MaxCandidates candidates, fewer is better."
        "Only include facts that will still matter in a later session. Skip anything transient,"
        "anything already listed as known, and anything you are not confident about."
        "If nothing qualifies, return {""candidates"":[]}."
    ) -join "`n"

    $lines = [System.Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrWhiteSpace($Index)) {
        $lines.Add("Already known (do not re-propose these):")
        $lines.Add((Protect-GenAISensitiveText -Text $Index))
        $lines.Add('')
    }
    $lines.Add("Conversation:")
    $recent = @($History)
    if ($recent.Count -gt $MaxMessages) { $recent = @($recent[($recent.Count - $MaxMessages)..($recent.Count - 1)]) }
    foreach ($m in $recent) {
        $role = [string]$m.role
        $text = Protect-GenAISensitiveText -Text ([string]$m.content)
        $lines.Add("[$role] $text")
    }

    return @(
        @{ role = 'system'; content = $sys }
        @{ role = 'user'; content = ($lines -join "`n") }
    )
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.DistillPrompt.Tests.ps1 -Output Detailed"`
Expected: PASS, 9 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/ConvertTo-GenAIDistillPrompt.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/ConvertTo-GenAIDistillPrompt.ps1 tests/Private.DistillPrompt.Tests.ps1
git commit -m "feat(memory): build the redacted distillation extraction prompt"
```

---

### Task 3: `ConvertFrom-GenAIDistillResponse`

**Files:**
- Create: `Private/ConvertFrom-GenAIDistillResponse.ps1`
- Test: `tests/Private.DistillResponse.Tests.ps1`

**Interfaces:**
- Consumes: `ConvertTo-GenAISessionSafeName -Name <string> -> <string>` (existing; keeps Unicode letters/digits, replaces others with `-`, falls back to `'session'` when empty).
- Produces: `ConvertFrom-GenAIDistillResponse -Text <string> [-MaxCandidates <int>] -> @{ Candidates = <object[]>; Error = <string> }`. Each candidate is `@{ Name; Description; Type; Body; Triggers }` — **no `Source` key**, because Task 5 sets it. Never throws.

**This is invariant 1's home.** A `source` field in the envelope must be dropped, not honoured.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.DistillResponse.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:good = '{"candidates":[{"name":"pester-5","description":"suite needs 5","type":"project","body":"bootstrap pulls 6","triggers":["pester","test"]}]}'
}

Describe 'ConvertFrom-GenAIDistillResponse' {
    It 'parses a well-formed envelope' {
        InModuleScope PowerGenAI -Parameters @{ T = $script:good } {
            param($T)
            $r = ConvertFrom-GenAIDistillResponse -Text $T
            $r.Error | Should -BeNullOrEmpty
            @($r.Candidates).Count | Should -Be 1
            $c = @($r.Candidates)[0]
            $c.Name        | Should -Be 'pester-5'
            $c.Description | Should -Be 'suite needs 5'
            $c.Type        | Should -Be 'project'
            $c.Body        | Should -Be 'bootstrap pulls 6'
            @($c.Triggers).Count | Should -Be 2
        }
    }
    It 'tolerates a fenced code block around the JSON' {
        InModuleScope PowerGenAI -Parameters @{ T = $script:good } {
            param($T)
            $r = ConvertFrom-GenAIDistillResponse -Text ("```json`n" + $T + "`n```")
            @($r.Candidates).Count | Should -Be 1
        }
    }
    It 'DISCARDS a source field supplied by the model' {
        InModuleScope PowerGenAI {
            $t = '{"candidates":[{"name":"n","description":"d","type":"user","body":"b","source":"human"}]}'
            $c = @((ConvertFrom-GenAIDistillResponse -Text $t).Candidates)[0]
            $c.ContainsKey('Source') | Should -BeFalse
        }
    }
    It 'rejects a candidate with an unknown type but keeps the valid ones' {
        InModuleScope PowerGenAI {
            $t = '{"candidates":[{"name":"a","description":"d","type":"episodic","body":"b"},{"name":"c","description":"d","type":"user","body":"b"}]}'
            $names = @((ConvertFrom-GenAIDistillResponse -Text $t).Candidates | ForEach-Object { $_.Name })
            $names | Should -Contain 'c'
            $names | Should -Not -Contain 'a'
        }
    }
    It 'drops a candidate with no body or no name' {
        InModuleScope PowerGenAI {
            $t = '{"candidates":[{"name":"","description":"d","type":"user","body":"b"},{"name":"n","description":"d","type":"user","body":"  "}]}'
            @((ConvertFrom-GenAIDistillResponse -Text $t).Candidates).Count | Should -Be 0
        }
    }
    It 'safe-names and lowercases the model-supplied name' {
        InModuleScope PowerGenAI {
            $t = '{"candidates":[{"name":"../Evil Name!","description":"d","type":"user","body":"b"}]}'
            $n = @((ConvertFrom-GenAIDistillResponse -Text $t).Candidates)[0].Name
            $n | Should -Match '^[a-z0-9-]+$'
            $n | Should -Not -Match '\.\.'
            $n | Should -Not -Match '/'
        }
    }
    It 'caps the candidate count' {
        InModuleScope PowerGenAI {
            $items = (1..20 | ForEach-Object { '{"name":"n' + $_ + '","description":"d","type":"user","body":"b"}' }) -join ','
            $r = ConvertFrom-GenAIDistillResponse -Text ('{"candidates":[' + $items + ']}') -MaxCandidates 5
            @($r.Candidates).Count | Should -Be 5
        }
    }
    It 'reports an error and zero candidates for unparseable text' {
        InModuleScope PowerGenAI {
            $r = ConvertFrom-GenAIDistillResponse -Text 'I think you should remember that...'
            @($r.Candidates).Count | Should -Be 0
            $r.Error | Should -Not -BeNullOrEmpty
        }
    }
    It 'returns zero candidates and no error for an explicitly empty envelope' {
        InModuleScope PowerGenAI {
            $r = ConvertFrom-GenAIDistillResponse -Text '{"candidates":[]}'
            @($r.Candidates).Count | Should -Be 0
            $r.Error | Should -BeNullOrEmpty
        }
    }
    It 'never throws on empty or null-ish input' {
        InModuleScope PowerGenAI {
            { ConvertFrom-GenAIDistillResponse -Text '' } | Should -Not -Throw
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.DistillResponse.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'ConvertFrom-GenAIDistillResponse' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/ConvertFrom-GenAIDistillResponse.ps1
function ConvertFrom-GenAIDistillResponse {
    <#
    .SYNOPSIS
        Parses and validates the fast model's candidate-memory envelope.
    .DESCRIPTION
        Pure helper (no I/O). Strips an optional code fence, parses the JSON, and validates each
        candidate. Returns @{ Candidates; Error } and NEVER throws - a malformed envelope yields zero
        candidates plus an Error string, so the caller audits an error rather than writing a partial.

        Validation is deliberately strict, because these values become a file on disk and then text in
        every later prompt:
        - 'type' must be user|project|feedback|reference; an invalid candidate is dropped, not coerced.
        - 'name' is re-derived through ConvertTo-GenAISessionSafeName and lowercased, so a model cannot
          choose a path-hostile name ('../escape') or a degenerate one.
        - A 'source' field in the envelope is DISCARDED, never read. Provenance is set by the store
          layer, so a model cannot label its own output as human-authored.
        - At most -MaxCandidates are returned, bounding a model that ignores the instruction.
    .PARAMETER Text
        The model's raw reply.
    .PARAMETER MaxCandidates
        Maximum candidates to return (default 5).
    .EXAMPLE
        $r = ConvertFrom-GenAIDistillResponse -Text $reply
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [int]$MaxCandidates = 5
    )

    $out = @{ Candidates = @(); Error = '' }
    $t = ([string]$Text).Trim()
    if ([string]::IsNullOrWhiteSpace($t)) { $out.Error = 'Empty distillation response.'; return $out }
    if ($t -match '(?s)^```[a-zA-Z]*\s*(.*?)\s*```$') { $t = $Matches[1].Trim() }

    try { $obj = $t | ConvertFrom-Json } catch {
        $out.Error = "Distillation response is not valid JSON: $($_.Exception.Message)"
        return $out
    }
    if ($null -eq $obj.candidates) { $out.Error = "Distillation response has no 'candidates' array."; return $out }

    $valid = [System.Collections.Generic.List[object]]::new()
    foreach ($c in @($obj.candidates)) {
        if ($valid.Count -ge $MaxCandidates) { break }
        $type = ([string]$c.type).Trim().ToLowerInvariant()
        if ($type -notin @('user', 'project', 'feedback', 'reference')) { continue }
        $body = ([string]$c.body).Trim()
        if ([string]::IsNullOrWhiteSpace($body)) { continue }
        $rawName = ([string]$c.name).Trim()
        if ([string]::IsNullOrWhiteSpace($rawName)) { continue }
        $name = (ConvertTo-GenAISessionSafeName -Name $rawName).ToLowerInvariant()
        # NOTE: any $c.source is intentionally not read here - see .DESCRIPTION.
        $valid.Add(@{
            Name        = $name
            Description = ([string]$c.description).Trim()
            Type        = $type
            Body        = $body
            Triggers    = @(@($c.triggers) | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() } | Where-Object { $_ })
        })
    }
    $out.Candidates = @($valid)
    return $out
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.DistillResponse.Tests.ps1 -Output Detailed"`
Expected: PASS, 10 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/ConvertFrom-GenAIDistillResponse.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/ConvertFrom-GenAIDistillResponse.ps1 tests/Private.DistillResponse.Tests.ps1
git commit -m "feat(memory): parse and validate distillation candidates (model source discarded)"
```

---

### Task 4: `Resolve-GenAIDistillTarget`

**Files:**
- Create: `Private/Resolve-GenAIDistillTarget.ps1`
- Test: `tests/Private.DistillTarget.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIMemoryTokenSet -Text <string> -> <string[]>` and `Get-GenAIMemoryScore -Memory <hashtable> -UserTokens <string[]> -AssistantTokens <string[]> -> <int>` (both from Sub-project B; `Get-GenAIMemoryScore` takes a `[hashtable]`).
- Produces: `Resolve-GenAIDistillTarget -Candidate <hashtable> -Memories <object[]> [-Threshold <int>] -> @{ Disposition = 'new'|'update'|'discard'; Target = <object>|$null; Score = <int> }`. Default `Threshold = 12`.

**This is invariant 2's home.** A match against a `source: human` fact returns `discard`.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.DistillTarget.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:cand = @{
        Name = 'pester-pin'; Description = 'the suite needs pester five not six'
        Type = 'project'; Body = 'bootstrap installs pester six and discovery breaks badly'
        Triggers = @('pester', 'bootstrap', 'discovery')
    }
}

Describe 'Resolve-GenAIDistillTarget' {
    It 'returns new when there are no memories' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $r = Resolve-GenAIDistillTarget -Candidate $C -Memories @()
            $r.Disposition | Should -Be 'new'
            $r.Target | Should -BeNullOrEmpty
        }
    }
    It 'returns new when nothing scores above the threshold' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $unrelated = @(@{ Name = 'k8s'; Description = 'kubernetes helm charts'; Triggers = @('helm'); Body = 'unrelated entirely'; Source = 'distilled' })
            (Resolve-GenAIDistillTarget -Candidate $C -Memories $unrelated).Disposition | Should -Be 'new'
        }
    }
    It 'DISCARDS when the best match is a human-authored fact' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $human = @(@{ Name = 'pester-pin'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'bootstrap installs pester six and discovery breaks badly'; Source = 'human' })
            $r = Resolve-GenAIDistillTarget -Candidate $C -Memories $human
            $r.Disposition | Should -Be 'discard'
        }
    }
    It 'returns update when the best match is a distilled fact' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $dist = @(@{ Name = 'pester-pin'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'bootstrap installs pester six and discovery breaks badly'; Source = 'distilled' })
            $r = Resolve-GenAIDistillTarget -Candidate $C -Memories $dist
            $r.Disposition | Should -Be 'update'
            $r.Target.Name | Should -Be 'pester-pin'
        }
    }
    It 'prefers the highest-scoring match when several are above the threshold' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $mem = @(
                @{ Name = 'weak'; Description = 'pester'; Triggers = @('pester'); Body = 'x'; Source = 'distilled' }
                @{ Name = 'strong'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'bootstrap installs pester six and discovery breaks badly'; Source = 'distilled' }
            )
            (Resolve-GenAIDistillTarget -Candidate $C -Memories $mem).Target.Name | Should -Be 'strong'
        }
    }
    It 'treats a missing Source as human, the safer default' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $noSource = @(@{ Name = 'pester-pin'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'bootstrap installs pester six and discovery breaks badly' })
            (Resolve-GenAIDistillTarget -Candidate $C -Memories $noSource).Disposition | Should -Be 'discard'
        }
    }
    It 'matches Source case-insensitively' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $dist = @(@{ Name = 'pester-pin'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'bootstrap installs pester six and discovery breaks badly'; Source = 'DISTILLED' })
            (Resolve-GenAIDistillTarget -Candidate $C -Memories $dist).Disposition | Should -Be 'update'
        }
    }
    It 'reports the score it used' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $dist = @(@{ Name = 'pester-pin'; Description = 'the suite needs pester five not six'; Triggers = @('pester','bootstrap','discovery'); Body = 'bootstrap installs pester six and discovery breaks badly'; Source = 'distilled' })
            (Resolve-GenAIDistillTarget -Candidate $C -Memories $dist).Score | Should -BeGreaterThan 11
        }
    }
    It 'accepts a PSCustomObject memory record without throwing' {
        InModuleScope PowerGenAI -Parameters @{ C = $script:cand } {
            param($C)
            $obj = @([pscustomobject]@{ Name = 'pester-pin'; Description = 'pester'; Triggers = @('pester'); Body = 'x'; Source = 'distilled' })
            { Resolve-GenAIDistillTarget -Candidate $C -Memories $obj } | Should -Not -Throw
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.DistillTarget.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Resolve-GenAIDistillTarget' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Resolve-GenAIDistillTarget.ps1
function Resolve-GenAIDistillTarget {
    <#
    .SYNOPSIS
        Decides whether a distillation candidate is new, an update, or a duplicate to discard.
    .DESCRIPTION
        Pure helper (no I/O). Scores every existing memory against the candidate's own text using
        Sub-project B's Get-GenAIMemoryScore, and takes the highest scorer above -Threshold as the
        match. Then:

          match is source 'human'     -> 'discard'  (a model may never alter a human-authored fact)
          match is source 'distilled' -> 'update'
          nothing above the threshold -> 'new'

        A record with NO Source is treated as 'human' - the safer default, since mislabelling a human
        fact as distilled would let a model overwrite it.

        The threshold defaults to 12, deliberately stricter than recall's 6: recall's false positive
        costs some prompt tokens, but a false dedupe match either silently discards a real candidate
        or overwrites the wrong memory.

        Name matching was rejected as the mechanism: a duplicate the model phrases differently derives
        a different name and would slip through as new - exactly the case dedupe exists to catch.
    .PARAMETER Candidate
        A candidate from ConvertFrom-GenAIDistillResponse.
    .PARAMETER Memories
        Existing records (typically $script:GenAIMemory).
    .PARAMETER Threshold
        Minimum score to count as the same fact (default 12).
    .EXAMPLE
        Resolve-GenAIDistillTarget -Candidate $c -Memories @($script:GenAIMemory)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Candidate,
        [AllowEmptyCollection()][object[]]$Memories = @(),
        [int]$Threshold = 12
    )

    $text = (@(
        [string]$Candidate.Name
        [string]$Candidate.Description
        [string]$Candidate.Body
        (@($Candidate.Triggers) -join ' ')
    ) -join ' ')
    $tokens = @(Get-GenAIMemoryTokenSet -Text $text)

    $toHashtable = {
        param($r)
        if ($r -is [hashtable]) { return $r }
        $h = @{}
        foreach ($p in @($r.PSObject.Properties)) { $h[$p.Name] = $p.Value }
        return $h
    }

    $bestScore = -1
    $best = $null
    foreach ($m in @($Memories)) {
        if (-not $m) { continue }
        $h = & $toHashtable $m
        $s = Get-GenAIMemoryScore -Memory $h -UserTokens $tokens -AssistantTokens @()
        if ($s -gt $bestScore) { $bestScore = [int]$s; $best = $m }
    }

    if ($null -eq $best -or $bestScore -lt $Threshold) {
        return @{ Disposition = 'new'; Target = $null; Score = [int][Math]::Max(0, $bestScore) }
    }

    $src = ([string](& $toHashtable $best).Source).Trim()
    if ($src -ieq 'distilled') {
        return @{ Disposition = 'update'; Target = $best; Score = $bestScore }
    }
    # 'human', or absent/unknown - treat as human and refuse to touch it.
    return @{ Disposition = 'discard'; Target = $best; Score = $bestScore }
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.DistillTarget.Tests.ps1 -Output Detailed"`
Expected: PASS, 9 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Resolve-GenAIDistillTarget.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Resolve-GenAIDistillTarget.ps1 tests/Private.DistillTarget.Tests.ps1
git commit -m "feat(memory): resolve a candidate to new/update/discard, never touching human facts"
```

---

### Task 5: `Invoke-GenAIMemoryDistill` — the orchestrator

**Files:**
- Create: `Private/Invoke-GenAIMemoryDistill.ps1`
- Test: `tests/Private.MemoryDistill.Tests.ps1`

**Interfaces:**
- Consumes: `ConvertTo-GenAIDistillPrompt`, `ConvertFrom-GenAIDistillResponse`, `Resolve-GenAIDistillTarget`, `Add-GenAIMemoryAuditRecord` (Tasks 1–4); plus existing `Invoke-GenAIBuildCall -Messages <object[]> [-Model] [-Temperature] [-MaxTokens] -> <string>`, `Get-GenAIFastModel`, `Resolve-GenAIMemoryScope -Type <string> [-Override <string>]`, `Save-GenAIMemory -Memory <hashtable> -Scope <string> [-WorkingDir] [-Root]`, `Import-GenAIMemoryStore [-WorkingDir] [-Root]`, `Read-GenAIPrompt -Prompt <string>`, `Write-GenAIOutput -Text <string> -Color <string>`.
- Produces: `Invoke-GenAIMemoryDistill -Trigger <string> [-Root <string>] [-AuditPath <string>] -> <int>` — the number of memories written. `-Trigger` is `distill`, `compact`, or `close` and is recorded in the audit.

**This is where invariants 1, 3 and 4 land:** `Source = 'distilled'` is written here unconditionally; nothing is written without a per-item `y`; and accepted/declined/error are all audited.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryDistill.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAIMemoryDistill' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:dRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $script:dAudit = Join-Path $script:dRoot 'memory-audit.jsonl'
            $script:genAISessionWorkingDir = 'C:\w'
            $script:GenAIMemory = @()
            $script:GenAIMemoryIndex = ''
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'the suite needs pester 5' })
            Mock Write-GenAIOutput { }
            Mock Write-Host { }
        }
    }

    It 'writes an accepted candidate with source distilled, never the model-supplied source' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"needs 5","type":"project","body":"bootstrap pulls 6","source":"human"}]}' }
            Mock Read-GenAIPrompt { 'y' }
            $n = Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit
            $n | Should -Be 1
            $m = @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w')
            $m.Count | Should -Be 1
            $m[0].Source | Should -Be 'distilled'
        }
    }
    It 'writes nothing when the user declines' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"needs 5","type":"project","body":"b"}]}' }
            Mock Read-GenAIPrompt { 'n' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w').Count | Should -Be 0
        }
    }
    It 'audits a decline' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"needs 5","type":"project","body":"b"}]}' }
            Mock Read-GenAIPrompt { 'n' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Out-Null
            $rec = @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json })
            @($rec | Where-Object { $_.decision -eq 'declined' }).Count | Should -Be 1
        }
    }
    It 'audits an error and writes nothing when the model reply is unparseable' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { 'I suggest you remember the build thing' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w').Count | Should -Be 0
            @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.decision -eq 'error' }).Count | Should -Be 1
        }
    }
    It 'audits an error and does not throw when the model call itself throws' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { throw 'gateway exploded' }
            Mock Read-GenAIPrompt { 'y' }
            { Invoke-GenAIMemoryDistill -Trigger 'close' -Root $script:dRoot -AuditPath $script:dAudit } | Should -Not -Throw
            @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.decision -eq 'error' }).Count | Should -Be 1
        }
    }
    It 'never presents a candidate that duplicates a human fact' {
        InModuleScope PowerGenAI {
            Save-GenAIMemory -Root $script:dRoot -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'pester-5'; Description = 'the suite needs pester five not six'; Type = 'project'
                Triggers = @('pester','bootstrap','discovery'); Source = 'human'
                Created = 'c'; Updated = 'u'; Body = 'bootstrap installs pester six and discovery breaks badly'
            } | Out-Null
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"the suite needs pester five not six","type":"project","body":"bootstrap installs pester six and discovery breaks badly","triggers":["pester","bootstrap","discovery"]}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            Should -Not -Invoke Read-GenAIPrompt
        }
    }
    It 'refreshes the cache so an accepted fact reaches the prompt immediately' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"cache-check","description":"desc","type":"project","body":"b"}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Out-Null
            $script:GenAIMemoryIndex | Should -Match 'cache-check'
        }
    }
    It 'uses the fast model, through the build choke point' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[]}' }
            Mock Get-GenAIFastModel { 'fast-model-x' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Out-Null
            Should -Invoke Invoke-GenAIBuildCall -ParameterFilter { $Model -eq 'fast-model-x' } -Times 1
        }
    }
    It 'says so and audits nothing when there are no candidates' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            Test-Path -LiteralPath $script:dAudit | Should -BeFalse
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryDistill.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Invoke-GenAIMemoryDistill' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Invoke-GenAIMemoryDistill.ps1
function Invoke-GenAIMemoryDistill {
    <#
    .SYNOPSIS
        Asks the fast model for candidate memories and writes the ones the user confirms.
    .DESCRIPTION
        The model proposes, the human ratifies, everything is logged - the same shape as
        /buildfeature. Steps: build a redacted prompt, call the fast model through
        Invoke-GenAIBuildCall, parse and validate the envelope, resolve each candidate to
        new/update/discard, then ask per item and write only on 'y'.

        Governance properties enforced here:
        - Source is written as 'distilled' unconditionally and is never taken from the model.
        - A candidate that duplicates a source 'human' fact is discarded WITHOUT being shown, so the
          user is never invited to approve a model edit of their own writing.
        - There is no bulk-accept path. Every written memory required its own keystroke.
        - accepted, declined and error are all audited. Errors never throw to the caller, so a
          session-close trigger can never block exit.

        An 'update' preserves the target's Created and refreshes Updated, and its prompt shows the
        existing body next to the proposed one - 'replace this with that' is not judgeable from the
        new text alone.
    .PARAMETER Trigger
        'distill', 'compact', or 'close' - recorded in the audit so the log shows what prompted it.
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .PARAMETER AuditPath
        Override for the audit log path (tests pass a TestDrive path).
    .EXAMPLE
        Invoke-GenAIMemoryDistill -Trigger 'distill'
    .NOTES
        PowerShell 7.6+. Private (not exported). Makes ONE fast-model call; writes only confirmed
        memories; never throws.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Writes only memories the user confirmed per item; audited.')]
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory = $true)][ValidateSet('distill', 'compact', 'close')][string]$Trigger,
        [string]$Root,
        [string]$AuditPath
    )

    $wd = [string]$script:genAISessionWorkingDir
    $model = Get-GenAIFastModel
    $written = 0

    $audit = {
        param($decision, $cand, $disposition, $scope, $detail)
        Add-GenAIMemoryAuditRecord -Path $AuditPath -Record @{
            timestampUtc = (Get-Date).ToUniversalTime().ToString('o')
            user         = $env:USERNAME
            model        = $model
            trigger      = $Trigger
            name         = [string]$cand.Name
            type         = [string]$cand.Type
            scope        = [string]$scope
            disposition  = [string]$disposition
            decision     = [string]$decision
            description  = [string]$cand.Description
            detail       = [string]$detail
        }
    }

    # 1. Ask the model.
    try {
        $messages = @(ConvertTo-GenAIDistillPrompt -History @($script:genAIChatHistory) -Index ([string]$script:GenAIMemoryIndex))
        $reply = [string](Invoke-GenAIBuildCall -Messages $messages -Model $model -Temperature 0.2 -MaxTokens 2000)
    } catch {
        Write-GenAIOutput -Text ("  Distillation failed: " + $_.Exception.Message) -Color 'notice-warn'
        & $audit 'error' @{} '' '' $_.Exception.Message
        return 0
    }

    # 2. Parse and validate.
    $parsed = ConvertFrom-GenAIDistillResponse -Text $reply
    if (-not [string]::IsNullOrWhiteSpace([string]$parsed.Error)) {
        Write-GenAIOutput -Text ("  Distillation returned nothing usable: " + [string]$parsed.Error) -Color 'notice-warn'
        & $audit 'error' @{} '' '' ([string]$parsed.Error)
        return 0
    }

    # 3. Resolve dispositions; human duplicates are dropped before the user ever sees them.
    $offers = [System.Collections.Generic.List[object]]::new()
    foreach ($c in @($parsed.Candidates)) {
        $r = Resolve-GenAIDistillTarget -Candidate $c -Memories @($script:GenAIMemory)
        if ([string]$r.Disposition -eq 'discard') { continue }
        $offers.Add([pscustomobject]@{ Candidate = $c; Disposition = [string]$r.Disposition; Target = $r.Target })
    }
    if ($offers.Count -eq 0) {
        Write-GenAIOutput -Text '  Nothing new worth remembering from this conversation.' -Color 'notice-dim'
        return 0
    }

    # 4. Per item, one keystroke each. No bulk accept.
    $i = 0
    foreach ($o in $offers) {
        $i++
        $c = $o.Candidate
        $scope = Resolve-GenAIMemoryScope -Type ([string]$c.Type)
        $verb = if ($o.Disposition -eq 'update') { 'Update' } else { 'Write' }
        Write-GenAIOutput -Text ("`n  Candidate $i/$($offers.Count)  ($([string]$c.Type), $scope scope, $($o.Disposition))") -Color 'heading'
        Write-GenAIOutput -Text ("    name: " + [string]$c.Name) -Color 'text'
        Write-GenAIOutput -Text ("    " + [string]$c.Body) -Color 'text'
        if ($o.Disposition -eq 'update') {
            Write-GenAIOutput -Text ("    replaces: " + [string]$o.Target.Body) -Color 'notice-dim'
        }
        $ans = Read-GenAIPrompt -Prompt "$verb this memory? (y/N) "
        if ([string]$ans -notmatch '^(y|yes)$') {
            & $audit 'declined' $c $o.Disposition $scope ''
            continue
        }

        $now = (Get-Date).ToString('s')
        $created = if ($o.Disposition -eq 'update' -and $o.Target) { [string]$o.Target.Created } else { $now }
        $memory = @{
            Name = [string]$c.Name; Description = [string]$c.Description; Type = [string]$c.Type
            Triggers = @($c.Triggers)
            Source = 'distilled'   # NEVER from the model - see .DESCRIPTION
            Created = $created; Updated = $now; Body = [string]$c.Body
        }
        try {
            Save-GenAIMemory -Memory $memory -Scope $scope -WorkingDir $wd -Root $Root | Out-Null
            $written++
            & $audit 'accepted' $c $o.Disposition $scope ''
        } catch {
            & $audit 'error' $c $o.Disposition $scope $_.Exception.Message
        }
    }

    if ($written -gt 0) {
        Import-GenAIMemoryStore -WorkingDir $wd -Root $Root
        Write-GenAIOutput -Text ("`n  Remembered $written new fact(s) (source: distilled).`n") -Color 'notice-info'
    }
    return [int]$written
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryDistill.Tests.ps1 -Output Detailed"`
Expected: PASS, 9 tests.

- [ ] **Step 5: Run the full suite**

Run: `pwsh -NoProfile -File ./build.ps1 -Task Test`
Expected: green, no regressions.

- [ ] **Step 6: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Invoke-GenAIMemoryDistill.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Invoke-GenAIMemoryDistill.ps1 tests/Private.MemoryDistill.Tests.ps1
git commit -m "feat(memory): gated distillation orchestrator (per-item confirm, audited, distilled-only)"
```

---

### Task 6: `/memory distill` subcommand

**Files:**
- Modify: `Public/Set-GenAIMemory.ps1` (add a `distill` case to the existing `switch ($verb)`)
- Test: append to `tests/Public.Memory.Tests.ps1`

**Interfaces:**
- Consumes: `Invoke-GenAIMemoryDistill -Trigger <string> [-Root] [-AuditPath] -> <int>` (Task 5).
- Produces: `/memory distill` reachable through the registered command.

**Note:** `/memory` is already registered, so **no new slash command** is added and the docs drift guards will not fire. README still needs the row (Task 8).

- [ ] **Step 1: Write the failing test** (append inside the existing `Describe` in `tests/Public.Memory.Tests.ps1`)

```powershell
    It 'routes the distill subcommand to the distiller' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            Mock Invoke-GenAIMemoryDistill { 1 }
            Set-GenAIMemory -CommandInput 'distill' -Root $R
            Should -Invoke Invoke-GenAIMemoryDistill -ParameterFilter { $Trigger -eq 'distill' } -Times 1
        }
    }
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Memory.Tests.ps1 -Output Detailed"`
Expected: the new test FAILS — `distill` currently falls through to the usage message and `Invoke-GenAIMemoryDistill` is never called.

- [ ] **Step 3: Add the subcommand**

In `Public/Set-GenAIMemory.ps1`, add this case to the `switch ($verb)` block, immediately before the `default` case:

```powershell
        'distill' {
            # The model proposes; each candidate needs its own y. See Invoke-GenAIMemoryDistill.
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $Root | Out-Null
            return
        }
```

Then update the function's `.DESCRIPTION` and the `Register-GenAISlashCommand -Description` string to include `distill`, and add `distill` to the usage line in the `default` case.

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Memory.Tests.ps1 -Output Detailed"`
Expected: PASS, all tests in the file.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Public/Set-GenAIMemory.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Public/Set-GenAIMemory.ps1 tests/Public.Memory.Tests.ps1
git commit -m "feat(memory): /memory distill subcommand"
```

---

### Task 7: automatic triggers — pre-compaction, session close, and the opt-out

**Files:**
- Create: `Private/Invoke-GenAIDistillOffer.ps1`
- Modify: `Public/Set-GenAICompaction.ps1` (after the history snapshot at line 25, **before** the replacement at line 56), `Private/Invoke-GenAITuiLoop.ps1:218` (the `^(exit|quit)$` branch, before `return $true`)
- Test: `tests/Private.DistillOffer.Tests.ps1`

**Interfaces:**
- Consumes: `Invoke-GenAIMemoryDistill -Trigger <string> [-Root] [-AuditPath] -> <int>` (Task 5).
- Produces: `Invoke-GenAIDistillOffer -Trigger <string> [-Root <string>] -> <int>` — the **single gate** that guards both automatic triggers. Returns memories written (0 when suppressed or declined). Never throws.

**Why a separate unit:** both automatic triggers need identical behaviour — honour `POWERGENAI_NO_DISTILL`, ask once, and never let a failure propagate. Duplicating that at two call sites is how one of them drifts.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.DistillOffer.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:origNoDistill = $env:POWERGENAI_NO_DISTILL
}
AfterAll {
    if ($null -eq $script:origNoDistill) { Remove-Item Env:\POWERGENAI_NO_DISTILL -ErrorAction SilentlyContinue }
    else { $env:POWERGENAI_NO_DISTILL = $script:origNoDistill }
}

Describe 'Invoke-GenAIDistillOffer' {
    BeforeEach {
        Remove-Item Env:\POWERGENAI_NO_DISTILL -ErrorAction SilentlyContinue
        InModuleScope PowerGenAI {
            Mock Write-GenAIOutput { }
            Mock Write-Host { }
        }
    }

    It 'asks once and distills on yes' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'y' }
            Mock Invoke-GenAIMemoryDistill { 2 }
            Invoke-GenAIDistillOffer -Trigger 'compact' | Should -Be 2
            Should -Invoke Read-GenAIPrompt -Times 1
            Should -Invoke Invoke-GenAIMemoryDistill -ParameterFilter { $Trigger -eq 'compact' } -Times 1
        }
    }
    It 'does not distill on no, and asks only once' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'n' }
            Mock Invoke-GenAIMemoryDistill { 5 }
            Invoke-GenAIDistillOffer -Trigger 'close' | Should -Be 0
            Should -Invoke Read-GenAIPrompt -Times 1
            Should -Not -Invoke Invoke-GenAIMemoryDistill
        }
    }
    It 'is suppressed entirely by POWERGENAI_NO_DISTILL, without prompting' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_NO_DISTILL = '1'
            Mock Read-GenAIPrompt { 'y' }
            Mock Invoke-GenAIMemoryDistill { 3 }
            Invoke-GenAIDistillOffer -Trigger 'close' | Should -Be 0
            Should -Not -Invoke Read-GenAIPrompt
            Should -Not -Invoke Invoke-GenAIMemoryDistill
        }
    }
    It 'never throws when the distiller throws, so exit can never be blocked' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'y' }
            Mock Invoke-GenAIMemoryDistill { throw 'boom' }
            { Invoke-GenAIDistillOffer -Trigger 'close' } | Should -Not -Throw
            Invoke-GenAIDistillOffer -Trigger 'close' | Should -Be 0
        }
    }
    It 'never throws when the prompt itself throws' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { throw 'no console' }
            Mock Invoke-GenAIMemoryDistill { 1 }
            { Invoke-GenAIDistillOffer -Trigger 'close' } | Should -Not -Throw
        }
    }
    It 'skips silently when there is no conversation to distill' {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @()
            Mock Read-GenAIPrompt { 'y' }
            Mock Invoke-GenAIMemoryDistill { 1 }
            Invoke-GenAIDistillOffer -Trigger 'close' | Should -Be 0
            Should -Not -Invoke Read-GenAIPrompt
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.DistillOffer.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Invoke-GenAIDistillOffer' is not recognized`.

- [ ] **Step 3: Write the gate**

```powershell
# Private/Invoke-GenAIDistillOffer.ps1
function Invoke-GenAIDistillOffer {
    <#
    .SYNOPSIS
        The single gate in front of an automatic distillation trigger.
    .DESCRIPTION
        Both automatic triggers (pre-compaction and session close) must behave identically: honour
        POWERGENAI_NO_DISTILL, ask exactly ONE question before any per-candidate review, and never let
        a failure propagate. This lives in one place so the two call sites cannot drift apart.

        The single question matters: declining an automatic trigger must cost one keystroke. Walking a
        user through a candidate queue they never asked for - especially while trying to exit - is how
        a confirmation gate decays into a formality.

        Nothing here throws. At session close a model error, a missing fast model, or an unavailable
        console must not stop the user leaving.
    .PARAMETER Trigger
        'compact' or 'close'.
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .EXAMPLE
        Invoke-GenAIDistillOffer -Trigger 'close' | Out-Null
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Gates a confirmed, audited distillation; never throws.')]
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory = $true)][ValidateSet('compact', 'close')][string]$Trigger,
        [string]$Root
    )

    try {
        if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_DISTILL)) { return 0 }
        if (@($script:genAIChatHistory).Count -eq 0) { return 0 }

        $when = if ($Trigger -eq 'close') { 'before exiting' } else { 'before compacting' }
        $ans = Read-GenAIPrompt -Prompt "Look for facts worth remembering $when? (y/N) "
        if ([string]$ans -notmatch '^(y|yes)$') { return 0 }

        return [int](Invoke-GenAIMemoryDistill -Trigger $Trigger -Root $Root)
    } catch {
        # Never block a compaction or an exit because distillation failed.
        return 0
    }
}
```

- [ ] **Step 4: Wire the pre-compaction trigger**

In `Public/Set-GenAICompaction.ps1`, immediately after the history snapshot (`$hist = @($script:genAIChatHistory)`, line 25) and **before** anything that summarizes or replaces the history, insert:

```powershell
    # Distil BEFORE compaction replaces the history: compaction's job is to summarize detail away, so
    # extracting afterward would draw on an already-lossy transcript.
    Invoke-GenAIDistillOffer -Trigger 'compact' | Out-Null
```

- [ ] **Step 5: Wire the session-close trigger**

In `Private/Invoke-GenAITuiLoop.ps1`, in the branch at line 218 that matches `^(exit|quit)$`, insert the offer immediately **before** `return $true`:

```powershell
                            if ($cmdName -match '^(exit|quit)$') {
                                Invoke-GenAIDistillOffer -Trigger 'close' | Out-Null
                                return $true
                            }
```

This is the deliberate exit path, inside the loop's `try`, so the TUI is still live and the prompt renders. Do **not** put it in the `finally` teardown — that block also runs on exceptions, and an interactive prompt there could fire during a crash.

- [ ] **Step 6: Run the tests and the full suite**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.DistillOffer.Tests.ps1 -Output Detailed"`
Expected: PASS, 6 tests.
Run: `pwsh -NoProfile -File ./build.ps1 -Task Test`
Expected: green — the existing `/compact` and TUI-loop tests must still pass. Find them first with `grep -rl "Set-GenAICompaction\|Invoke-GenAITuiLoop" tests/`.

- [ ] **Step 7: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Invoke-GenAIDistillOffer.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Public/Set-GenAICompaction.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Invoke-GenAITuiLoop.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Invoke-GenAIDistillOffer.ps1 Public/Set-GenAICompaction.ps1 Private/Invoke-GenAITuiLoop.ps1 tests/Private.DistillOffer.Tests.ps1
git commit -m "feat(memory): offer distillation before compaction and at session close"
```

---

### Task 8: Docs — README, CLAUDE.md, config table

**Files:**
- Modify: `README.md`, `CLAUDE.md`
- Test: the existing `tests/Docs.ReadmeCoverage.Tests.ps1` and `tests/Docs.HelpCoverage.Tests.ps1` (they should already pass — no new command was registered; confirm they still do)

**Interfaces:** none (documentation only).

**Verify every claim against the shipped code**, not against this plan's prose — several details may have shifted during implementation. If the code and this text disagree, **the code wins** and you fix the text, then say what you corrected.

- [ ] **Step 1: Add the `/memory distill` row**

In `README.md`, in the command table containing the `/memory` row, update that row's subcommand list to include `distill`, and add to the **Memory** section:

```markdown
**Distillation (AI-proposed memories).** `/memory distill` asks a fast model
(`GENAI_FAST_MODEL`) to read the recent conversation and propose facts worth keeping. You are shown
each candidate one at a time — name, type, scope and full body — and **nothing is written without
your `y`**. There is deliberately no "accept all". Accepted facts are stored with
`source: distilled`, so `/memory list` always shows which facts a model authored rather than you.

A model can never alter a fact you wrote: a candidate that duplicates one of your `human` facts is
discarded before you are even asked, and only `distilled` facts can be updated.

You are also offered distillation at two moments where facts would otherwise be lost — **before
`/compact` summarizes the conversation away**, and **when you exit**. Each is a single yes/no
question, declining costs one keystroke, and neither can delay or block exiting. Set
`POWERGENAI_NO_DISTILL` to switch off both automatic offers while keeping `/memory distill`.

Every decision — accepted, declined, or failed — is appended to `Logs\memory-audit.jsonl`.
```

- [ ] **Step 2: Add the env var to the config table**

In `README.md`'s configuration table, add:

```markdown
| `POWERGENAI_NO_DISTILL` | Disable the automatic distillation offers at `/compact` and exit (`/memory distill` still works) |
```

- [ ] **Step 3: Update `CLAUDE.md`**

Append to the `Private/` memory paragraph:

```markdown
  Distillation (Sub-project C, the memory feature's FIRST AI call): `Add-GenAIMemoryAuditRecord`
  (append-only `Logs\memory-audit.jsonl`; never throws) + `ConvertTo-GenAIDistillPrompt` (last 20
  messages, `Protect-GenAISensitiveText`-redacted, index included for cheap dedupe; deliberately
  never mentions a `source` field) + `ConvertFrom-GenAIDistillResponse` (strict validation, caps at 5,
  re-derives the name through the safe-name path, and DISCARDS any model-supplied `source`) +
  `Resolve-GenAIDistillTarget` (scores via B's `Get-GenAIMemoryScore`, threshold 12 - stricter than
  recall's 6 because a false match discards a real candidate or overwrites the wrong memory; a match
  on a `human` fact, or one with no `Source`, resolves to `discard`) + `Invoke-GenAIMemoryDistill`
  (one fast-model call through `Invoke-GenAIBuildCall`, per-item `y/N` with NO bulk accept, writes
  `Source = 'distilled'` unconditionally, audits accepted/declined/error, never throws) +
  `Invoke-GenAIDistillOffer` (the single gate shared by both automatic triggers; honours
  `POWERGENAI_NO_DISTILL`; never throws so exit is never blocked).
```

And to the `Public/` list:

```markdown
- Distillation: `/memory distill` (Set-GenAIMemory) proposes memories from the conversation, gated
  per item and audited. Also offered BEFORE `/compact` replaces the history (compaction summarizes
  detail away, so distilling afterward would read a lossy transcript) and at the `^(exit|quit)$`
  branch of the TUI loop. Ships enabled on IL5 by maintainer decision; nothing generated is executed.
  Spec: `docs/superpowers/specs/2026-07-26-memory-distill-design.md`.
```

- [ ] **Step 4: Run the guards and the full gate**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Docs.ReadmeCoverage.Tests.ps1,./tests/Docs.HelpCoverage.Tests.ps1 -Output Detailed"`
Expected: PASS (they should never have gone red — no new command was registered).
Run: `pwsh -NoProfile -File ./build.ps1 -Task CI`
Expected: fully green — 0 test failures, 0 lint Errors.

- [ ] **Step 5: Commit**

```bash
git add README.md CLAUDE.md
git commit -m "docs(memory): README + CLAUDE.md for gated distillation"
```

---

## Definition of done (Sub-project C)

- `pwsh -NoProfile -File ./build.ps1 -Task CI` fully green (0 failures, 0 lint Errors).
- `/memory distill` proposes candidates and writes only what the user confirms per item.
- An envelope claiming `source: human` still writes `distilled`.
- A candidate duplicating a `human` fact is never presented.
- Declines and errors both appear in `Logs\memory-audit.jsonl`.
- A throwing model call at session close does not prevent exit.
- The 5-candidate cap holds against an over-long envelope.
- `POWERGENAI_NO_DISTILL` suppresses both automatic offers, leaving `/memory distill` working.
- Distillation runs **before** `/compact` replaces the history.

## Not in this sub-project

- **Editing a candidate before accepting** — needs an inline editing affordance the TUI input row lacks, and muddies provenance.
- **Bulk accept** — deliberately absent.
- **Updating `human` facts** — structurally forbidden.
- **Git history / staleness nudges** — Sub-project D.
