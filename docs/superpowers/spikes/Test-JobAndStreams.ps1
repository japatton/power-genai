<#
.SYNOPSIS
Diagnose the three spike failures: job limits not applying, and stderr not captured.

.DESCRIPTION
Hypotheses:
  H1  Add-Type inside the sandbox fails because the account has no writable TEMP (we denied
      everything but scratch), so the job object is never created and criteria 4 / 6a fail.
  H2  `2>` redirects PowerShell's ERROR stream, not the process's raw stderr handle, so
      [Console]::Error.WriteLine is lost while Write-Error is captured. That would make 5a a
      defect in the TEST, not the sandbox.

Reports on both, and tries the H1 remedy (point TEMP at the scratch grant).
#>
[CmdletBinding()]
param(
    [string]$AccountName = 'pgai-gauntlet',
    [Parameter(Mandatory)][System.Security.SecureString]$Password
)
$ErrorActionPreference = 'Continue'

$sid    = (New-Object System.Security.Principal.NTAccount($AccountName)).Translate([System.Security.Principal.SecurityIdentifier]).Value
$sidObj = New-Object System.Security.Principal.SecurityIdentifier($sid)
$pwsh   = 'C:\Program Files\PowerShell\7\pwsh.exe'
$scratch = Join-Path $env:ProgramData "pgai-diag\$([guid]::NewGuid().ToString('N').Substring(0,8))"
New-Item -ItemType Directory -Path $scratch -Force | Out-Null
$acl = Get-Acl -LiteralPath $scratch
$acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($sidObj,'Modify','ContainerInherit,ObjectInherit','None','Allow')))
Set-Acl -LiteralPath $scratch -AclObject $acl

function Run-Task {
    param([string]$StubBody, [int]$TimeoutSec = 45)
    $stub = Join-Path $scratch ("s-" + [guid]::NewGuid().ToString('N').Substring(0,6) + ".ps1")
    Set-Content -LiteralPath $stub -Value $StubBody -Encoding UTF8
    $name = "pgai-diag-" + [guid]::NewGuid().ToString('N').Substring(0,6)
    $plain = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($Password))
    try {
        $a = New-ScheduledTaskAction -Execute $pwsh -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$stub`"" -WorkingDirectory $scratch
        Register-ScheduledTask -TaskName $name -Action $a -User $AccountName -Password $plain -RunLevel Limited -Force -EA Stop | Out-Null
        Start-ScheduledTask -TaskName $name
        $sw = [Diagnostics.Stopwatch]::StartNew()
        do { Start-Sleep -Milliseconds 300; $ti = Get-ScheduledTaskInfo -TaskName $name -EA SilentlyContinue }
        while ($ti -and $ti.LastTaskResult -eq 267009 -and $sw.Elapsed.TotalSeconds -lt $TimeoutSec)
        if ($ti.LastTaskResult -eq 267009) { Stop-ScheduledTask -TaskName $name -EA SilentlyContinue; return 'TIMEOUT' }
        return $ti.LastTaskResult
    } finally {
        Remove-Variable plain -EA SilentlyContinue
        Unregister-ScheduledTask -TaskName $name -Confirm:$false -EA SilentlyContinue
    }
}
function Read-File { param($p) if (Test-Path -LiteralPath $p) { $c = Get-Content -LiteralPath $p -Raw; if ($null -eq $c) {''} else {$c} } else { '<missing>' } }

# ---------------------------------------------------------------- H1: Add-Type / TEMP
$log = Join-Path $scratch 'h1.txt'
$body = @"
`$r = @()
`$r += 'TEMP=' + `$env:TEMP
try { `$f = Join-Path `$env:TEMP ('t-' + [guid]::NewGuid().ToString('N').Substring(0,6)); Set-Content -LiteralPath `$f -Value 'x' -EA Stop; `$r += 'tempWrite:OK' } catch { `$r += 'tempWrite:DENIED' }
try { Add-Type -TypeDefinition 'public class DiagA { public static int V() { return 1; } }' -EA Stop; `$r += 'addType:OK' } catch { `$r += 'addType:FAILED ' + `$_.Exception.Message.Split([char]10)[0] }
`$env:TEMP = '$scratch'; `$env:TMP = '$scratch'
try { Add-Type -TypeDefinition 'public class DiagB { public static int V() { return 2; } }' -EA Stop; `$r += 'addTypeScratchTemp:OK' } catch { `$r += 'addTypeScratchTemp:FAILED ' + `$_.Exception.Message.Split([char]10)[0] }
`$r -join ' | ' | Set-Content -LiteralPath '$log'
exit 0
"@
$rc = Run-Task -StubBody $body
Write-Host "`n== H1: Add-Type / TEMP inside the sandbox (task rc=$rc) =="
Write-Host ("  " + (Read-File $log).Trim())

# ---------------------------------------------------------------- H2: stream capture
$o = Join-Path $scratch 'h2.out'; $e = Join-Path $scratch 'h2.err'; $i = Join-Path $scratch 'h2.info'
$pay = Join-Path $scratch 'h2.payload.ps1'
Set-Content -LiteralPath $pay -Encoding UTF8 -Value @'
'STDOUT-MARKER'
Write-Error 'WRITEERROR-MARKER'
[Console]::Error.WriteLine('CONSOLEERR-MARKER')
Write-Information 'INFO-MARKER'
Write-Warning 'WARN-MARKER'
exit 7
'@
$body2 = @"
`$InformationPreference = 'Continue'
. '$pay' 1> '$o' 2> '$e' 3> '$scratch\h2.warn' 6> '$i'
exit `$LASTEXITCODE
"@
$rc2 = Run-Task -StubBody $body2
Write-Host "`n== H2: which streams survive redirection (task rc=$rc2, want 7) =="
Write-Host ("  stdout : " + (Read-File $o).Trim())
Write-Host ("  stderr : " + (Read-File $e).Trim())
Write-Host ("  info   : " + (Read-File $i).Trim())
Write-Host ("  warn   : " + (Read-File "$scratch\h2.warn").Trim())

Write-Host "`n(diag scratch: $scratch)"
