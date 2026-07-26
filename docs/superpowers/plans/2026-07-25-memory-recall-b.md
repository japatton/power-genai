# Relevance Recall (Sub-project B) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Inject the full bodies of the few remembered facts relevant to the current turn, chosen by a deterministic lexical scorer, on top of the always-on index — with every injection visible to the user and a manual override when the scorer misses.

**Architecture:** Four pure units (tokenizer → scorer → selector → formatter) feeding one wiring point. `Invoke-GenAIChatTurn` computes the recall block **once per turn** into `$script:GenAIRecalledBlock`; `Get-GenAISystemPrompt` reads that module state as part 3 of 4, exactly as it already reads `$script:GenAIMemoryIndex`. `/remember` gains deterministic trigger derivation from the same tokenizer, and `/recall <name>` forces a fact in for one turn.

**Tech Stack:** PowerShell 7.6+, Pester 5, PSScriptAnalyzer. Spec: `docs/superpowers/specs/2026-07-25-memory-recall-design.md`.

## Deviation from the spec (deliberate, and it removes a hazard the spec warns about)

The spec specifies an optional `-TurnText` parameter on `Get-GenAISystemPrompt`, and warns that **both** turn consumers must pass it or recall silently works on one provider and not the other.

Reading the code shows `Invoke-GenAIClaudeTurn` is called **from inside** `Invoke-GenAIChatTurn` (lines 68 and 89), and each computes its own system prompt independently (`Invoke-GenAIChatTurn.ps1:43`, `Invoke-GenAIClaudeTurn.ps1:48`). Threading a parameter through both leaves the trap live for every future caller.

**This plan instead computes the block once into `$script:GenAIRecalledBlock`** before either call site runs, and `Get-GenAISystemPrompt` reads it from module state. Same behavior, but the hazard is structurally impossible rather than merely documented — and it matches how the index already reaches the prompt. `Get-GenAISystemPrompt` keeps its no-parameter signature, so no existing caller changes.

Consequence to document, not fix: the block persists after a turn, so `/context` reports the **most recent turn's** recall. That is representative rather than misleading, and it is what makes `/context`'s standing figure reflect a realistic turn.

## Global Constraints

- **PowerShell 7.6+ only** (`pwsh`). Never invoke `powershell` (5.1).
- **No AI calls anywhere in this sub-project.** No `Invoke-GenAIRestCall`, `Invoke-GenAIStreamCall`, `Invoke-GenAIBuildCall`, or provider calls. Trigger derivation is deterministic stopword removal, not a model call.
- **No new dependencies.** No embeddings, no vector store, no stemmer.
- **Nothing may write `Source = 'distilled'`.** Only `'human'`; that is Sub-project C's business.
- **Scoring constants live in exactly one place** and are named: `K = 3`, `Threshold = 6`, `CapChars = 6000`, field weights `triggers 3 / name+description 2 / body 1`, source weights `user 2 / assistant 1`.
- **A word scores once, at its highest-weighted field** (a word in both `triggers` and `body` scores 3, not 4) — otherwise the score rewards a fact for repeating its own trigger words.
- **A word in both the user message and the assistant reply takes the user weight (2), not the sum.**
- **Ties break by `Name` ascending.** The injected prompt must be reproducible for identical inputs.
- **Wikilink hop rules:** one hop, from recalled bodies only, never recursed; a linked fact contributes its **index line only**; hop lines count against `CapChars` but are appended **after** all bodies; a link to an already-recalled fact is skipped; a dangling link is silently ignored.
- **The cap drops whole facts, never truncates one mid-body.**
- **Collection-return convention:** plain `return @(...)`; every call site wraps in `@()`. Do NOT use the leading-comma idiom — it makes `@(f).Count` always 1.
- **Watch PowerShell's scalar collapse:** wrap collection results in `@()`. Four tasks in Sub-project A hit that bug; one made `.Count` always 1, another indexed a *character* instead of a line.
- **Never put `<angle brackets>` in a Pester `It` name** — Pester 5.7 parses `<...>` as a data-driven template placeholder and throws a ParseException.
- **Put `BeforeEach`/`AfterEach` INSIDE a `Describe`**, never at file root — Pester 5.7 rejects root-level setup at discovery, which masks the red-phase failure you are trying to observe.
- **Never use a `'C:\...'` literal as a path a test will join onto** — `Join-Path` resolves the drive qualifier and throws `DriveNotFoundException` on macOS/Linux. Roots come from `$TestDrive`. A Windows-style string fed only to a name sanitizer is fine.
- **Tests:** Pester 5, `InModuleScope PowerGenAI`, no network, **no writes outside `$TestDrive`** — every memory-store call in a test passes `-Root`.
- **Lint:** `pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./<one-file> -Settings ./PSScriptAnalyzerSettings.psd1"` — 0 Errors. **One file per `-Path`**; PSScriptAnalyzer 1.25 on this box rejects a comma-separated list.
- **Full suite:** `pwsh -NoProfile -File ./build.ps1 -Task Test`. Baseline at branch start: **1373 passing, 0 failing.**
- **Commits:** one per task; `git add` BOTH implementation and test files (verify with `git show --stat HEAD`). End the message with the repo's co-author trailer naming the executing model, e.g. `Co-Authored-By: Claude Opus 5 <noreply@anthropic.com>`.
- **Two CI drift guards will fail** from Task 8 (which registers `/recall`) until Task 9 documents it: `tests/Docs.ReadmeCoverage.Tests.ps1` and `tests/Docs.HelpCoverage.Tests.ps1`. Expected — do not "fix" them early.

---

### Task 1: `Get-GenAIMemoryTokenSet` — the shared tokenizer

**Files:**
- Create: `Private/Get-GenAIMemoryTokenSet.ps1`
- Test: `tests/Private.MemoryTokenSet.Tests.ps1`

**Interfaces:**
- Consumes: nothing.
- Produces: `Get-GenAIMemoryTokenSet -Text <string> -> <string[]>` — deduped, lowercased content words with stopwords removed. Always an array (possibly empty); call sites wrap in `@()`.

