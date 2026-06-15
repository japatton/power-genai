# Claude-Provider Token Streaming Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Per `docs/superpowers/specs/2026-06-14-claude-streaming-design.md`: the claude provider streams tokens via `claude -p --output-format stream-json`, with the buffered turn as the fallback.

**Architecture:** T1 pure stream-json line parser. T2 thin subprocess line-streamer + the `Invoke-GenAIClaudeTurn` dispatcher refactor (buffered/stream). T3 the `Invoke-GenAIChatTurn` cli branch streams with a buffered fallback. T4 docs + CI.

**Tech Stack:** PowerShell 7.6, Pester 5. The parser is pure/tested; the subprocess streamer is thin/CI-untested (real CLI), like the existing Invoke-GenAIClaudeCliProcess; the turn/chat logic is tested by mocking the process wrappers.

**Conventions binding every task:**
- Interactive shell is 5.1; module imports ONLY under pwsh. Pester via: `pwsh -NoProfile -Command "Set-Location 'C:\Users\jason\code\power-genai'; Import-Module Pester -MinimumVersion 5.0; Invoke-Pester -Path ./tests/<file> -Output Detailed"`. `./build.ps1` self-re-execs.
- New files ASCII. Existing files carry BOMs - edit text only. CBH with `.NOTES PowerShell 7.6+.`
- If an anchor mismatches, STOP and report BLOCKED quoting what you found.
- Commit per task with the message given.

---

### Task 1: Pure parser - `ConvertFrom-GenAIClaudeStreamLine`

**Files:**
- Create: `Private/ConvertFrom-GenAIClaudeStreamLine.ps1`
- Test: `tests/Private.ClaudeStreamParse.Tests.ps1` (new)

- [ ] **Step 1: Write the failing tests**

```powershell
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertFrom-GenAIClaudeStreamLine' {
    It 'extracts a text delta from a content_block_delta stream_event' {
        InModuleScope PowerGenAI {
            $line = @{ type = 'stream_event'; event = @{ type = 'content_block_delta'; delta = @{ type = 'text_delta'; text = 'Hello' } } } | ConvertTo-Json -Depth 6 -Compress
            $p = ConvertFrom-GenAIClaudeStreamLine -Line $line
            $p.Text | Should -Be 'Hello'
            $p.Done | Should -BeFalse
        }
    }
    It 'parses the result event: Done, SessionId, OpenAI-mapped Usage, IsError' {
        InModuleScope PowerGenAI {
            $line = @{ type = 'result'; is_error = $false; result = 'full'; session_id = 'sess-9'; usage = @{ input_tokens = 100; output_tokens = 20 } } | ConvertTo-Json -Depth 6 -Compress
            $p = ConvertFrom-GenAIClaudeStreamLine -Line $line
            $p.Done | Should -BeTrue
            $p.SessionId | Should -Be 'sess-9'
            $p.Usage.prompt_tokens | Should -Be 100
            $p.Usage.completion_tokens | Should -Be 20
            $p.Usage.total_tokens | Should -Be 120
            $p.IsError | Should -BeFalse
        }
    }
    It 'flags an error result' {
        InModuleScope PowerGenAI {
            $line = @{ type = 'result'; is_error = $true; result = 'overloaded'; session_id = 's' } | ConvertTo-Json -Compress
            $p = ConvertFrom-GenAIClaudeStreamLine -Line $line
            $p.Done | Should -BeTrue
            $p.IsError | Should -BeTrue
        }
    }
    It 'returns defaults for a non-text event (system/init)' {
        InModuleScope PowerGenAI {
            $line = @{ type = 'system'; subtype = 'init'; session_id = 's'; tools = @() } | ConvertTo-Json -Compress
            $p = ConvertFrom-GenAIClaudeStreamLine -Line $line
            $p.Text | Should -Be ''
            $p.Done | Should -BeFalse
        }
    }
    It 'never throws on malformed JSON or blank lines' {
        InModuleScope PowerGenAI {
            (ConvertFrom-GenAIClaudeStreamLine -Line '').Text | Should -Be ''
            (ConvertFrom-GenAIClaudeStreamLine -Line '   ').Done | Should -BeFalse
            (ConvertFrom-GenAIClaudeStreamLine -Line '{not json').Text | Should -Be ''
        }
    }
}
```

