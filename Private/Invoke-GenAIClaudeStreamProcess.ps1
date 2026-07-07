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
        session id, usage, and error flag. Returns @{ ExitCode; FullText; SessionId; Usage; IsError; Interrupted }.
    .PARAMETER ArgumentList
        claude arguments (must include --output-format stream-json --verbose).
    .PARAMETER StdinText
        The prompt piped to stdin.
    .PARAMETER OnChunk
        Invoked as & $OnChunk <textDelta> for each streamed text fragment.
    .PARAMETER ShouldStop
        Optional cooperative-cancellation probe. When supplied, the blocking stdout read is polled in
        100ms slices and & $ShouldStop runs between slices; a truthy result kills the child process tree,
        keeps the partial FullText, and returns Interrupted = $true. On interrupt the killed process's
        non-zero exit is DELIBERATELY not reported as an error (IsError stays $false) - the interrupt is
        data, never an exception. Default $null = today's behavior, byte-identical.
    .EXAMPLE
        Invoke-GenAIClaudeStreamProcess -ArgumentList $args -StdinText $p -OnChunk { param($t) Write-Host $t -NoNewline }
    .NOTES
        PowerShell 7.6+. Private (not exported). CI-untested boundary (mocked in tests).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingEmptyCatchBlock', '',
        Justification = 'The empty catch swallows a timeout exception from errTask.Wait(2000) - draining stderr is advisory; any failure here must not mask the real process result.')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'ShouldStop', Justification = 'ShouldStop IS used - probed inside the $tryStop scriptblock shared by the outer per-line check and the inner 100ms poll; the analyzer does not trace usage into that nested closure.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string[]]$ArgumentList,
        [string]$StdinText = '',
        [scriptblock]$OnChunk,
        [scriptblock]$ShouldStop = $null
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
    # Drain stderr on a background thread so a large stderr burst can't deadlock the stdout read.
    $errTask = $proc.StandardError.ReadToEndAsync()
    $proc.StandardInput.Write($StdinText)
    $proc.StandardInput.Close()

    $full = [System.Text.StringBuilder]::new()
    $sessionId = $null; $usage = $null; $isError = $false
    $interrupted = $false
    try {
        # Cooperative-cancellation probe, defined ONCE so the per-iteration check and the inner
        # 100ms-slice check share identical abort mechanics (no divergent duplication). Returns $true
        # when Esc was seen and it killed the child tree; the caller sets $interrupted + breaks.
        $tryStop = {
            if ($ShouldStop -and (& $ShouldStop)) {
                try { $proc.Kill($true) } catch { Write-Verbose 'claude stream kill' }
                return $true
            }
            return $false
        }

        while ($true) {
            # One probe per OUTER iteration bounds Esc latency to a single line even under gap-free
            # sub-100ms flow (where Wait(100) returns immediately and the inner poll body never runs).
            # Killing here breaks before the next ReadLineAsync, so there is no faulted task to swallow.
            if (& $tryStop) { $interrupted = $true; break }
            # Null-driven cooperative-cancellation read: no EndOfStream gate (EndOfStream is itself a
            # synchronous blocking read during a stall, which would park the thread past the ShouldStop
            # poll). ReadLineAsync yields the same line sequence as ReadLine and returns $null at true
            # EOF (child exited, stdout closed) - that null break is the loop's EOF exit. With
            # -ShouldStop null each Wait(100) slice just blocks until the line arrives (byte-identical,
            # one task per line); with a probe supplied Esc is noticed within ~100ms even mid-stall. To
            # stop, kill the child process tree (which ends the stdout stream), swallow the faulted
            # read, and break with the partial kept.
            $lineTask = $proc.StandardOutput.ReadLineAsync()
            while (-not $lineTask.Wait(100)) {
                if (& $tryStop) { $interrupted = $true; break }
            }
            if ($interrupted) {
                try { [void]$lineTask.Wait(100) } catch { Write-Verbose 'claude stream read faulted after kill' }
                break
            }
            $line = $lineTask.Result
            # True EOF only ($null): empty lines are real lines and must keep looping.
            if ($null -eq $line) { break }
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
        if ($interrupted) {
            # We killed the child on user interrupt: its non-zero exit is expected and MUST NOT surface as
            # an error (IsError stays $false; FullText is the partial reply). Bound every drain so a
            # dead/zombie process cannot hang the cleanup, and read ExitCode defensively.
            try { [void]$proc.WaitForExit(2000) } catch { Write-Verbose 'claude wait after kill' }
            try { [void]$errTask.Wait(2000) } catch { }
            $exitCode = try { $proc.ExitCode } catch { -1 }
            return @{ ExitCode = $exitCode; FullText = $full.ToString(); SessionId = $sessionId; Usage = $usage; IsError = $false; Interrupted = $true }
        }
        $proc.WaitForExit()
        try { [void]$errTask.Wait(2000) } catch { }
        return @{ ExitCode = $proc.ExitCode; FullText = $full.ToString(); SessionId = $sessionId; Usage = $usage; IsError = $isError; Interrupted = $false }
    } finally {
        $proc.Dispose()
    }
}