**Why this is one shared unit:** it tokenizes both the turn text (for scoring) and the fact text (for deriving triggers in Task 2). If those diverged, an auto-derived trigger could be unmatchable by the scorer — a silent failure with no visible cause.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryTokenSet.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIMemoryTokenSet' {
    It 'lowercases and splits on non-word characters' {
        InModuleScope PowerGenAI {
            $t = @(Get-GenAIMemoryTokenSet -Text 'Pester-5 FAILS, badly!')
            $t | Should -Contain 'pester'
            $t | Should -Contain '5'
            $t | Should -Contain 'fails'
            $t | Should -Contain 'badly'
        }
    }
    It 'drops common English stopwords' {
        InModuleScope PowerGenAI {
            $t = @(Get-GenAIMemoryTokenSet -Text 'the build is not a problem for me')
            $t | Should -Contain 'build'
            $t | Should -Contain 'problem'
            $t | Should -Not -Contain 'the'
            $t | Should -Not -Contain 'is'
            $t | Should -Not -Contain 'not'
            $t | Should -Not -Contain 'a'
            $t | Should -Not -Contain 'for'
        }
    }
    It 'dedupes repeated words' {
        InModuleScope PowerGenAI {
            @(Get-GenAIMemoryTokenSet -Text 'pester pester PESTER').Count | Should -Be 1
        }
    }
    It 'keeps Unicode letters and digits' {
        InModuleScope PowerGenAI {
            $t = @(Get-GenAIMemoryTokenSet -Text 'café проект 42')
            $t | Should -Contain 'café'
            $t | Should -Contain 'проект'
            $t | Should -Contain '42'
        }
    }
    It 'returns an empty array for empty or stopword-only text' {
        InModuleScope PowerGenAI {
            @(Get-GenAIMemoryTokenSet -Text '').Count | Should -Be 0
            @(Get-GenAIMemoryTokenSet -Text '   ').Count | Should -Be 0
            @(Get-GenAIMemoryTokenSet -Text 'the a is of').Count | Should -Be 0
        }
    }
    It 'does not throw on punctuation-only input' {
        InModuleScope PowerGenAI {
            { Get-GenAIMemoryTokenSet -Text '!!! ??? ---' } | Should -Not -Throw
            @(Get-GenAIMemoryTokenSet -Text '!!! ??? ---').Count | Should -Be 0
        }
    }
    It 'drops single-character tokens except digits' {
        InModuleScope PowerGenAI {
            $t = @(Get-GenAIMemoryTokenSet -Text 'x 5 ab')
            $t | Should -Not -Contain 'x'
            $t | Should -Contain '5'
            $t | Should -Contain 'ab'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryTokenSet.Tests.ps1 -Output Detailed"`
Expected: FAIL — `The term 'Get-GenAIMemoryTokenSet' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Get-GenAIMemoryTokenSet.ps1
function Get-GenAIMemoryTokenSet {
    <#
    .SYNOPSIS
        Tokenizes text into deduped lowercase content words for memory scoring.
    .DESCRIPTION
        Pure helper (no I/O). Lowercases, splits on any run of non-letter/non-digit characters
        (Unicode-aware, so accented, Cyrillic and CJK characters survive), drops a small English
        stopword list, drops single-character tokens except digits, and dedupes.

        This is deliberately the SINGLE tokenizer used on both sides of recall: the turn text when
        scoring, and the fact text when /remember derives triggers (Get-GenAIMemoryTriggerWord). If
        the two used different rules, an auto-derived trigger could be unmatchable by the scorer -
        a silent failure with no visible cause.

        Known limitation: word-splitting does not segment scripts that do not delimit words with
        spaces (e.g. Chinese), so such text yields one long token and recall is weak for it.
    .PARAMETER Text
        Arbitrary text (a chat message, or a fact body).
    .EXAMPLE
        Get-GenAIMemoryTokenSet -Text 'the build needs Pester 5'   # -> build, needs, pester, 5
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) { return @() }

    # Small, deliberately English stopword list. Not exhaustive - just enough that scores are driven
    # by content words rather than grammar. Kept inline (not a data file) so it ships with the module.
    $stop = @(
        'a','an','and','are','as','at','be','been','but','by','can','did','do','does','for','from',
        'had','has','have','how','i','if','in','into','is','it','its','me','my','no','not','of','on',
        'or','our','so','than','that','the','their','them','then','there','these','they','this','to',
        'was','we','were','what','when','where','which','who','why','will','with','you','your'
    )

    $words = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($raw in ($Text.ToLowerInvariant() -split '[^\p{L}\p{N}]+')) {
        if ([string]::IsNullOrWhiteSpace($raw)) { continue }
        if ($stop -contains $raw) { continue }
        # A lone letter carries no signal; a lone digit can (a version number).
        if ($raw.Length -lt 2 -and $raw -notmatch '^\p{N}$') { continue }
        if ($seen.Add($raw)) { $words.Add($raw) }
    }
    return @($words)
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryTokenSet.Tests.ps1 -Output Detailed"`
Expected: PASS, 7 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAIMemoryTokenSet.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Get-GenAIMemoryTokenSet.ps1 tests/Private.MemoryTokenSet.Tests.ps1
git commit -m "feat(memory): shared content-word tokenizer for recall scoring"
```

---

### Task 2: `Get-GenAIMemoryTriggerWord` + auto-derive triggers in `/remember`

**Files:**
- Create: `Private/Get-GenAIMemoryTriggerWord.ps1`
- Modify: `Public/New-GenAIMemory.ps1` (the `$memory` hashtable construction — it currently sets `Triggers = @()`)
- Test: `tests/Private.MemoryTriggerWord.Tests.ps1`, and append to `tests/Public.Remember.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIMemoryTokenSet -Text <string> -> <string[]>` (Task 1).
- Produces: `Get-GenAIMemoryTriggerWord -Text <string> [-Max <int>] -> <string[]>` — up to `-Max` (default 8) trigger words, order preserved from the text.

**Why:** without this, `triggers` — the heaviest-weighted field — is empty on every new fact, so recall would lean entirely on name/description/body and be far thinner than the scoring design implies.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryTriggerWord.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIMemoryTriggerWord' {
    It 'derives content words from the fact text' {
        InModuleScope PowerGenAI {
            $t = @(Get-GenAIMemoryTriggerWord -Text 'The test suite needs Pester 5, not 6')
            $t | Should -Contain 'test'
            $t | Should -Contain 'suite'
            $t | Should -Contain 'pester'
            $t | Should -Not -Contain 'the'
        }
    }
    It 'caps the list at Max and preserves text order' {
        InModuleScope PowerGenAI {
            $t = @(Get-GenAIMemoryTriggerWord -Text 'alpha bravo charlie delta echo' -Max 3)
            $t.Count | Should -Be 3
            $t[0] | Should -Be 'alpha'
            $t[1] | Should -Be 'bravo'
            $t[2] | Should -Be 'charlie'
        }
    }
    It 'defaults to at most 8 triggers' {
        InModuleScope PowerGenAI {
            $words = (1..20 | ForEach-Object { "word$_" }) -join ' '
            @(Get-GenAIMemoryTriggerWord -Text $words).Count | Should -Be 8
        }
    }
    It 'returns an empty array for text with no content words' {
        InModuleScope PowerGenAI {
            @(Get-GenAIMemoryTriggerWord -Text 'the a of is').Count | Should -Be 0
            @(Get-GenAIMemoryTriggerWord -Text '').Count | Should -Be 0
        }
    }
    It 'produces triggers the shared tokenizer can match (the contract that makes recall work)' {
        InModuleScope PowerGenAI {
            $fact = 'The build must always pass before merging'
            $derived = @(Get-GenAIMemoryTriggerWord -Text $fact)
            $turn = @(Get-GenAIMemoryTokenSet -Text 'why did the build fail before merging?')
            # At least one derived trigger must appear in a turn that talks about the same thing.
            @($derived | Where-Object { $turn -contains $_ }).Count | Should -BeGreaterThan 0
        }
    }
}
```

Append to `tests/Public.Remember.Tests.ps1` (inside its existing `Describe`):

```powershell
    It 'auto-derives triggers when writing a fact' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'The test suite needs Pester 5 not 6' -Root $R
            $m = (@(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w'))[0]
            @($m.Triggers).Count | Should -BeGreaterThan 0
            $m.Triggers | Should -Contain 'pester'
            $m.Triggers | Should -Not -Contain 'the'
        }
    }
```

- [ ] **Step 2: Run both test files to verify the new tests fail**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryTriggerWord.Tests.ps1,./tests/Public.Remember.Tests.ps1 -Output Detailed"`
Expected: the trigger-word tests FAIL (`'Get-GenAIMemoryTriggerWord' is not recognized`) and the `/remember` test FAILS because `Triggers` is currently empty.

- [ ] **Step 3: Write the helper**

```powershell
# Private/Get-GenAIMemoryTriggerWord.ps1
function Get-GenAIMemoryTriggerWord {
    <#
    .SYNOPSIS
        Derives a capped list of trigger keywords from a fact's text.
    .DESCRIPTION
        Pure helper (no I/O). Runs the fact text through Get-GenAIMemoryTokenSet - the same tokenizer
        the recall scorer uses on the turn text - and keeps the first -Max words in text order.

        Using the shared tokenizer is the point: a derived trigger is guaranteed to be matchable by
        the scorer. Deriving with different rules would silently produce triggers that can never fire.

        Deterministic: no AI call. The user can always hand-edit the triggers: line afterward.
    .PARAMETER Text
        The fact body.
    .PARAMETER Max
        Maximum number of triggers to keep (default 8).
    .EXAMPLE
        Get-GenAIMemoryTriggerWord -Text 'The test suite needs Pester 5'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [int]$Max = 8
    )

    if ($Max -le 0) { return @() }
    $all = @(Get-GenAIMemoryTokenSet -Text $Text)
    if ($all.Count -le $Max) { return @($all) }
    return @($all[0..($Max - 1)])
}
```

- [ ] **Step 4: Wire it into `/remember`**

In `Public/New-GenAIMemory.ps1`, find the `$memory = @{ ... }` construction that sets `Triggers = @()` and replace that one assignment with:

```powershell
        Triggers = @(Get-GenAIMemoryTriggerWord -Text $text)
```

Then update the function's `.DESCRIPTION` to state that triggers are derived deterministically from the fact text (no AI call) and can be hand-edited afterward.

- [ ] **Step 5: Run both test files to verify they pass**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryTriggerWord.Tests.ps1,./tests/Public.Remember.Tests.ps1 -Output Detailed"`
Expected: PASS — 5 new trigger-word tests, and all of `Public.Remember.Tests.ps1` including the new one.

- [ ] **Step 6: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAIMemoryTriggerWord.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Public/New-GenAIMemory.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Get-GenAIMemoryTriggerWord.ps1 Public/New-GenAIMemory.ps1 tests/Private.MemoryTriggerWord.Tests.ps1 tests/Public.Remember.Tests.ps1
git commit -m "feat(memory): /remember derives trigger keywords deterministically"
```

---

### Task 3: `Get-GenAIMemoryScore` — weighted field scoring

**Files:**
- Create: `Private/Get-GenAIMemoryScore.ps1`
- Test: `tests/Private.MemoryScore.Tests.ps1`

**Interfaces:**
- Consumes: memory records shaped `@{ Name; Description; Type; Triggers; Source; Body; Path; Scope }`.
- Produces: `Get-GenAIMemoryScore -Memory <hashtable> -UserTokens <string[]> -AssistantTokens <string[]> -> <int>`.

**Scoring contract (exact):** `score = SUM over matched distinct words of (fieldWeight * sourceWeight)` where fieldWeight is `triggers 3`, `name+description 2`, `body 1`, and sourceWeight is `user 2`, `assistant 1`. **A word scores once, at its highest-weighted field**, and **a word present in both sources takes the user weight, not the sum.**

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryScore.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:fact = @{
        Name = 'pester-5-pinned'; Description = 'suite needs version five'
        Triggers = @('pester', 'bootstrap'); Body = 'bootstrap installs six and discovery breaks'
        Type = 'project'; Source = 'human'
    }
}

Describe 'Get-GenAIMemoryScore' {
    It 'scores a trigger word from the user message at 6' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            Get-GenAIMemoryScore -Memory $F -UserTokens @('pester') -AssistantTokens @() | Should -Be 6
        }
    }
    It 'scores the same trigger word from the assistant reply at 3' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            Get-GenAIMemoryScore -Memory $F -UserTokens @() -AssistantTokens @('pester') | Should -Be 3
        }
    }
    It 'takes the user weight when a word is in both sources, not the sum' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            Get-GenAIMemoryScore -Memory $F -UserTokens @('pester') -AssistantTokens @('pester') | Should -Be 6
        }
    }
    It 'counts a word once at its highest field, not once per field' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            # 'bootstrap' is in BOTH Triggers (3) and Body (1). It must score 3*2=6, never 4*2=8.
            Get-GenAIMemoryScore -Memory $F -UserTokens @('bootstrap') -AssistantTokens @() | Should -Be 6
        }
    }
    It 'scores a name or description word at 4 from the user' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            Get-GenAIMemoryScore -Memory $F -UserTokens @('pinned') -AssistantTokens @() | Should -Be 4
            Get-GenAIMemoryScore -Memory $F -UserTokens @('suite') -AssistantTokens @() | Should -Be 4
        }
    }
    It 'scores a body-only word at 2 from the user' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            Get-GenAIMemoryScore -Memory $F -UserTokens @('discovery') -AssistantTokens @() | Should -Be 2
        }
    }
    It 'sums across distinct matched words' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            # pester (trigger, 6) + discovery (body, 2) = 8
            Get-GenAIMemoryScore -Memory $F -UserTokens @('pester', 'discovery') -AssistantTokens @() | Should -Be 8
        }
    }
    It 'scores zero when nothing matches' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:fact } {
            param($F)
            Get-GenAIMemoryScore -Memory $F -UserTokens @('kubernetes') -AssistantTokens @('helm') | Should -Be 0
            Get-GenAIMemoryScore -Memory $F -UserTokens @() -AssistantTokens @() | Should -Be 0
        }
    }
    It 'tolerates a record with missing or empty fields' {
        InModuleScope PowerGenAI {
            $bare = @{ Name = 'bare'; Description = ''; Triggers = @(); Body = '' }
            { Get-GenAIMemoryScore -Memory $bare -UserTokens @('bare') -AssistantTokens @() } | Should -Not -Throw
            Get-GenAIMemoryScore -Memory $bare -UserTokens @('bare') -AssistantTokens @() | Should -Be 4
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryScore.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Get-GenAIMemoryScore' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Get-GenAIMemoryScore.ps1
function Get-GenAIMemoryScore {
    <#
    .SYNOPSIS
        Scores one memory record's relevance to the current turn.
    .DESCRIPTION
        Pure helper (no I/O). score = SUM over matched distinct words of (fieldWeight * sourceWeight):

          fieldWeight   triggers 3 | name + description 2 | body 1
          sourceWeight  last user message 2 | last assistant reply 1

        Two rules prevent the score from being gamed by a fact's own wording:
        - A word scores ONCE, at its highest-weighted field. A word in both triggers and body scores
          3, not 4 - otherwise a fact that repeats its trigger words in its body would outrank a more
          relevant one, and the score would reward verbosity.
        - A word present in BOTH sources takes the user weight (2), not the sum.

        The assistant reply is weighted at half deliberately: it lets a short follow-up ("and the
        lint?") still carry context, without letting a fact the model mentioned once keep
        re-recalling itself indefinitely.
    .PARAMETER Memory
        A memory record (Name, Description, Triggers, Body).
    .PARAMETER UserTokens
        Tokens from the last user message (Get-GenAIMemoryTokenSet output).
    .PARAMETER AssistantTokens
        Tokens from the last assistant reply.
    .EXAMPLE
        Get-GenAIMemoryScore -Memory $m -UserTokens $u -AssistantTokens $a
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Memory,
        [AllowEmptyCollection()][string[]]$UserTokens = @(),
        [AllowEmptyCollection()][string[]]$AssistantTokens = @()
    )

    # Highest field weight per word, so a word is counted once at its best field.
    $weightOf = @{}
    $addField = {
        param($text, $w)
        foreach ($tok in @(Get-GenAIMemoryTokenSet -Text ([string]$text))) {
            if (-not $weightOf.ContainsKey($tok) -or $weightOf[$tok] -lt $w) { $weightOf[$tok] = $w }
        }
    }
    & $addField (@($Memory.Triggers) -join ' ') 3
    & $addField ((([string]$Memory.Name) + ' ' + ([string]$Memory.Description))) 2
    & $addField ([string]$Memory.Body) 1

    $user = [System.Collections.Generic.HashSet[string]]::new([string[]]@($UserTokens))
    $assistant = [System.Collections.Generic.HashSet[string]]::new([string[]]@($AssistantTokens))

    $score = 0
    foreach ($kv in $weightOf.GetEnumerator()) {
        # User presence wins outright; never sum the two sources for one word.
        $sourceWeight = if ($user.Contains($kv.Key)) { 2 } elseif ($assistant.Contains($kv.Key)) { 1 } else { 0 }
        if ($sourceWeight -gt 0) { $score += ($kv.Value * $sourceWeight) }
    }
    return [int]$score
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryScore.Tests.ps1 -Output Detailed"`
Expected: PASS, 9 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAIMemoryScore.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Get-GenAIMemoryScore.ps1 tests/Private.MemoryScore.Tests.ps1
git commit -m "feat(memory): weighted field scoring for recall (word counted once, user weight wins)"
```

---

### Task 4: `Select-GenAIRecalledMemory` — threshold, top-K, cap, tie-break

**Files:**
- Create: `Private/Select-GenAIRecalledMemory.ps1`
- Test: `tests/Private.MemorySelect.Tests.ps1`

**Interfaces:**
- Consumes: `Get-GenAIMemoryScore` (Task 3), `Get-GenAIMemoryTokenSet` (Task 1).
- Produces: `Select-GenAIRecalledMemory -Memories <object[]> -UserText <string> -AssistantText <string> [-K <int>] [-Threshold <int>] [-CapChars <int>] [-Force <string[]>] -> <object[]>` — chosen records in score-descending order (ties by `Name` ascending). Always an array. `-Force` names facts to include regardless of score (used by `/recall` in Task 8).

**Selection contract:** keep records scoring `>= Threshold`; take the top `K`; then drop from the end until the sum of body lengths fits `CapChars`. **Never truncate a body mid-fact.** Defaults `K = 3`, `Threshold = 6`, `CapChars = 6000`.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemorySelect.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:facts = @(
        @{ Name = 'alpha'; Description = 'about pester'; Triggers = @('pester'); Body = 'aaa'; Type = 'project'; Source = 'human' }
        @{ Name = 'bravo'; Description = 'about linting'; Triggers = @('lint');   Body = 'bbb'; Type = 'project'; Source = 'human' }
        @{ Name = 'charlie'; Description = 'about deploys'; Triggers = @('deploy'); Body = 'ccc'; Type = 'project'; Source = 'human' }
    )
}

Describe 'Select-GenAIRecalledMemory' {
    It 'returns an empty array when nothing clears the threshold' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:facts } {
            param($F)
            @(Select-GenAIRecalledMemory -Memories $F -UserText 'kubernetes helm charts' -AssistantText '').Count | Should -Be 0
        }
    }
    It 'selects the fact whose trigger the user mentioned' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:facts } {
            param($F)
            $sel = @(Select-GenAIRecalledMemory -Memories $F -UserText 'why does pester fail' -AssistantText '')
            $sel.Count | Should -Be 1
            $sel[0].Name | Should -Be 'alpha'
        }
    }
    It 'does not select on an assistant-only trigger mention (below threshold)' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:facts } {
            param($F)
            # trigger from assistant alone scores 3, below the default threshold of 6
            @(Select-GenAIRecalledMemory -Memories $F -UserText 'unrelated words' -AssistantText 'pester').Count | Should -Be 0
        }
    }
    It 'caps the result at K, highest score first' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:facts } {
            param($F)
            $sel = @(Select-GenAIRecalledMemory -Memories $F -UserText 'pester lint deploy' -AssistantText '' -K 2)
            $sel.Count | Should -Be 2
        }
    }
    It 'breaks ties by name ascending so the prompt is reproducible' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:facts } {
            param($F)
            $sel = @(Select-GenAIRecalledMemory -Memories $F -UserText 'pester lint deploy' -AssistantText '' -K 3)
            @($sel | ForEach-Object { $_.Name }) -join ',' | Should -Be 'alpha,bravo,charlie'
        }
    }
    It 'drops whole facts to fit the cap and never truncates a body' {
        InModuleScope PowerGenAI {
            $big = @(
                @{ Name = 'one'; Description = 'pester'; Triggers = @('pester'); Body = ('x' * 400); Type = 'project'; Source = 'human' }
                @{ Name = 'two'; Description = 'pester'; Triggers = @('pester'); Body = ('y' * 400); Type = 'project'; Source = 'human' }
            )
            $sel = @(Select-GenAIRecalledMemory -Memories $big -UserText 'pester' -AssistantText '' -K 5 -CapChars 500)
            $sel.Count | Should -Be 1
            $sel[0].Body.Length | Should -Be 400
        }
    }
    It 'includes a Force-named fact even when it scores zero' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:facts } {
            param($F)
            $sel = @(Select-GenAIRecalledMemory -Memories $F -UserText 'nothing relevant' -AssistantText '' -Force @('charlie'))
            $sel.Count | Should -Be 1
            $sel[0].Name | Should -Be 'charlie'
        }
    }
    It 'does not duplicate a Force-named fact that also scored' {
        InModuleScope PowerGenAI -Parameters @{ F = $script:facts } {
            param($F)
            $sel = @(Select-GenAIRecalledMemory -Memories $F -UserText 'pester' -AssistantText '' -Force @('alpha'))
            $sel.Count | Should -Be 1
            $sel[0].Name | Should -Be 'alpha'
        }
    }
    It 'tolerates an empty memory set and empty turn text' {
        InModuleScope PowerGenAI {
            @(Select-GenAIRecalledMemory -Memories @() -UserText 'anything' -AssistantText '').Count | Should -Be 0
            @(Select-GenAIRecalledMemory -Memories @() -UserText '' -AssistantText '').Count | Should -Be 0
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemorySelect.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Select-GenAIRecalledMemory' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Select-GenAIRecalledMemory.ps1
function Select-GenAIRecalledMemory {
    <#
    .SYNOPSIS
        Chooses which memory bodies to inject into the current turn.
    .DESCRIPTION
        Pure helper (no I/O). Scores every record with Get-GenAIMemoryScore against the turn's user
        and assistant text, keeps those scoring >= -Threshold, takes the top -K, then drops whole
        facts from the end until the total body size fits -CapChars. A body is NEVER truncated
        mid-fact: a half-quoted fact in a prompt is worse than an absent one.

        Ordering is score descending, ties by Name ascending - the injected prompt must be
        reproducible for identical inputs, or the model's behavior varies turn to turn for no reason.

        -Force names facts to include regardless of score (the /recall escape hatch). Forced facts
        are placed first and are not duplicated if they also scored.
    .PARAMETER Memories
        All candidate records (typically $script:GenAIMemory).
    .PARAMETER UserText
        The last user message.
    .PARAMETER AssistantText
        The last assistant reply.
    .PARAMETER K
        Maximum facts to inject (default 3).
    .PARAMETER Threshold
        Minimum score to qualify (default 6 - one trigger word in the user's own message).
    .PARAMETER CapChars
        Maximum total body characters (default 6000).
    .PARAMETER Force
        Names to include regardless of score.
    .EXAMPLE
        Select-GenAIRecalledMemory -Memories $script:GenAIMemory -UserText $u -AssistantText $a
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [AllowEmptyCollection()][object[]]$Memories = @(),
        [AllowEmptyString()][string]$UserText = '',
        [AllowEmptyString()][string]$AssistantText = '',
        [int]$K = 3,
        [int]$Threshold = 6,
        [int]$CapChars = 6000,
        [AllowEmptyCollection()][string[]]$Force = @()
    )

    $all = @($Memories | Where-Object { $_ -and -not [string]::IsNullOrWhiteSpace([string]$_.Name) })
    if ($all.Count -eq 0 -or $K -le 0 -or $CapChars -le 0) { return @() }

    $userTokens = @(Get-GenAIMemoryTokenSet -Text $UserText)
    $asstTokens = @(Get-GenAIMemoryTokenSet -Text $AssistantText)
    $forced = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Force))

    $scored = [System.Collections.Generic.List[object]]::new()
    foreach ($m in $all) {
        $s = Get-GenAIMemoryScore -Memory ([hashtable]$m) -UserTokens $userTokens -AssistantTokens $asstTokens
        $scored.Add([pscustomobject]@{ Record = $m; Score = [int]$s; Forced = $forced.Contains([string]$m.Name) })
    }

    # Forced first, then score desc, then name asc for a reproducible order.
    $ordered = @($scored |
        Where-Object { $_.Forced -or $_.Score -ge $Threshold } |
        Sort-Object -Property @{ Expression = 'Forced'; Descending = $true },
                              @{ Expression = 'Score'; Descending = $true },
                              @{ Expression = { [string]$_.Record.Name }; Descending = $false })

    $out = [System.Collections.Generic.List[object]]::new()
    $used = 0
    foreach ($row in $ordered) {
        if ($out.Count -ge $K) { break }
        $len = ([string]$row.Record.Body).Length
        if (($used + $len) -gt $CapChars) { continue }   # drop this whole fact, try the next
        $out.Add($row.Record)
        $used += $len
    }
    return @($out)
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemorySelect.Tests.ps1 -Output Detailed"`
Expected: PASS, 9 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Select-GenAIRecalledMemory.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Select-GenAIRecalledMemory.ps1 tests/Private.MemorySelect.Tests.ps1
git commit -m "feat(memory): select recalled facts (threshold, top-K, whole-fact cap, stable order)"
```

---

### Task 5: `Format-GenAIRecalledMemory` — the injected block, with the wikilink hop

> **⚠ Superseded — the Step 3 code below has a Critical defect.** Its final
> `Substring(0, $CapChars)` acts as the *primary* truncation mechanism, not a backstop, and cuts
> recalled fact **bodies** mid-word: a 5985-char body that `Select-GenAIRecalledMemory -CapChars 6000`
> legitimately admits (Select counts only `Body.Length`) overflows once this function's header and
> per-fact headings are added, and the blind slice then cuts mid-token — feeding the model a
> half-sentence presented as complete recalled truth. It also mixes a case-insensitive `@{}` lookup
> with case-sensitive `HashSet`s, so `[[Bravo]]` is not recognised as an already-recalled `bravo`.
> The shipped implementation checks each whole unit against the remaining budget (mirroring
> `Format-GenAIMemoryIndex`), truncates an unavoidably-oversized body at a word boundary **with an
> explicit marker** rather than dropping or silently slicing it, and uses one case-insensitive
> comparer throughout. **Read `Private/Format-GenAIRecalledMemory.ps1` on disk, not the block below.**

**Files:**
- Create: `Private/Format-GenAIRecalledMemory.ps1`
- Test: `tests/Private.MemoryRecallFormat.Tests.ps1`

**Interfaces:**
- Consumes: chosen records from `Select-GenAIRecalledMemory` (Task 4), plus all records for resolving links.
- Produces: `Format-GenAIRecalledMemory -Recalled <object[]> [-AllMemories <object[]>] [-CapChars <int>] -> <string>` — `''` when nothing is recalled.

**Hop contract (exact):** scan recalled **bodies** for `[[name]]`; for each distinct link, if it resolves to a record in `-AllMemories` that is **not already recalled**, append one index line `- <name> (<type>): <description>`. Hop lines are appended **after** all bodies, count against `-CapChars`, are **never recursed**, and a dangling link is silently ignored.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryRecallFormat.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Format-GenAIRecalledMemory' {
    It 'returns an empty string when nothing was recalled' {
        InModuleScope PowerGenAI {
            Format-GenAIRecalledMemory -Recalled @() | Should -Be ''
        }
    }
    It 'renders a header and each recalled body' {
        InModuleScope PowerGenAI {
            $r = @(@{ Name = 'alpha'; Type = 'project'; Description = 'd'; Body = 'the alpha fact' })
            $txt = Format-GenAIRecalledMemory -Recalled $r
            $txt | Should -Match 'RECALLED'
            $txt | Should -Match 'alpha'
            $txt | Should -Match 'the alpha fact'
        }
    }
    It 'adds a see-also index line for a wikilink, not the linked body' {
        InModuleScope PowerGenAI {
            $r = @(@{ Name = 'alpha'; Type = 'project'; Description = 'da'; Body = 'see [[bravo]] for more' })
            $all = $r + @(@{ Name = 'bravo'; Type = 'reference'; Description = 'db'; Body = 'BRAVO-BODY-TEXT' })
            $txt = Format-GenAIRecalledMemory -Recalled $r -AllMemories $all
            $txt | Should -Match 'bravo'
            $txt | Should -Match 'db'
            $txt | Should -Not -Match 'BRAVO-BODY-TEXT'
        }
    }
    It 'skips a link to a fact already recalled in full' {
        InModuleScope PowerGenAI {
            $r = @(
                @{ Name = 'alpha'; Type = 'project'; Description = 'da'; Body = 'see [[bravo]]' }
                @{ Name = 'bravo'; Type = 'project'; Description = 'db'; Body = 'bravo body' }
            )
            $txt = Format-GenAIRecalledMemory -Recalled $r -AllMemories $r
            # 'bravo' appears as a recalled fact heading, but there must be no see-also section for it
            $txt | Should -Not -Match 'See also'
        }
    }
    It 'silently ignores a dangling wikilink' {
        InModuleScope PowerGenAI {
            $r = @(@{ Name = 'alpha'; Type = 'project'; Description = 'da'; Body = 'see [[ghost]]' })
            $txt = Format-GenAIRecalledMemory -Recalled $r -AllMemories $r
            { Format-GenAIRecalledMemory -Recalled $r -AllMemories $r } | Should -Not -Throw
            $txt | Should -Not -Match 'See also'
        }
    }
    It 'does not recurse: a hop line does not pull in the linked fact of a linked fact' {
        InModuleScope PowerGenAI {
            $r = @(@{ Name = 'alpha'; Type = 'project'; Description = 'da'; Body = 'see [[bravo]]' })
            $all = $r + @(
                @{ Name = 'bravo'; Type = 'project'; Description = 'db'; Body = 'see [[charlie]]' }
                @{ Name = 'charlie'; Type = 'project'; Description = 'CHARLIE-DESC'; Body = 'c' }
            )
            $txt = Format-GenAIRecalledMemory -Recalled $r -AllMemories $all
            $txt | Should -Match 'bravo'
            $txt | Should -Not -Match 'CHARLIE-DESC'
        }
    }
    It 'never exceeds the cap' {
        InModuleScope PowerGenAI {
            $r = @(@{ Name = 'big'; Type = 'project'; Description = 'd'; Body = ('x' * 5000) })
            (Format-GenAIRecalledMemory -Recalled $r -CapChars 500).Length | Should -BeLessOrEqual 500
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryRecallFormat.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Format-GenAIRecalledMemory' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Private/Format-GenAIRecalledMemory.ps1
function Format-GenAIRecalledMemory {
    <#
    .SYNOPSIS
        Renders the recalled-fact block injected into the standing prompt for one turn.
    .DESCRIPTION
        Pure helper (no I/O). Emits a header, then each recalled fact's full body under its name,
        then an optional "See also" section of index lines for one hop of [[wikilinks]] found in
        those bodies.

        Hop rules: one hop only, never recursed; a linked fact contributes its index line (name,
        type, description) and NEVER its body, so "see also" stays cheap; a link to a fact already
        recalled in full is skipped; a dangling link is silently ignored, because dangling links are
        expected in a hand-editable wiki and must not surface as noise in the prompt.

        Hop lines are appended AFTER all bodies and count against -CapChars, so a see-also line can
        never displace an actual recalled body. A final clamp guarantees the cap.
    .PARAMETER Recalled
        The chosen records (Select-GenAIRecalledMemory output).
    .PARAMETER AllMemories
        All known records, used only to resolve [[wikilinks]].
    .PARAMETER CapChars
        Hard cap for the rendered block (default 6000).
    .EXAMPLE
        Format-GenAIRecalledMemory -Recalled $sel -AllMemories $script:GenAIMemory
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyCollection()][object[]]$Recalled = @(),
        [AllowEmptyCollection()][object[]]$AllMemories = @(),
        [int]$CapChars = 6000
    )

    $items = @($Recalled | Where-Object { $_ -and -not [string]::IsNullOrWhiteSpace([string]$_.Name) })
    if ($items.Count -eq 0 -or $CapChars -le 0) { return '' }

    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append('RECALLED MEMORY (full text of the facts relevant to this message).')
    foreach ($m in $items) {
        [void]$sb.Append("`n`n## $([string]$m.Name)`n")
        [void]$sb.Append(([string]$m.Body).Trim())
    }

    # One hop of [[wikilinks]] from the recalled bodies -> index lines only.
    $recalledNames = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]@($items | ForEach-Object { [string]$_.Name }))
    $byName = @{}
    foreach ($a in @($AllMemories)) {
        if ($a -and -not [string]::IsNullOrWhiteSpace([string]$a.Name)) { $byName[[string]$a.Name] = $a }
    }
    $hops = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($m in $items) {
        foreach ($mt in [regex]::Matches([string]$m.Body, '\[\[([^\]\r\n]+)\]\]')) {
            $link = $mt.Groups[1].Value.Trim()
            if ($recalledNames.Contains($link)) { continue }   # already present in full
            if (-not $byName.ContainsKey($link)) { continue }  # dangling: ignore silently
            if (-not $seen.Add($link)) { continue }
            $l = $byName[$link]
            $hops.Add("- $link ($([string]$l.Type)): $([string]$l.Description)")
        }
    }
    if ($hops.Count -gt 0) {
        [void]$sb.Append("`n`nSee also (names and summaries only - ask if you need one in full):`n")
        [void]$sb.Append(($hops -join "`n"))
    }

    $text = $sb.ToString()
    if ($text.Length -gt $CapChars) { $text = $text.Substring(0, $CapChars) }
    return $text
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryRecallFormat.Tests.ps1 -Output Detailed"`
Expected: PASS, 7 tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Format-GenAIRecalledMemory.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Format-GenAIRecalledMemory.ps1 tests/Private.MemoryRecallFormat.Tests.ps1
git commit -m "feat(memory): render the recalled-fact block with a one-hop wikilink see-also"
```

---

### Task 6: `Update-GenAIRecallBlock` + inject it as `Get-GenAISystemPrompt` part 3

**Files:**
- Create: `Private/Update-GenAIRecallBlock.ps1`
- Modify: `Private/Get-GenAISystemPrompt.ps1`, `PowerGenAI.psm1` (initialize the new `$script:` variables)
- Test: `tests/Private.MemoryRecallWiring.Tests.ps1`

**Interfaces:**
- Consumes: `Select-GenAIRecalledMemory` (Task 4), `Format-GenAIRecalledMemory` (Task 5), `$script:GenAIMemory` (Sub-project A).
- Produces:
  - `Update-GenAIRecallBlock -UserText <string> [-AssistantText <string>] -> <void>` — sets `$script:GenAIRecalledBlock` (string, `''` when nothing) and `$script:GenAIRecalledNames` (string array, for the notice in Task 7).
  - `Get-GenAISystemPrompt` returns project context → memory index → **recalled block** → role.

**Why module state rather than a parameter:** see the plan's "Deviation from the spec". `Invoke-GenAIClaudeTurn` is called from *inside* `Invoke-GenAIChatTurn`, and each computes its own system prompt. Reading module state means recall reaches both providers without either call site knowing about it — the two-consumer trap becomes structurally impossible.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryRecallWiring.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Update-GenAIRecallBlock' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:GenAIMemory = @(
                @{ Name = 'pester-pin'; Type = 'project'; Description = 'suite needs five'; Triggers = @('pester'); Body = 'pin to Pester 5'; Source = 'human' }
            )
            $script:GenAIRecalledBlock = ''
            $script:GenAIRecalledNames = @()
            $script:genAIRecallForced = @()
        }
    }
    It 'sets the block and the names when a fact matches' {
        InModuleScope PowerGenAI {
            Update-GenAIRecallBlock -UserText 'why does pester fail' -AssistantText ''
            $script:GenAIRecalledBlock | Should -Match 'pin to Pester 5'
            @($script:GenAIRecalledNames) | Should -Contain 'pester-pin'
        }
    }
    It 'clears the block when nothing matches' {
        InModuleScope PowerGenAI {
            Update-GenAIRecallBlock -UserText 'kubernetes helm' -AssistantText ''
            $script:GenAIRecalledBlock | Should -Be ''
            @($script:GenAIRecalledNames).Count | Should -Be 0
        }
    }
    It 'consumes a forced recall once and then clears it' {
        InModuleScope PowerGenAI {
            $script:genAIRecallForced = @('pester-pin')
            Update-GenAIRecallBlock -UserText 'nothing relevant' -AssistantText ''
            @($script:GenAIRecalledNames) | Should -Contain 'pester-pin'
            @($script:genAIRecallForced).Count | Should -Be 0
            Update-GenAIRecallBlock -UserText 'nothing relevant' -AssistantText ''
            @($script:GenAIRecalledNames).Count | Should -Be 0
        }
    }
    It 'does not throw when the memory cache is empty' {
        InModuleScope PowerGenAI {
            $script:GenAIMemory = @()
            { Update-GenAIRecallBlock -UserText 'anything' } | Should -Not -Throw
            $script:GenAIRecalledBlock | Should -Be ''
        }
    }
}

Describe 'Get-GenAISystemPrompt with recall' {
    It 'places the recalled block after the index and before the role' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'PROJECTCTX'
            $script:GenAIMemoryIndex = 'MEMIDX'
            $script:GenAIRecalledBlock = 'RECALLBLOCK'
            $script:genAIActiveRole = @{ Name = 'r'; System = 'ROLESYS' }
            $s = Get-GenAISystemPrompt
            $s.IndexOf('PROJECTCTX') | Should -BeLessThan $s.IndexOf('MEMIDX')
            $s.IndexOf('MEMIDX')     | Should -BeLessThan $s.IndexOf('RECALLBLOCK')
            $s.IndexOf('RECALLBLOCK')| Should -BeLessThan $s.IndexOf('ROLESYS')
        }
    }
    It 'omits the recall part when the block is empty' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'ONLYCTX'
            $script:GenAIMemoryIndex = ''
            $script:GenAIRecalledBlock = ''
            $script:genAIActiveRole = $null
            Get-GenAISystemPrompt | Should -Be 'ONLYCTX'
        }
    }
    It 'tolerates the recall variable being unset' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'CTX'
            $script:GenAIMemoryIndex = ''
            $script:genAIActiveRole = $null
            Remove-Variable -Name GenAIRecalledBlock -Scope Script -ErrorAction SilentlyContinue
            { Get-GenAISystemPrompt } | Should -Not -Throw
            Get-GenAISystemPrompt | Should -Be 'CTX'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryRecallWiring.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Update-GenAIRecallBlock' is not recognized`, and the ordering test fails because the block is not yet part of the prompt.

