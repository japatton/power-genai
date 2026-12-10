function Invoke-GenAIGauntletSandbox {
    <#
    .SYNOPSIS
        Executes one generated script inside the qualified isolation backend and returns its streams
        and exit code. This is the ONLY function in PowerGenAI that runs model-authored code.
    .DESCRIPTION
        Callers must pass a Backend record from Test-GenAIGauntletBackend with Qualified = $true.
        This function re-checks that rather than trusting it: it is the last gate before execution,
        and an unqualified record reaching here means a caller skipped its gates.

        SECURITY (prototype, air-gapped hosts only - see
        docs/superpowers/specs/2026-07-29-gauntlet-tuning-harness-design.md):
          - The script executed is one this harness wrote from a single gateway completion, prompted
            from bundled or data-only pack content. No parameter accepts caller code.
          - Containment is the backend. The static pre-flight is a quality gate, not a sandbox.
          - V1 does NOT block child-process creation at the OS level and applies no memory cap
            (Decision 4). A spawned child inherits the same restricted token, so it inherits the same
            filesystem and network limits. The wall-clock timeout is the only resource bound.

        WINDOWS LAUNCH PATH (proved by the spike): a scheduled task with a Password logon type,
        which performs a BATCH logon. Start-Process -Credential is unusable - it uses
        CreateProcessWithLogonW, an INTERACTIVE-type logon, which the account's own
        SeDenyInteractiveLogonRight refuses. Measured at roughly one second per launch.

        Because a task action has no process-level stdio, a stub runs in the task's own process and
        dot-sources the payload with per-stream redirection. Every PowerShell stream survives that
        (Write-Output, Write-Error, Write-Warning, Write-Information); raw [Console]::Error writes do
        not, which is why the pre-flight warns about them.
    .PARAMETER ScriptText
        The generated script.
    .PARAMETER Parameters
        Named parameters to bind. A spec sheet dictates parameter names, so binding by name is fair.
    .PARAMETER WorkDir
        The fixture directory; becomes the working directory and the only writable location.
    .PARAMETER Backend
        A qualified record from Test-GenAIGauntletBackend.
    .PARAMETER TimeoutSec
        Wall-clock bound. The only resource bound in V1.
    .EXAMPLE
        Invoke-GenAIGauntletSandbox -ScriptText $s -Parameters @{ Path = $p } -WorkDir $d -Backend $b
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws: failures come back as a record.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$ScriptText,
        [Parameter(Mandatory = $false)][hashtable]$Parameters = @{},
        [Parameter(Mandatory = $true)][string]$WorkDir,
        [Parameter(Mandatory = $true)][object]$Backend,
        [Parameter(Mandatory = $false)][int]$TimeoutSec = 60,
        # Objects to pipe into the script, as JSON. A pipeline-native tool cannot be tested any
        # other way: its contract IS what it does with piped input.
        [Parameter(Mandatory = $false)][string]$StdinJson,
        # Serialise the success stream to JSON instead of letting the console format it. A tool
        # whose contract is "emit objects, let the caller format" must be asserted on its objects;
        # formatted text would test PowerShell's table renderer, not the script.
        [Parameter(Mandatory = $false)][switch]$CaptureObjects
    )

    $fail = {
        param($Refused, $Detail)
        [pscustomobject]@{
            Ran = $false; Refused = $Refused; Detail = $Detail
            ExitCode = $null; Stdout = ''; Stderr = ''; Info = ''; TimedOut = $false
        }
    }

    if (-not $Backend -or -not $Backend.Qualified) {
        return & $fail 'backend-not-qualified' "the backend did not qualify: $($Backend.Reason)"
    }
    if (-not (Test-Path -LiteralPath $WorkDir)) {
        return & $fail 'no-workdir' "the fixture directory '$WorkDir' does not exist"
    }

    # Host directory holds the script and plumbing OUTSIDE the fixture. A script that enumerates its
    # working directory must not see the harness: that silently corrupted a file-count fixture in an
    # earlier harness generation.
    $hostDir = Join-Path ([IO.Path]::GetTempPath()) ('pgai-gx-' + [guid]::NewGuid().ToString('N'))
    try {
        New-Item -ItemType Directory -Path $hostDir -Force | Out-Null
        $payload = Join-Path $hostDir 'payload.ps1'
        $stub    = Join-Path $hostDir 'stub.ps1'
        $out     = Join-Path $hostDir 'out.txt'
        $err     = Join-Path $hostDir 'err.txt'
        $info    = Join-Path $hostDir 'info.txt'
        Set-Content -LiteralPath $payload -Value $ScriptText -Encoding UTF8

        # Bind named parameters through a data file rather than a command line: it keeps quoting out
        # of the picture entirely, and a spec's parameter values can contain anything.
        $paramFile = Join-Path $hostDir 'params.json'
        (ConvertTo-Json -InputObject $Parameters -Depth 8) | Set-Content -LiteralPath $paramFile -Encoding UTF8

        $stdinFile = ''
        if ($StdinJson) {
            $stdinFile = Join-Path $hostDir 'stdin.json'
            Set-Content -LiteralPath $stdinFile -Value $StdinJson -Encoding UTF8
        }
        $invoke = if ($stdinFile -and $CaptureObjects) {
            "(Get-Content -LiteralPath '$stdinFile' -Raw | ConvertFrom-Json) | . '$payload' @bound | ConvertTo-Json -Depth 6"
        } elseif ($stdinFile) {
            "(Get-Content -LiteralPath '$stdinFile' -Raw | ConvertFrom-Json) | . '$payload' @bound"
        } elseif ($CaptureObjects) {
            ". '$payload' @bound | ConvertTo-Json -Depth 6"
        } else {
            ". '$payload' @bound"
        }
        Set-Content -LiteralPath $stub -Encoding UTF8 -Value @"
`$InformationPreference = 'Continue'
Set-Location -LiteralPath '$WorkDir'
`$bound = @{}
`$raw = Get-Content -LiteralPath '$paramFile' -Raw | ConvertFrom-Json -AsHashtable
if (`$raw) { `$bound = `$raw }
$invoke 1> '$out' 2> '$err' 3>> '$err' 6> '$info'
exit `$LASTEXITCODE
"@

        $timedOut = $false
        $code     = $null

        if ($Backend.Kind -eq 'account') {
            $taskName = 'PowerGenAI-Gauntlet-' + [guid]::NewGuid().ToString('N').Substring(0, 10)
            $plain = $null
            try {
                $plain = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
                            [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Backend.Credential.Password))
                $pwshPath = (Get-Process -Id $PID).Path
                $action = New-ScheduledTaskAction -Execute $pwshPath `
                            -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$stub`"" `
                            -WorkingDirectory $WorkDir
                Register-ScheduledTask -TaskName $taskName -Action $action `
                            -User $Backend.AccountName -Password $plain -RunLevel Limited -Force -ErrorAction Stop | Out-Null
            } catch {
                return & $fail 'launch-failed' $_.Exception.Message
            } finally {
                # Clear the plaintext as soon as the task is registered; the Task Scheduler holds the
                # credential from here on, and this process must not.
                if ($plain) { Remove-Variable plain -ErrorAction SilentlyContinue }
            }
            try {
                Start-ScheduledTask -TaskName $taskName
                $sw = [Diagnostics.Stopwatch]::StartNew()
                do {
                    Start-Sleep -Milliseconds 300
                    $ti = Get-ScheduledTaskInfo -TaskName $taskName -ErrorAction SilentlyContinue
                } while ($ti -and $ti.LastTaskResult -eq 267009 -and $sw.Elapsed.TotalSeconds -lt $TimeoutSec)

                if ($ti -and $ti.LastTaskResult -eq 267009) {
                    $timedOut = $true
                    Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
                } elseif ($ti) {
                    $code = $ti.LastTaskResult
                }
            } finally {
                Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
            }
        }
        elseif ($Backend.Kind -eq 'dev-unsandboxed') {
            # Developer boxes only; Test-GenAIGauntletBackend refuses this on Windows.
            $psi = [Diagnostics.ProcessStartInfo]::new()
            $psi.FileName = (Get-Process -Id $PID).Path
            foreach ($a in @('-NoProfile', '-NonInteractive', '-File', $stub)) { $psi.ArgumentList.Add($a) }
            $psi.UseShellExecute = $false
            $psi.WorkingDirectory = $WorkDir
            $proc = [Diagnostics.Process]::Start($psi)
            if (-not $proc.WaitForExit($TimeoutSec * 1000)) {
                $timedOut = $true
                try { $proc.Kill($true) } catch { Write-Verbose ('sandbox kill: ' + $_.Exception.Message) }
            } else { $code = $proc.ExitCode }
        }
        else {
            return & $fail 'backend-not-implemented' "backend kind '$($Backend.Kind)' has no executor"
        }

        # Get-Content -Raw on an EMPTY file returns AutomationNull, for which [string] yields null
        # and any method call throws. Normalise every read.
        $read = {
            param($f)
            if (-not (Test-Path -LiteralPath $f)) { return '' }
            $c = Get-Content -LiteralPath $f -Raw
            if ($null -eq $c) { '' } else { ([string]$c).Replace("`r`n", "`n").TrimEnd() }
        }

        [pscustomobject]@{
            Ran      = $true
            Refused  = ''
            Detail   = ''
            ExitCode = $code
            Stdout   = (& $read $out)
            Stderr   = (& $read $err)
            Info     = (& $read $info)
            TimedOut = $timedOut
        }
    }
    catch {
        return & $fail 'sandbox-error' $_.Exception.Message
    }
    finally {
        Remove-Item -LiteralPath $hostDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
