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
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingEmptyCatchBlock', '',
        Justification = 'The empty catch swallows a timeout exception from errTask.Wait(2000) - draining stderr is advisory; any failure here must not mask the real process result.')]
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
    # Drain stderr on a background thread so a large stderr burst can't deadlock the stdout read.
    $errTask = $proc.StandardError.ReadToEndAsync()
    $proc.StandardInput.Write($StdinText)
    $proc.StandardInput.Close()

    $full = [System.Text.StringBuilder]::new()
    $sessionId = $null; $usage = $null; $isError = $false
    try {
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
        try { [void]$errTask.Wait(2000) } catch { }
        return @{ ExitCode = $proc.ExitCode; FullText = $full.ToString(); SessionId = $sessionId; Usage = $usage; IsError = $isError }
    } finally {
        $proc.Dispose()
    }
}