- [ ] **Step 3: Write `Update-GenAIRecallBlock`**

```powershell
# Private/Update-GenAIRecallBlock.ps1
function Update-GenAIRecallBlock {
    <#
    .SYNOPSIS
        Computes this turn's recalled-memory block into module state.
    .DESCRIPTION
        Scores the cached memory store against the turn text, formats the chosen bodies, and stores
        the result in $script:GenAIRecalledBlock (the string Get-GenAISystemPrompt injects) plus
        $script:GenAIRecalledNames (what the TUI notice reports).

        Called ONCE per turn, before the system prompt is composed. Using module state rather than a
        parameter is deliberate: Invoke-GenAIClaudeTurn is called from inside Invoke-GenAIChatTurn and
        composes its OWN system prompt, so a parameter would have to be threaded through both call
        sites - and any future caller that forgot would silently lose recall on that provider.

        Also consumes $script:genAIRecallForced (set by /recall) exactly once, matching /attach's
        one-shot semantics.
    .PARAMETER UserText
        The user's message for this turn.
    .PARAMETER AssistantText
        The previous assistant reply, scored at half weight.
    .EXAMPLE
        Update-GenAIRecallBlock -UserText $userInput -AssistantText $lastReply
    .NOTES
        PowerShell 7.6+. Private (not exported). Mutates module state; no I/O.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Populates in-memory module state for the current turn; no system state changes.')]
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$UserText = '',
        [AllowEmptyString()][string]$AssistantText = ''
    )

    $forced = @($script:genAIRecallForced)
    $script:genAIRecallForced = @()          # one-shot, like /attach

    $chosen = @(Select-GenAIRecalledMemory -Memories @($script:GenAIMemory) `
        -UserText $UserText -AssistantText $AssistantText -Force $forced)

    $script:GenAIRecalledNames = @($chosen | ForEach-Object { [string]$_.Name })
    $script:GenAIRecalledBlock = Format-GenAIRecalledMemory -Recalled $chosen -AllMemories @($script:GenAIMemory)
}
```

- [ ] **Step 4: Add the block as part 3 of `Get-GenAISystemPrompt`**

In `Private/Get-GenAISystemPrompt.ps1`, insert this block immediately after the existing memory-index `if` and before the role `if`:

```powershell
    # Recalled fact bodies for THIS turn (computed by Update-GenAIRecallBlock, capped in
    # Format-GenAIRecalledMemory). After the index so the model sees what exists before what is
    # quoted in full, and before the role so the persona's instructions stay last.
    if (-not [string]::IsNullOrWhiteSpace([string]$script:GenAIRecalledBlock)) {
        $parts.Add([string]$script:GenAIRecalledBlock)
    }
