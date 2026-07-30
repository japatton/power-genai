<#
.SYNOPSIS
Decide how the gauntlet sandbox should launch its child, given the deny-interactive conflict.

.DESCRIPTION
Start-Process -Credential uses CreateProcessWithLogonW, which performs an INTERACTIVE-type logon,
so it is refused when SeDenyInteractiveLogonRight is set on the sandbox account. This probe
measures the three candidate resolutions on the real host so the spec can choose on evidence:

  A  drop the interactive deny (keep the remote-interactive deny), use Start-Process -Credential
  B  keep both denies, grant SeBatchLogonRight, launch via a scheduled task (batch logon)
  C  keep both denies, grant SeBatchLogonRight, launch via LogonUser(BATCH)+CreateProcessAsUser

C is not implemented here - if B works, C's ~60 lines of P/Invoke buy nothing over it.

.PARAMETER AccountName
The sandbox account.

.PARAMETER Password
Its password, as a SecureString.
#>
[CmdletBinding()]
param(
    [string]$AccountName = 'pgai-gauntlet',
    [Parameter(Mandatory)][System.Security.SecureString]$Password
)
$ErrorActionPreference = 'Continue'

$sid  = (New-Object System.Security.Principal.NTAccount($AccountName)).Translate([System.Security.Principal.SecurityIdentifier]).Value
$cred = New-Object System.Management.Automation.PSCredential($AccountName, $Password)
$pwsh = 'C:\Program Files\PowerShell\7\pwsh.exe'
$scratch = Join-Path $env:ProgramData "pgai-launch-probe"
New-Item -ItemType Directory -Path $scratch -Force | Out-Null
$sidObj = New-Object System.Security.Principal.SecurityIdentifier($sid)
$acl = Get-Acl -LiteralPath $scratch
$acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($sidObj,'Modify','ContainerInherit,ObjectInherit','None','Allow')))
Set-Acl -LiteralPath $scratch -AclObject $acl

function Set-UserRights {
    param([hashtable]$Rights)   # right name -> [string[]] SIDs (full desired membership)
    $inf = Join-Path $env:TEMP "probe-$([guid]::NewGuid().ToString('N')).inf"
    $db  = Join-Path $env:TEMP "probe-$([guid]::NewGuid().ToString('N')).sdb"
    $body = foreach ($k in $Rights.Keys) {
        if ($Rights[$k].Count -gt 0) { "$k = " + (($Rights[$k] | ForEach-Object { "*$_" }) -join ',') }
        else { "$k =" }
    }
    @('[Unicode]','Unicode=yes','[Version]','signature="$CHICAGO$"','Revision=1','[Privilege Rights]') + $body |
        Set-Content -LiteralPath $inf -Encoding Unicode
    secedit /configure /db $db /cfg $inf /areas USER_RIGHTS | Out-Null
    Remove-Item -LiteralPath $inf,$db -Force -ErrorAction SilentlyContinue
}

function Get-CurrentRight {
    param([string]$Name)
    $cur = Join-Path $env:TEMP "cur-$([guid]::NewGuid().ToString('N')).inf"
    secedit /export /areas USER_RIGHTS /cfg $cur | Out-Null
    $line = (Get-Content -LiteralPath $cur | Where-Object { $_ -match "^$Name\s*=" })
    Remove-Item -LiteralPath $cur -Force -ErrorAction SilentlyContinue
    if (-not $line) { return @() }
    @(($line -split '=',2)[1].Trim() -split ',' | ForEach-Object { $_.Trim().TrimStart('*') } | Where-Object { $_ })
}

$report = [System.Collections.Generic.List[object]]::new()
function Note { param($Option,$Result,$Detail) $report.Add([pscustomobject]@{Option=$Option;Result=$Result;Detail=$Detail}); "  {0,-4} {1,-8} {2}" -f $Option,$Result,$Detail | Write-Host }