- [ ] **Step 2: Verify failure.**

- [ ] **Step 3: Implement** - create `Private/ConvertFrom-GenAIClaudeStreamLine.ps1`:

```powershell
function ConvertFrom-GenAIClaudeStreamLine {
    <#
    .SYNOPSIS
        Parses one claude -p --output-format stream-json line into a uniform event.
    .DESCRIPTION
        Mirrors ConvertFrom-GenAIStreamChunk (the HTTP SSE parser). Returns
        @{ Text; Done; SessionId; Usage; IsError } and NEVER throws:
          - stream_event/content_block_delta/text_delta -> Text = the delta text
          - result -> Done=$true, SessionId, Usage (input_tokens->prompt_tokens,
            output_tokens->completion_tokens, total=sum) when present, IsError=[bool]is_error
          - system/init, assistant snapshots, blank, malformed JSON -> defaults (Text='', Done=$false)
    .PARAMETER Line
        One raw stream-json line.
    .EXAMPLE
        $p = ConvertFrom-GenAIClaudeStreamLine -Line $line
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([string]$Line)

    $result = @{ Text = ''; Done = $false; SessionId = $null; Usage = $null; IsError = $false }
    if ([string]::IsNullOrWhiteSpace($Line)) { return $result }

    $obj = $null
    try { $obj = $Line | ConvertFrom-Json } catch { return $result }
    if ($null -eq $obj) { return $result }

    $type = [string]$obj.type
    if ($type -eq 'stream_event') {
        $ev = $obj.event
        if ($ev -and [string]$ev.type -eq 'content_block_delta' -and $ev.delta -and [string]$ev.delta.type -eq 'text_delta') {
            $result.Text = [string]$ev.delta.text
        }
        return $result
    }
    if ($type -eq 'result') {
        $result.Done = $true
        if ($obj.session_id) { $result.SessionId = [string]$obj.session_id }
        $result.IsError = [bool]$obj.is_error
        if ($obj.usage) {
            $pt = [int]$obj.usage.input_tokens
            $ct = [int]$obj.usage.output_tokens
            $result.Usage = @{ prompt_tokens = $pt; completion_tokens = $ct; total_tokens = ($pt + $ct) }
        }
        return $result
    }
    return $result
}
```

- [ ] **Step 4: Verify pass (5/5).**

- [ ] **Step 5: Commit**
```powershell
git add Private/ConvertFrom-GenAIClaudeStreamLine.ps1 tests/Private.ClaudeStreamParse.Tests.ps1
git commit -m "feat: pure claude stream-json line parser"
```

---

### Task 2: Streamer + `Invoke-GenAIClaudeTurn` dispatcher refactor

**Files:**
- Create: `Private/Invoke-GenAIClaudeStreamProcess.ps1`
- Modify: `Private/Invoke-GenAIClaudeTurn.ps1` (has a BOM - edit text only)
- Test: append to `tests/Private.ClaudeTurn.Tests.ps1`

- [ ] **Step 1: Create the thin streamer** `Private/Invoke-GenAIClaudeStreamProcess.ps1`:

```powershell
function Invoke-GenAIClaudeStreamProcess {
    <#
    .SYNOPSIS
        Runs the claude CLI in stream-json mode, firing -OnChunk per text delta; returns the final result.
    .DESCRIPTION
        The thin, CI-untested streaming counterpart to Invoke-GenAIClaudeCliProcess. Starts claude
        with the given args, writes the prompt to stdin and closes it (claude -p drains stdin before
        generating, so write-then-close avoids the read/write deadlock for normal-size prompts),
        then reads stdout line-by-line: each line goes through ConvertFrom-GenAIClaudeStreamLine;
        text deltas fire & $OnChunk and accumulate the full text; the result event captures the
        session id, usage, and error flag. Returns @{ ExitCode; FullText; SessionId; Usage; IsError }.
    .PARAMETER ArgumentList
        claude arguments (must include --output-format stream-json --verbose).
    .PARAMETER StdinText
        The prompt piped to stdin.
    .PARAMETER OnChunk
        Invoked as & $OnChunk <textDelta> for each streamed text fragment.
    .EXAMPLE
        Invoke-GenAIClaudeStreamProcess -ArgumentList $args -StdinText $p -OnChunk { param($t) Write-Host $t -NoNewline }
    .NOTES
        PowerShell 7.6+. Private (not exported). CI-untested boundary (mocked in tests).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string[]]$ArgumentList,
        [string]$StdinText = '',
        [scriptblock]$OnChunk
    )

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = 'claude'
    foreach ($a in $ArgumentList) { $psi.ArgumentList.Add([string]$a) }
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)

    $proc = [System.Diagnostics.Process]::new()
    $proc.StartInfo = $psi
    [void]$proc.Start()
    $proc.StandardInput.Write($StdinText)
    $proc.StandardInput.Close()

    $full = [System.Text.StringBuilder]::new()
    $sessionId = $null; $usage = $null; $isError = $false
    while (-not $proc.StandardOutput.EndOfStream) {
        $line = $proc.StandardOutput.ReadLine()
        $p = ConvertFrom-GenAIClaudeStreamLine -Line $line
        if ($p.Text) {
            [void]$full.Append($p.Text)
            if ($OnChunk) { & $OnChunk $p.Text }
        }
        if ($p.Done) {
            if ($p.SessionId) { $sessionId = $p.SessionId }
            if ($p.Usage) { $usage = $p.Usage }
            $isError = [bool]$p.IsError
        }
    }
    $proc.WaitForExit()
    return @{ ExitCode = $proc.ExitCode; FullText = $full.ToString(); SessionId = $sessionId; Usage = $usage; IsError = $isError }
}
```

- [ ] **Step 2: Refactor `Invoke-GenAIClaudeTurn`.** Replace the ENTIRE function body (everything after the CBH, from `[CmdletBinding()]` to the final `}`) with:

```powershell
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$UserInput,
        [scriptblock]$OnChunk
    )

    $outputArgs = if ($OnChunk) { @('--output-format', 'stream-json', '--verbose', '--include-partial-messages') } else { @('--output-format', 'json') }
    $baseArgs = @('-p') + $outputArgs + @('--tools', '', '--disallowedTools', 'mcp__*', '--safe-mode')
    if ($script:genAIActiveModel -match '^(sonnet|opus|haiku|fable|claude-)') {
        $baseArgs += @('--model', [string]$script:genAIActiveModel)
    }

    $sysText = Get-GenAISystemPrompt

    $flattenHistory = {
        $parts = [System.Collections.Generic.List[string]]::new()
        foreach ($m in @($script:genAIChatHistory)) {
            $parts.Add(("[" + $m.role + "]`n" + $m.content))
        }
        $parts.Add("[user]`n" + $UserInput)
        ($parts -join "`n`n")
    }

    $buildFreshArgs = {
        param($Base)
        $sysFile = $null
        $args2 = $Base
        if (-not [string]::IsNullOrWhiteSpace($sysText)) {
            $sysFile = [System.IO.Path]::GetTempFileName()
            [System.IO.File]::WriteAllText($sysFile, $sysText, [System.Text.UTF8Encoding]::new($false))
            $args2 = $Base + @('--system-prompt-file', $sysFile)
        }
        @{ Args = $args2; SysFile = $sysFile }
    }

    # One claude invocation - buffered (json) or streaming (stream-json) - normalized to a
    # uniform @{ ExitCode; Result; SessionId; Usage; IsError }. The safety flags, session
    # threading and recovery are identical for both; only the process + parse differ.
    $runProc = {
        param($ArgList, $Stdin)
        if ($OnChunk) {
            $sr = Invoke-GenAIClaudeStreamProcess -ArgumentList $ArgList -StdinText $Stdin -OnChunk $OnChunk
            return @{ ExitCode = $sr.ExitCode; Result = [string]$sr.FullText; SessionId = $sr.SessionId; Usage = $sr.Usage; IsError = [bool]$sr.IsError }
        }
        $r = Invoke-GenAIClaudeCliProcess -ArgumentList $ArgList -StdinText $Stdin
        $sid = $null; $resultText = ''; $usage = $null; $isErr = $false
        if ($r.ExitCode -eq 0) {
            $parsed = $r.StdOut | ConvertFrom-Json
            $isErr = [bool]$parsed.is_error
            if ($parsed.session_id) { $sid = [string]$parsed.session_id }
            $resultText = [string]$parsed.result
            if ($parsed.usage) {
                $pt = [int]$parsed.usage.input_tokens
                $ct = [int]$parsed.usage.output_tokens
                $usage = @{ prompt_tokens = $pt; completion_tokens = $ct; total_tokens = ($pt + $ct) }
            }
        }
        return @{ ExitCode = $r.ExitCode; Result = $resultText; SessionId = $sid; Usage = $usage; IsError = $isErr }
    }

    if ($script:genAIClaudeSessionId) {
        $res = & $runProc ($baseArgs + @('--resume', [string]$script:genAIClaudeSessionId)) $UserInput
        if ($res.ExitCode -ne 0) {
            # Stale/lost session: start fresh with the full transcript so no context is lost.
            $script:genAIClaudeSessionId = $null
            $fa = & $buildFreshArgs $baseArgs
            try { $res = & $runProc $fa.Args (& $flattenHistory) }
            finally { if ($fa.SysFile) { Remove-Item -Path $fa.SysFile -Force -ErrorAction SilentlyContinue } }
        }
    } else {
        $fa = & $buildFreshArgs $baseArgs
        try { $res = & $runProc $fa.Args (& $flattenHistory) }
        finally { if ($fa.SysFile) { Remove-Item -Path $fa.SysFile -Force -ErrorAction SilentlyContinue } }
    }

    if ($res.ExitCode -ne 0) { throw "claude CLI failed (exit $($res.ExitCode))." }
    if ($res.IsError) { throw "claude CLI error: $($res.Result)" }
    if ($res.SessionId) { $script:genAIClaudeSessionId = [string]$res.SessionId }
    if ($res.Usage) { $script:genAILastUsage = $res.Usage }
    return [string]$res.Result