```

Update the function's `.SYNOPSIS`/`.DESCRIPTION` to describe four parts instead of three.

- [ ] **Step 5: Initialize the new state in the loader**

In `PowerGenAI.psm1`, beside the existing `$script:GenAIMemory` / `$script:GenAIMemoryIndex` initialization, add:

```powershell
$script:GenAIRecalledBlock = ''
$script:GenAIRecalledNames = @()
$script:genAIRecallForced = @()
```

- [ ] **Step 6: Run the tests and the full suite**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryRecallWiring.Tests.ps1 -Output Detailed"`
Expected: PASS, 7 tests.
Run: `pwsh -NoProfile -File ./build.ps1 -Task Test`
Expected: green — existing `Get-GenAISystemPrompt` tests must still pass (the change is additive), and module import must not break.

- [ ] **Step 7: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Update-GenAIRecallBlock.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Get-GenAISystemPrompt.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./PowerGenAI.psm1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Update-GenAIRecallBlock.ps1 Private/Get-GenAISystemPrompt.ps1 PowerGenAI.psm1 tests/Private.MemoryRecallWiring.Tests.ps1
git commit -m "feat(memory): inject per-turn recalled bodies as the standing prompt's third part"
```

---

### Task 7: Call it on the turn path + the `Recalled:` notice

> **⚠ Corrected during execution — the Step 3 instruction rests on a false premise.**
> `Invoke-GenAIHeadlessChat` does **not** compose its own system prompt; it delegates to
> `Invoke-GenAIChatTurn`, which is the single call site reaching `Get-GenAISystemPrompt`. So there is
> nothing in the headless file to hook, and placing the notice unconditionally inside the shared turn
> function would fire it in headless via `Write-Host`, corrupting the `-OutputFormat json` contract —
> violating this very task's own stated requirement. The shipped fix gates the notice on
> **`$script:genAITuiActive`** (the signal `Write-GenAIOutput` itself already branches on, set by
> `Enter-GenAITui`), adds no new module state, keeps the notice ahead of the streamed reply, and adds a
> test proving recall still happens while the notice stays silent when the TUI is not live. The
> `Invoke-GenAIHeadlessChat.ps1` edit is dropped. Caught by the Task 7 implementer before writing code.

**Files:**
- Modify: `Private/Invoke-GenAIChatTurn.ps1` (compute recall before the system prompt is built at line 43), `Private/Invoke-GenAIHeadlessChat.ps1` (headless turns get recall too)
- Test: `tests/Private.MemoryRecallTurn.Tests.ps1`

**Interfaces:**
- Consumes: `Update-GenAIRecallBlock` (Task 6), `Write-GenAIOutput` (existing dual-mode sink), `$script:GenAIRecalledNames`.
- Produces: recall computed on every turn for **both** providers; a dim one-line notice when anything was injected.

**Why the notice is required, not cosmetic:** injected content changes the reply, so the user must be able to attribute it. It is the read-time counterpart to Sub-project A's `source` column.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Private.MemoryRecallTurn.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Recall on the turn path' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:GenAIMemory = @(
                @{ Name = 'pester-pin'; Type = 'project'; Description = 'suite needs five'; Triggers = @('pester'); Body = 'pin to Pester 5'; Source = 'human' }
            )
            $script:GenAIRecalledBlock = ''
            $script:GenAIRecalledNames = @()
            $script:genAIRecallForced = @()
            $script:genAIChatHistory = @()
        }
    }
    It 'computes the recall block from the user input before the prompt is composed' {
        InModuleScope PowerGenAI {
            Mock Write-GenAIOutput { }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'ok' }
            Mock Invoke-GenAIStreamCall { 'ok' }
            Invoke-GenAIChatTurn -UserInput 'why does pester fail' 6>$null | Out-Null
            $script:GenAIRecalledBlock | Should -Match 'pin to Pester 5'
        }
    }
    It 'scores the previous assistant reply at half weight' {
        InModuleScope PowerGenAI {
            Mock Write-GenAIOutput { }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'ok' }
            Mock Invoke-GenAIStreamCall { 'ok' }
            $script:genAIChatHistory = @(
                @{ role = 'user'; content = 'earlier' }
                @{ role = 'assistant'; content = 'you should check pester' }
            )
            # 'pester' only in the assistant reply scores 3 - below the threshold of 6.
            Invoke-GenAIChatTurn -UserInput 'and now what' 6>$null | Out-Null
            $script:GenAIRecalledBlock | Should -Be ''
        }
    }
    It 'prints a dim notice naming what was recalled' {
        InModuleScope PowerGenAI {
            $said = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $said.Add([string]$Text) }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'ok' }
            Mock Invoke-GenAIStreamCall { 'ok' }
            Invoke-GenAIChatTurn -UserInput 'why does pester fail' 6>$null | Out-Null
            ($said -join "`n") | Should -Match 'Recalled:.*pester-pin'
        }
    }
    It 'prints no notice when nothing was recalled' {
        InModuleScope PowerGenAI {
            $said = [System.Collections.Generic.List[string]]::new()
            Mock Write-GenAIOutput { $said.Add([string]$Text) }
            Mock Invoke-GenAIRestCall { New-GatewayResponse -Content 'ok' }
            Mock Invoke-GenAIStreamCall { 'ok' }
            Invoke-GenAIChatTurn -UserInput 'kubernetes helm charts' 6>$null | Out-Null
            ($said -join "`n") | Should -Not -Match 'Recalled:'
        }
    }
    It 'reaches the claude provider, which composes its own system prompt' {
        # This is the hazard the spec calls out: there are TWO system-prompt call sites on the turn
        # path. Because the block is module state rather than a parameter, the claude path picks it up
        # without knowing recall exists. Invoke-GenAIClaudeTurn writes the composed prompt to a temp
        # file and passes --system-prompt-file, so capture that path inside the mocked CLI invoker and
        # read it. If anyone converts recall back to a parameter, this test fails.
        InModuleScope PowerGenAI {
            $script:GenAIRecalledBlock = 'RECALL-VISIBLE-TO-CLAUDE'
            $script:genAIChatHistory = @()
            $script:genAIClaudeSessionId = $null
            $script:seenSystemText = ''
            Mock Invoke-GenAIClaudeCliProcess {
                param($Arguments, $StdinText)
                $a = @($Arguments)
                $i = [array]::IndexOf($a, '--system-prompt-file')
                if ($i -ge 0 -and ($i + 1) -lt $a.Count) {
                    $script:seenSystemText = [System.IO.File]::ReadAllText([string]$a[$i + 1])
                }
                @{ ExitCode = 0; Result = 'ok'; SessionId = 's1'; Usage = $null; IsError = $false }
            }
            Invoke-GenAIClaudeTurn -UserInput 'anything at all' | Out-Null
            $script:seenSystemText | Should -Match 'RECALL-VISIBLE-TO-CLAUDE'
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryRecallTurn.Tests.ps1 -Output Detailed"`
Expected: FAIL — the block stays `''` and no notice is printed, because nothing calls `Update-GenAIRecallBlock` yet.

- [ ] **Step 3: Wire the turn path**

In `Private/Invoke-GenAIChatTurn.ps1`, immediately **before** the `$systemPrompt = Get-GenAISystemPrompt` line (currently line 43, after `$effectiveInput` has been built from the user input and any attachment), insert:

```powershell
    # Recall runs BEFORE the system prompt is composed, and writes module state rather than taking a
    # parameter - Invoke-GenAIClaudeTurn composes its own prompt further down, and reading state means
    # both providers get recall without either call site knowing about it.
    $lastAssistant = ''
    $priorAssistant = @(@($script:genAIChatHistory) | Where-Object { $_.role -eq 'assistant' })
    if ($priorAssistant.Count -gt 0) { $lastAssistant = [string]$priorAssistant[-1].content }
    Update-GenAIRecallBlock -UserText $effectiveInput -AssistantText $lastAssistant
    if (@($script:GenAIRecalledNames).Count -gt 0) {
        Write-GenAIOutput -Text ("  Recalled: " + (@($script:GenAIRecalledNames) -join ', ')) -Color 'notice-dim'
    }
```

Then do the same in `Private/Invoke-GenAIHeadlessChat.ps1` before its own prompt composition, **without** the notice (headless output must stay machine-parseable — its `-OutputFormat json` contract has no place for a notice line).

Note: if `Write-GenAIOutput`'s parameters differ from `-Text`/`-Color`, match its actual signature — read the file first.

- [ ] **Step 4: Run the tests and the full suite**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Private.MemoryRecallTurn.Tests.ps1 -Output Detailed"`
Expected: PASS, 4 tests.
Run: `pwsh -NoProfile -File ./build.ps1 -Task Test`
Expected: green, no regressions in the existing chat-turn tests.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Invoke-GenAIChatTurn.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Private/Invoke-GenAIHeadlessChat.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Private/Invoke-GenAIChatTurn.ps1 Private/Invoke-GenAIHeadlessChat.ps1 tests/Private.MemoryRecallTurn.Tests.ps1
git commit -m "feat(memory): compute recall per turn and surface a dim Recalled notice"
```

---

### Task 8: `/recall <name>` — the manual override

**Files:**
- Create: `Public/Invoke-GenAIRecall.ps1`
- Test: `tests/Public.Recall.Tests.ps1`

**Interfaces:**
- Consumes: `$script:GenAIMemory`, `$script:genAIRecallForced` (Task 6 consumes and clears it).
- Produces: `Invoke-GenAIRecall -CommandInput <string> -> <void>`, registered as `/recall`.

**Semantics:** `/recall <name>` queues that fact to be force-injected into the **next** turn regardless of score — `/attach`'s one-shot shape. Bare `/recall` lists what is currently queued. An unknown name reports an actionable error and queues nothing.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/Public.Recall.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAIRecall (/recall)' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:GenAIMemory = @(
                @{ Name = 'pester-pin'; Type = 'project'; Description = 'suite needs five'; Triggers = @('pester'); Body = 'pin to Pester 5'; Source = 'human'; Scope = 'workspace' }
            )
            $script:genAIRecallForced = @()
        }
    }
    It 'registers the recall slash command' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('recall') | Should -BeTrue
            $script:GenAISlashCommands['recall'].Type | Should -Be 'Action'
        }
    }
    It 'queues a known fact for the next turn' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Invoke-GenAIRecall -CommandInput 'pester-pin'
            @($script:genAIRecallForced) | Should -Contain 'pester-pin'
        }
    }
    It 'reports an actionable error and queues nothing for an unknown name' {
        InModuleScope PowerGenAI {
            $said = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $said.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Invoke-GenAIRecall -CommandInput 'ghost'
            @($script:genAIRecallForced).Count | Should -Be 0
            ($said -join "`n") | Should -Match 'No memory named'
        }
    }
    It 'does not queue the same fact twice' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Invoke-GenAIRecall -CommandInput 'pester-pin'
            Invoke-GenAIRecall -CommandInput 'pester-pin'
            @($script:genAIRecallForced).Count | Should -Be 1
        }
    }
    It 'bare recall lists what is queued' {
        InModuleScope PowerGenAI {
            $said = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $said.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            $script:genAIRecallForced = @('pester-pin')
            Invoke-GenAIRecall -CommandInput ''
            ($said -join "`n") | Should -Match 'pester-pin'
        }
    }
    It 'is consumed by the next recall computation and not the one after' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Invoke-GenAIRecall -CommandInput 'pester-pin'
            Update-GenAIRecallBlock -UserText 'totally unrelated' -AssistantText ''
            @($script:GenAIRecalledNames) | Should -Contain 'pester-pin'
            Update-GenAIRecallBlock -UserText 'totally unrelated' -AssistantText ''
            @($script:GenAIRecalledNames).Count | Should -Be 0
        }
    }
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Recall.Tests.ps1 -Output Detailed"`
Expected: FAIL — `'Invoke-GenAIRecall' is not recognized`.