Write-Host "`n== Option A: drop interactive deny, keep remote-interactive deny, Start-Process -Credential =="
$denyInt = @(Get-CurrentRight 'SeDenyInteractiveLogonRight' | Where-Object { $_ -ne $sid })
$denyRem = @(Get-CurrentRight 'SeDenyRemoteInteractiveLogonRight'); if ($denyRem -notcontains $sid) { $denyRem += $sid }
Set-UserRights @{ SeDenyInteractiveLogonRight = $denyInt; SeDenyRemoteInteractiveLogonRight = $denyRem }
$out = Join-Path $scratch 'a.out'; $scr = Join-Path $scratch 'a.ps1'
Set-Content -LiteralPath $scr -Value '[Security.Principal.WindowsIdentity]::GetCurrent().Name; exit 3' -Encoding UTF8
try {
    $p = Start-Process -FilePath $pwsh -ArgumentList @('-NoProfile','-NonInteractive','-File',$scr) `
         -Credential $cred -WorkingDirectory $scratch -RedirectStandardOutput $out -PassThru -WindowStyle Hidden -ErrorAction Stop
    $p.WaitForExit(30000) | Out-Null
    $who = (Get-Content -LiteralPath $out -Raw -EA SilentlyContinue)
    Note 'A' 'WORKS' "identity=$($who.Trim()) exit=$($p.ExitCode) (want 3)"
} catch { Note 'A' 'BLOCKED' $_.Exception.Message.Split("`n")[0] }

Write-Host "`n== Option B: restore BOTH denies, grant batch logon, launch via scheduled task =="
$denyInt = @(Get-CurrentRight 'SeDenyInteractiveLogonRight'); if ($denyInt -notcontains $sid) { $denyInt += $sid }
$batch   = @(Get-CurrentRight 'SeBatchLogonRight');            if ($batch   -notcontains $sid) { $batch   += $sid }
Set-UserRights @{ SeDenyInteractiveLogonRight = $denyInt; SeDenyRemoteInteractiveLogonRight = $denyRem; SeBatchLogonRight = $batch }

# prove the deny is back in force
try {
    $p = Start-Process -FilePath $pwsh -ArgumentList @('-NoProfile','-NonInteractive','-File',$scr) `
         -Credential $cred -WorkingDirectory $scratch -RedirectStandardOutput (Join-Path $scratch 'b0.out') -PassThru -WindowStyle Hidden -ErrorAction Stop
    $p.WaitForExit(15000) | Out-Null
    Note 'B0' 'UNEXPECT' 'Start-Process still worked with the interactive deny restored'
} catch { Note 'B0' 'BLOCKED' 'interactive deny confirmed back in force (expected)' }

$taskName = 'pgai-gauntlet-probe'
$bOut = Join-Path $scratch 'b.out'
$bScr = Join-Path $scratch 'b.ps1'
Set-Content -LiteralPath $bScr -Value "[Security.Principal.WindowsIdentity]::GetCurrent().Name | Set-Content -LiteralPath '$bOut'; exit 3" -Encoding UTF8
Remove-Item -LiteralPath $bOut -Force -EA SilentlyContinue
try {
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -EA SilentlyContinue
    $action = New-ScheduledTaskAction -Execute $pwsh -Argument "-NoProfile -NonInteractive -File `"$bScr`"" -WorkingDirectory $scratch
    $plain  = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($Password))
    Register-ScheduledTask -TaskName $taskName -Action $action -User $AccountName -Password $plain -RunLevel Limited -Force -EA Stop | Out-Null
    Remove-Variable plain
    Start-ScheduledTask -TaskName $taskName
    $sw = [Diagnostics.Stopwatch]::StartNew()
    do { Start-Sleep -Milliseconds 400; $ti = Get-ScheduledTaskInfo -TaskName $taskName } while ($ti.LastTaskResult -eq 267009 -and $sw.Elapsed.TotalSeconds -lt 30)
    $who = (Get-Content -LiteralPath $bOut -Raw -EA SilentlyContinue)
    if ($who) { Note 'B' 'WORKS' "identity=$($who.Trim()) lastResult=$($ti.LastTaskResult) (want 3) in $([int]$sw.Elapsed.TotalSeconds)s" }
    else      { Note 'B' 'FAILED' "no output; lastResult=$($ti.LastTaskResult)" }
} catch { Note 'B' 'FAILED' $_.Exception.Message.Split("`n")[0] }
finally { Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -EA SilentlyContinue }

Write-Host "`n== verdict =="
$report | Format-Table -AutoSize | Out-String | Write-Host