```

Also update the CBH `.NOTES` line `Buffered (no token streaming in v1).` to `Buffered by default; pass -OnChunk to stream via claude -p --output-format stream-json.`

- [ ] **Step 3: Append streaming tests** to `tests/Private.ClaudeTurn.Tests.ps1` (inside the existing Describe):

```powershell
    It 'streams via stream-json with the safety flags and fires OnChunk' {
        InModuleScope PowerGenAI {
            $script:genAIClaudeSessionId = $null
            $script:genAIChatHistory = @()
            $script:genAIActiveModel = 'sonnet'
            Mock Invoke-GenAIClaudeStreamProcess {
                & $OnChunk 'Hel'; & $OnChunk 'lo'
                @{ ExitCode = 0; FullText = 'Hello'; SessionId = 'sess-s'; Usage = @{ prompt_tokens = 5; completion_tokens = 2; total_tokens = 7 }; IsError = $false }
            }
            $script:got = ''
            $r = Invoke-GenAIClaudeTurn -UserInput 'hi' -OnChunk { param($t) $script:got += $t }
            $r | Should -Be 'Hello'
            $script:got | Should -Be 'Hello'
            $script:genAIClaudeSessionId | Should -Be 'sess-s'
            $script:genAILastUsage.total_tokens | Should -Be 7
            Should -Invoke Invoke-GenAIClaudeStreamProcess -Times 1 -Exactly -ParameterFilter {
                ($ArgumentList -contains 'stream-json') -and
                ($ArgumentList -contains '--tools') -and ($ArgumentList -contains '--disallowedTools') -and
                ($ArgumentList -contains 'mcp__*') -and ($ArgumentList -contains '--safe-mode') -and
                (-not ($ArgumentList -contains '--resume'))
            }
        }
    }
    It 'a failed resume stream resets the session and retries fresh' {
        InModuleScope PowerGenAI {
            $script:genAIClaudeSessionId = 'stale'
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'old' }, @{ role = 'assistant'; content = 'a' })
            $script:genAIActiveModel = 'sonnet'
            $script:n = 0
            Mock Invoke-GenAIClaudeStreamProcess {
                $script:n++
                if ($script:n -eq 1) { @{ ExitCode = 1; FullText = ''; SessionId = $null; Usage = $null; IsError = $false } }
                else { @{ ExitCode = 0; FullText = 'recovered'; SessionId = 'sess-new'; Usage = $null; IsError = $false } }
            }
            $r = Invoke-GenAIClaudeTurn -UserInput 'q' -OnChunk { param($t) }
            $r | Should -Be 'recovered'
            $script:n | Should -Be 2
            $script:genAIClaudeSessionId | Should -Be 'sess-new'
        }
    }
    It 'buffered behavior is unchanged when no OnChunk is given' {
        InModuleScope PowerGenAI {
            $script:genAIClaudeSessionId = $null
            $script:genAIChatHistory = @()
            $script:genAIActiveModel = 'sonnet'
            $ok = @{ type = 'result'; is_error = $false; result = 'buffered'; session_id = 'b'; usage = @{ input_tokens = 1; output_tokens = 1 } } | ConvertTo-Json -Compress
            Mock Invoke-GenAIClaudeCliProcess { @{ ExitCode = 0; StdOut = $ok } }
            Mock Invoke-GenAIClaudeStreamProcess { throw 'should not stream' }
            (Invoke-GenAIClaudeTurn -UserInput 'hi') | Should -Be 'buffered'
            Should -Invoke Invoke-GenAIClaudeStreamProcess -Times 0 -Exactly
            Should -Invoke Invoke-GenAIClaudeCliProcess -ParameterFilter { $ArgumentList -contains 'json' }
        }
    }