- [ ] **Step 3: Write the implementation**

```powershell
# Public/Invoke-GenAIRecall.ps1
function Invoke-GenAIRecall {
    <#
    .SYNOPSIS
        Forces a remembered fact into the next turn regardless of its relevance score (/recall).
    .DESCRIPTION
        The lexical scorer is deliberately imprecise - it cannot match paraphrases. /recall is the
        escape hatch that makes that imprecision acceptable: name a fact and its full body is injected
        into the NEXT turn whatever it scores, using /attach's one-shot semantics (consumed by the
        next turn, not sticky).

        Bare /recall lists what is currently queued. An unknown name queues nothing and says so.
        No AI call.
    .PARAMETER CommandInput
        A memory name, or empty to list the queue.
    .EXAMPLE
        Invoke-GenAIRecall -CommandInput 'pester-5-pinned'
    .NOTES
        PowerShell 7.6+. Registered as the /recall slash command.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Queues an in-memory, one-shot recall request at explicit user request.')]
    [CmdletBinding()]
    param([string]$CommandInput = '')

    if ($null -eq $script:genAIRecallForced) { $script:genAIRecallForced = @() }
    $name = ([string]$CommandInput).Trim()

    if ([string]::IsNullOrWhiteSpace($name)) {
        $q = @($script:genAIRecallForced)
        if ($q.Count -eq 0) {
            Write-Host "`n• Nothing queued. Usage: /recall <name> (see /memory list).`n" -ForegroundColor Yellow
        } else {
            Write-Host "`nQueued for the next turn: $($q -join ', ')`n" -ForegroundColor Cyan
        }
        return
    }

    $match = @(@($script:GenAIMemory) | Where-Object { [string]$_.Name -eq $name }) | Select-Object -First 1
    if (-not $match) {
        Write-Host "`n• No memory named '$name'. Try /memory list.`n" -ForegroundColor Yellow
        return
    }
    if (@($script:genAIRecallForced) -notcontains $name) {
        $script:genAIRecallForced = @(@($script:genAIRecallForced) + $name)
    }
    Write-Host "`n• '$name' will be recalled in full on your next message.`n" -ForegroundColor Cyan
}

Register-GenAISlashCommand -Name "recall" -Description "Force a remembered fact into the next turn (/recall <name>)" -Type "Action" -Action {
    param($CommandInput)
    Invoke-GenAIRecall -CommandInput $CommandInput
}
```

