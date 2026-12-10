function Invoke-GenAIVerifyCommand {
    <#
    .SYNOPSIS
        Runs the human-fixed VerifyCommand in an isolated child pwsh; captures output + exit code; times out.
    .DESCRIPTION
        Spawns `pwsh -NoProfile -NonInteractive -Command <Command>` as a child process in -WorkingDir,
        capturing combined stdout+stderr, waiting up to -TimeoutSec (default 300, or
        $env:POWERGENAI_VERIFY_TIMEOUT_SEC) and killing the process tree on timeout. Returns
        @{ Passed; ExitCode; Output; TimedOut } with Passed = (ExitCode 0 and not TimedOut).
    .PARAMETER Command
        The command line to run. SECURITY (IL5): callers MUST pass ONLY the task's human-fixed VerifyCommand,
        never AI/model output - this is the one approved execution point (see the orchestrator governance).
    .PARAMETER WorkingDir
        Directory to run in.
    .PARAMETER TimeoutSec
        Hard timeout; <=0 uses $env:POWERGENAI_VERIFY_TIMEOUT_SEC or 300.
    .NOTES
        PowerShell 7.6+. Private (not exported). The real process spawn is intentionally CI-untested where
        mocked; direct tests exercise trivial hermetic commands only.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Runs ONLY the human-fixed VerifyCommand (never model output); the flagged, audited orchestrator execution point.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Command,
        [Parameter(Mandatory = $true)][string]$WorkingDir,
        [int]$TimeoutSec = 0
    )
    if ($TimeoutSec -le 0) {
        $envT = 0
        $TimeoutSec = if ([int]::TryParse([string]$env:POWERGENAI_VERIFY_TIMEOUT_SEC, [ref]$envT) -and $envT -ge 1) { [Math]::Min($envT, 86400) } else { 300 }
    }
    $psi = [System.Diagnostics.ProcessStartInfo]::new('pwsh')
    foreach ($a in @('-NoProfile', '-NonInteractive', '-Command', $Command)) { [void]$psi.ArgumentList.Add($a) }
    $psi.WorkingDirectory = $WorkingDir
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::new()
    $p.StartInfo = $psi
    $timedOut = $false; $exit = -1; $out = ''; $err = ''
    try {
        [void]$p.Start()
        $outTask = $p.StandardOutput.ReadToEndAsync()
        $errTask = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit($TimeoutSec * 1000)) {
            $timedOut = $true
            try { $p.Kill($true) } catch { Write-Verbose ('verify kill: ' + $_.Exception.Message) }
            try { [void]$p.WaitForExit(5000) } catch { Write-Verbose ('verify wait after kill: ' + $_.Exception.Message) }
        }
        try { [void][System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]@($outTask, $errTask), 5000) } catch { Write-Verbose ('verify output drain: ' + $_.Exception.Message) }
        if ($outTask.IsCompletedSuccessfully) { $out = $outTask.Result }
        if ($errTask.IsCompletedSuccessfully) { $err = $errTask.Result }
        if (-not $timedOut) { try { $exit = $p.ExitCode } catch { $exit = -1 } }
    } catch {
        return @{ Passed = $false; ExitCode = -1; Output = ('failed to start verify command: ' + $_.Exception.Message); TimedOut = $false }
    } finally {
        try { $p.Dispose() } catch { Write-Verbose ('verify dispose: ' + $_.Exception.Message) }
    }
    @{ Passed = (($exit -eq 0) -and (-not $timedOut)); ExitCode = [int]$exit; Output = ([string]$out + [string]$err); TimedOut = $timedOut }
}