```

- [ ] **Step 4: Verify** - the ClaudeTurn file fully green (existing buffered tests + 3 new); import smoke; full suite via `./build.ps1 -Task Test` (expect 408 = 400 + 5 (T1) + 3 (T2); report exact).

- [ ] **Step 5: Commit**
```powershell
git add Private/Invoke-GenAIClaudeStreamProcess.ps1 Private/Invoke-GenAIClaudeTurn.ps1 tests/Private.ClaudeTurn.Tests.ps1
git commit -m "feat: claude streaming turn (stream-json) behind a buffered/stream dispatcher"
```

---

### Task 3: `Invoke-GenAIChatTurn` cli branch streams with a buffered fallback

**Files:**
- Modify: `Private/Invoke-GenAIChatTurn.ps1` (has a BOM - edit text only)
- Test: `tests/Private.InvokeGenAIChatTurn.Tests.ps1`

- [ ] **Step 1: Update/append tests.** In `tests/Private.InvokeGenAIChatTurn.Tests.ps1`, the existing `'routes to the claude CLI turn when the cli provider is active'` test currently runs with streaming enabled and expects OnLine to receive the reply - but the new streaming path drives OnLine via OnChunk. Set that test to the BUFFERED cli path by adding, inside its InModuleScope before the call, `$script:genAIStreamEnabled = $false`. Then append a streaming-cli test (inside the Describe):

```powershell
    It 'streams the claude reply through OnLine when streaming is on (cli provider)' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            $script:genAIStreamEnabled = $true
            try {
                Mock Invoke-GenAIClaudeTurn {
                    & $OnChunk "stream`n"; & $OnChunk 'ed'
                    'streamed'
                }
                $script:got = [System.Collections.Generic.List[string]]::new()
                $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) $script:got.Add($Text) }
                $r | Should -Be 'streamed'
                $script:got -contains 'stream' | Should -BeTrue
                $script:genAIChatHistory.Count | Should -Be 2
            } finally { $script:genAIProvider = $null; $script:genAIStreamEnabled = $true }
        }
    }
    It 'falls back to buffered when the claude stream throws (cli provider)' {
        InModuleScope PowerGenAI {
            $script:genAIProvider = @{ Name = 'claude'; Kind = 'cli' }
            $script:genAIStreamEnabled = $true
            try {
                $script:calls = 0
                Mock Invoke-GenAIClaudeTurn {
                    $script:calls++
                    if ($PSBoundParameters.ContainsKey('OnChunk')) { throw 'no stream' }
                    'buffered reply'
                }
                $script:got = [System.Collections.Generic.List[string]]::new()
                $r = Invoke-GenAIChatTurn -UserInput 'hi' -MaxHistoryTokens 12000 -OnLine { param($Text, $Color) $script:got.Add($Text) }
                $r | Should -Be 'buffered reply'
                $script:got -contains 'buffered reply' | Should -BeTrue
                $script:calls | Should -Be 2
            } finally { $script:genAIProvider = $null; $script:genAIStreamEnabled = $true }
        }
    }
```

- [ ] **Step 2: Verify red** (the streaming-cli + fallback tests fail; the routing test now buffered-cli passes).

- [ ] **Step 3: Implement.** In `Private/Invoke-GenAIChatTurn.ps1`, replace the cli branch (the exact block):

```powershell
    # CLI-kind providers (claude) bypass the HTTP stream/buffer paths entirely.
    if ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli') {
        try {
            $aiText = Invoke-GenAIClaudeTurn -UserInput $effectiveInput
        } catch {
            & $OnLine ("Provider error: " + $_.Exception.Message) 'Red'
            return $null
        }
        $lineState = @{ Buf = ''; InCode = $false }
        $r = ConvertTo-GenAIStreamLine -State $lineState -Text ($aiText + "`n")
        foreach ($l in $r.Lines) { & $OnLine $l.Text $l.Color }
        $script:genAIChatHistory = $outbound + @{ role = "assistant"; content = $aiText }
        $script:genAIPendingAttachment = $null
        return $aiText
    }
```

with:

```powershell
    # CLI-kind providers (claude): stream via stream-json when enabled, else buffered - mirroring
    # the HTTP path's stream-with-fallback.
    if ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli') {
        $aiText = $null
        if ($script:genAIStreamEnabled) {
            try {
                $script:genAIStreamState = @{ Buf = ''; InCode = $false }
                $aiText = Invoke-GenAIClaudeTurn -UserInput $effectiveInput -OnChunk {
                    param($t)
                    $rc = ConvertTo-GenAIStreamLine -State $script:genAIStreamState -Text $t
                    $script:genAIStreamState = $rc.State
                    foreach ($l in $rc.Lines) { & $OnLine $l.Text $l.Color }
                }
                $rEnd = ConvertTo-GenAIStreamLine -State $script:genAIStreamState -Flush
                foreach ($l in $rEnd.Lines) { & $OnLine $l.Text $l.Color }
            } catch {
                & $OnLine '(claude streaming unavailable, using a standard request)' 'DarkGray'
                $aiText = $null
            }
        }
        if ($null -eq $aiText) {
            try {
                $aiText = Invoke-GenAIClaudeTurn -UserInput $effectiveInput
            } catch {
                & $OnLine ("Provider error: " + $_.Exception.Message) 'Red'
                return $null
            }
            $lineState = @{ Buf = ''; InCode = $false }
            $r = ConvertTo-GenAIStreamLine -State $lineState -Text ($aiText + "`n")
            foreach ($l in $r.Lines) { & $OnLine $l.Text $l.Color }
        }
        $script:genAIChatHistory = $outbound + @{ role = "assistant"; content = $aiText }
        $script:genAIPendingAttachment = $null
        return $aiText
    }