- [ ] **Step 4: Run the test to verify it passes**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Public.Recall.Tests.ps1 -Output Detailed"`
Expected: PASS, 6 tests.

> The two docs drift guards now fail because `recall` is registered but undocumented. Task 9 closes them — expected, not a regression.

- [ ] **Step 5: Lint and commit**

```bash
pwsh -NoProfile -Command "Invoke-ScriptAnalyzer -Path ./Public/Invoke-GenAIRecall.ps1 -Settings ./PSScriptAnalyzerSettings.psd1"
git add Public/Invoke-GenAIRecall.ps1 tests/Public.Recall.Tests.ps1
git commit -m "feat(memory): /recall forces a fact into the next turn"
```

---

### Task 9: Docs — README, `/help` category, CLAUDE.md (closes both drift guards)

**Files:**
- Modify: `README.md`, `Private/Get-GenAIHelpCategories.ps1`, `CLAUDE.md`
- Test: the existing `tests/Docs.ReadmeCoverage.Tests.ps1` and `tests/Docs.HelpCoverage.Tests.ps1`

**Interfaces:** none (documentation only).

- [ ] **Step 1: Run the guards to watch them fail**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Docs.ReadmeCoverage.Tests.ps1,./tests/Docs.HelpCoverage.Tests.ps1 -Output Detailed"`
Expected: FAIL — both name `recall` as missing.