```

NOTE the streaming-success path does NOT also run the buffered render (only when `$aiText` is still null after a failed/disabled stream). The history commit + attachment clear happen once, after either path.

- [ ] **Step 4: Verify** - the InvokeGenAIChatTurn file fully green (the adapted routing test + 2 new); full suite via `./build.ps1 -Task Test` (expect 410 = 408 + 2; report exact).

- [ ] **Step 5: Commit**
```powershell
git add Private/Invoke-GenAIChatTurn.ps1 tests/Private.InvokeGenAIChatTurn.Tests.ps1
git commit -m "feat: chat turn streams the claude provider with a buffered fallback"
```

---

### Task 4: Docs + full CI

**Files:**
- Modify: `CLAUDE.md`

- [ ] **Step 1: CLAUDE.md** - in the Providers bullet, the claude entry currently ends with "...stdin prompts, pure-chat safety flags ... `--safe-mode`, buffered)." Change `buffered)` to `streams via `--output-format stream-json` when /stream is on, buffered otherwise)`. If the exact phrasing differs, adjust the claude clause to note streaming and report.

- [ ] **Step 2: Full CI** - `./build.ps1 -Task CI`: lint at the 5-finding/0-error baseline (the new functions use approved verbs - ConvertFrom-/Invoke- - and should add no findings; if one appears, suppress per the established pattern with justification and report). ALL tests pass (report exact, ~410).

- [ ] **Step 3: Commit**
```powershell
git add CLAUDE.md
git commit -m "docs: claude provider streams via stream-json"
```

- [ ] **Step 4: Include this VERBATIM smoke note in your report:**
```
claude-streaming smoke (Windows Terminal, pwsh 7.6, after refreshing the installed copy):
  /provider claude ; /model sonnet ; ensure /stream is ON
  ask: "Write a 5-line haiku about PowerShell."
EXPECT: the reply paints token-by-token (not all at once); the header STREAM badge reads 'on';
turns/tokens update after. /stream off -> the reply arrives buffered (one block). A second
question reuses the session (--resume) and still streams.
```

---

## Plan self-review (done at write time)

- **Spec coverage:** §1 parser -> T1; §2 streamer -> T2; §3 turn dispatcher -> T2; §4 chat-turn cli -> T3. ACs: 1 -> T4; 2 -> T1 tests; 3 -> T2 tests (stream args+flags+OnChunk, session/usage, failed-resume recovery; buffered stays green); 4 -> T3 (stream + fallback + /stream off); 5 -> T2 (safety flags asserted in BOTH; recovery preserved); 6 -> T4.
- **Placeholders:** none; CBH/CLAUDE.md phrasing adapt points instruct read+report.
- **Type consistency:** the parser output (@{Text;Done;SessionId;Usage;IsError}) is consumed by the streamer; the streamer return (@{ExitCode;FullText;SessionId;Usage;IsError}) feeds $runProc's stream branch -> the uniform @{ExitCode;Result;SessionId;Usage;IsError}; the buffered branch produces the SAME uniform shape; Usage is OpenAI-shaped (@{prompt_tokens;completion_tokens;total_tokens}) in both; the OnChunk->ConvertTo-GenAIStreamLine->OnLine wiring in T3 matches the HTTP path's reducer usage exactly; safety flags (--tools ''/--disallowedTools mcp__*/--safe-mode) identical in both output-format branches.
- **Suite arithmetic:** 400 + 5 (T1) + 3 (T2) + 2 (T3) = 410. (T3 adapts one existing test in place - net +2 new.)
```