- [ ] **Step 2: Add `recall` to the help taxonomy**

In `Private/Get-GenAIHelpCategories.ps1`, add `'recall'` to the `SESSIONS & CONTEXT` category's `Commands` array, immediately after `'memory'` (that row already contains `remember` and `memory`).

- [ ] **Step 3: Add the README command row**

In `README.md`, in the **Personas & context** command table, immediately after the `/memory` row, add:

```markdown
| `/recall <name>` | Force a remembered fact into your next message in full, whatever it scores |
```

- [ ] **Step 4: Extend the README Memory section**

In `README.md`, append to the `## Memory` section:

```markdown
**Relevance recall.** Each turn, PowerGenAI scores your facts against your message (and, at half
weight, its own previous reply) and injects the **full bodies** of the top matches — up to 3 facts and
6000 characters — alongside the always-on index. A match is scored on `triggers` (heaviest), then
`name` and `description`, then `body`; one trigger word in your own message is enough to qualify.
`/remember` derives trigger keywords from your fact automatically, and you can edit the `triggers:`
line to tune what fires.

When anything is injected you get a dim `Recalled: <names>` line, so an answer is never silently
shaped by a fact you cannot see. If the scorer misses — it matches words, not meaning, so it will —
**`/recall <name>`** forces a fact in for your next message.

A recalled fact's `[[wikilinks]]` contribute one hop of "see also" names and summaries, never whole
bodies, so linking facts together stays cheap.
```

- [ ] **Step 5: Update `CLAUDE.md`**

In the `Private/` bullet list, append to the memory paragraph:

```markdown
  Recall (Sub-project B): `Get-GenAIMemoryTokenSet` (the SHARED tokenizer - used for both turn text
  and `/remember`'s derived triggers, so a derived trigger is always matchable) + `Get-GenAIMemoryTriggerWord`
  + `Get-GenAIMemoryScore` (fieldWeight triggers 3 / name+description 2 / body 1, times sourceWeight
  user 2 / assistant 1; a word counts ONCE at its highest field and the user weight wins over summing)
  + `Select-GenAIRecalledMemory` (threshold 6, K 3, 6000-char cap, drops whole facts, ties by name)
  + `Format-GenAIRecalledMemory` (block + one non-recursive `[[wikilink]]` hop as index lines only)
  + `Update-GenAIRecallBlock` (per-turn, sets `$script:GenAIRecalledBlock`/`GenAIRecalledNames`).
  The recalled block is the THIRD part of `Get-GenAISystemPrompt` (project context -> index -> recall
  -> role). It is module state, NOT a parameter, on purpose: `Invoke-GenAIClaudeTurn` composes its own
  prompt inside `Invoke-GenAIChatTurn`, so state makes recall reach both providers without either call
  site knowing - a parameter would have to be threaded through both and would silently break on one.
```

And to the `Public/` list:

```markdown
- Recall: `/recall <name>` (Invoke-GenAIRecall) force-injects one fact into the next turn regardless
  of score, one-shot like `/attach`. It is what makes the scorer's lexical imprecision acceptable.
  Spec: `docs/superpowers/specs/2026-07-25-memory-recall-design.md`.
```

- [ ] **Step 6: Run the guards and the full gate**

Run: `pwsh -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/Docs.ReadmeCoverage.Tests.ps1,./tests/Docs.HelpCoverage.Tests.ps1 -Output Detailed"`
Expected: PASS.
Run: `pwsh -NoProfile -File ./build.ps1 -Task CI`
Expected: fully green — 0 test failures, 0 lint Errors.

- [ ] **Step 7: Commit**

```bash
git add README.md CLAUDE.md Private/Get-GenAIHelpCategories.ps1
git commit -m "docs(memory): README + /help category + CLAUDE.md for relevance recall and /recall"
```

---

## Definition of done (Sub-project B)

- `pwsh -NoProfile -File ./build.ps1 -Task CI` fully green (0 failures, 0 lint Errors).
- A turn mentioning a fact's trigger word injects that fact's full body; an unrelated turn injects nothing.
- A trigger word appearing **only** in the previous assistant reply does **not** clear the threshold.
- `/remember` writes non-empty derived triggers, and those triggers are matchable by the scorer.
- The injected block is capped at 6000 chars and drops whole facts rather than truncating one.
- Recall reaches **both** the http and claude providers (module state, no per-caller parameter).
- Every injection prints a `Recalled:` notice; nothing injected prints nothing.
- `/recall <name>` forces a fact in for exactly one turn.
- No AI call and no `distilled` memory can be produced anywhere in this sub-project.

## Not in this sub-project

- **Gated AI distillation** (`source: distilled`, fast-model extraction, per-item confirm, audit log) — Sub-project C.
- **Git history for the memory dir, staleness nudges** — Sub-project D.
- **Stemming, embeddings, CJK segmentation** — explicit non-goals; see the spec's "Known limitations".
