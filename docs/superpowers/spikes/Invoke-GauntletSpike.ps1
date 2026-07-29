<#
.SYNOPSIS
Step-0 spike for the /gauntlet locked-down-account sandbox backend.

.DESCRIPTION
Proves (or disproves) the six success criteria in
docs/superpowers/specs/2026-07-29-gauntlet-tuning-harness-design.md, each with a failing
counter-case so a criterion cannot "pass" by doing nothing.

It executes ONLY canary scripts written by this file - never model output - so it needs no
security sign-off. Run it elevated on a Windows host.

.PARAMETER AccountName
Local account to use. Defaults to 'pgai-gauntlet'.

.PARAMETER Password
Account password as SecureString.

.PARAMETER AutoPassword
Generate a random password in-process. Use for unattended runs.

.PARAMETER SkipProvision
Assume the account already exists (skip calling Provision-GauntletAccount.ps1).

.EXAMPLE
.\Invoke-GauntletSpike.ps1 -AutoPassword
#>
[CmdletBinding()]
param(
    [string]$AccountName = 'pgai-gauntlet',
    [System.Security.SecureString]$Password,
    [switch]$AutoPassword,
    [switch]$SkipProvision
)

$ErrorActionPreference = 'Stop'
$results = [System.Collections.Generic.List[object]]::new()

function Add-Result {
    param([string]$Id, [string]$Name, [bool]$Pass, [string]$Detail)
    $results.Add([pscustomobject]@{ Id=$Id; Name=$Name; Pass=$Pass; Detail=$Detail })
    $tag = if ($Pass) { 'PASS' } else { 'FAIL' }
    Write-Host ("  {0,-4} {1,-5} {2,-50} {3}" -f $Id, $tag, $Name, $Detail)
}

# Password handling. A prompt here is a hang risk: run non-interactively with no -Password and
# Read-Host blocks on stdin forever with no output - exactly how the first attempt at this spike
# failed. Passing a SecureString between processes via Export-/Import-Clixml is not a workaround
# either: DPAPI cannot decrypt under the network-logon token an SSH session gets, so the import
# silently yields $null and you are back at the prompt. Generate in-process instead.
if (-not $Password) {
    if ($AutoPassword) {
        $raw = 'Gx' + [guid]::NewGuid().ToString('N').Substring(0, 20) + '!7q'
        $Password = ConvertTo-SecureString $raw -AsPlainText -Force
        Remove-Variable raw -ErrorAction SilentlyContinue
        Write-Host 'Generated a random password in-process (never printed, never persisted).'
    } elseif ([Environment]::UserInteractive -and -not $env:SSH_CONNECTION) {
        $Password = Read-Host -AsSecureString "Password for $AccountName"
    } else {
        throw 'No -Password supplied and this session is not interactive. Re-run with -AutoPassword.'
    }
}

$provScript = Join-Path $PSScriptRoot 'Provision-GauntletAccount.ps1'
if (-not $SkipProvision) {
    Write-Host "`n== provisioning $AccountName =="
    & $provScript -AccountName $AccountName -Password $Password -InformationAction Continue
}

$sid    = (New-Object System.Security.Principal.NTAccount($AccountName)).Translate([System.Security.Principal.SecurityIdentifier]).Value
$sidObj = New-Object System.Security.Principal.SecurityIdentifier($sid)
$pwsh   = 'C:\Program Files\PowerShell\7\pwsh.exe'

# Scratch dir: the ONLY place the account may write. 'Modify' also grants the read+execute the
# account needs to run its own stub from here.
$scratch = Join-Path $env:ProgramData "pgai-gauntlet-spike\$([guid]::NewGuid().ToString('N').Substring(0,8))"
New-Item -ItemType Directory -Path $scratch -Force | Out-Null
$acl = Get-Acl -LiteralPath $scratch
$acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(
    $sidObj, 'Modify', 'ContainerInherit,ObjectInherit', 'None', 'Allow')))
Set-Acl -LiteralPath $scratch -AclObject $acl
Write-Host "scratch: $scratch"

# C# for the in-sandbox job object, embedded into the stub as text.
$jobCSharp = @'
using System;
using System.Runtime.InteropServices;
public static class GauntletJob {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr CreateJobObject(IntPtr a, string name);
    [DllImport("kernel32.dll")] public static extern bool SetInformationJobObject(IntPtr job, int infoClass, IntPtr info, uint len);
    [DllImport("kernel32.dll")] public static extern bool AssignProcessToJobObject(IntPtr job, IntPtr proc);
    public static bool Assign(IntPtr job, IntPtr proc) { return AssignProcessToJobObject(job, proc); }
    [StructLayout(LayoutKind.Sequential)] public struct IO_COUNTERS { public ulong r,w,o,rt,wt,ot; }
    [StructLayout(LayoutKind.Sequential)] public struct JOBOBJECT_BASIC_LIMIT_INFORMATION {
        public long PerProcessUserTimeLimit, PerJobUserTimeLimit;
        public uint LimitFlags; public UIntPtr MinimumWorkingSetSize, MaximumWorkingSetSize;
        public uint ActiveProcessLimit; public UIntPtr Affinity; public uint PriorityClass, SchedulingClass;
    }
    [StructLayout(LayoutKind.Sequential)] public struct JOBOBJECT_EXTENDED_LIMIT_INFORMATION {
        public JOBOBJECT_BASIC_LIMIT_INFORMATION BasicLimitInformation;
        public IO_COUNTERS IoInfo;
        public UIntPtr ProcessMemoryLimit, JobMemoryLimit, PeakProcessMemoryUsed, PeakJobMemoryUsed;
    }
    public const int ExtendedLimitInformation = 9;
    public const uint LIMIT_ACTIVE_PROCESS = 0x8, LIMIT_PROCESS_MEMORY = 0x100, LIMIT_KILL_ON_JOB_CLOSE = 0x2000;
}
'@

# ------------------------------------------------------------------ launcher
# SPIKE FINDING: Start-Process -Credential uses CreateProcessWithLogonW, which performs an
# INTERACTIVE-type logon, so it is refused outright when SeDenyInteractiveLogonRight is set - the
# design's own hardening blocked its own launch path. A scheduled task with a Password logon type
# performs a BATCH logon instead, which keeps BOTH interactive denies in force and needs no
# P/Invoke from the parent. Measured at ~1s per launch.
#
# Because the job caps the sandbox at ONE process (criterion 4), the task cannot spawn the payload
# as a child: a stub runs in the task's own process, assigns itself to the job, then dot-sources
# the payload with per-stream redirection.
function Invoke-AsSandbox {
    param([string]$Body, [int]$TimeoutSec = 60, [switch]$UseJob, [long]$MemoryCapMB = 0)

    $stem    = Join-Path $scratch ("run-" + [guid]::NewGuid().ToString('N').Substring(0,8))
    $payload = "$stem.payload.ps1"
    $stub    = "$stem.stub.ps1"
    $out     = "$stem.out"; $err = "$stem.err"; $info = "$stem.info"
    Set-Content -LiteralPath $payload -Value $Body -Encoding UTF8

    $prelude = ''
    if ($UseJob) {
        $memLine = ''
        if ($MemoryCapMB -gt 0) {
            $memLine = '$i.ProcessMemoryLimit = [UIntPtr]::new([uint64](' + $MemoryCapMB + ' * 1MB)); $f = $f -bor [GauntletJob]::LIMIT_PROCESS_MEMORY'
        }
        $prelude = @"
try {
    Add-Type -TypeDefinition @'
$jobCSharp
'@ -ErrorAction Stop
    `$h = [GauntletJob]::CreateJobObject([IntPtr]::Zero, `$null)
    `$i = New-Object GauntletJob+JOBOBJECT_EXTENDED_LIMIT_INFORMATION
    `$i.BasicLimitInformation.ActiveProcessLimit = 1
    `$f = [GauntletJob]::LIMIT_ACTIVE_PROCESS -bor [GauntletJob]::LIMIT_KILL_ON_JOB_CLOSE
    $memLine
    `$i.BasicLimitInformation.LimitFlags = `$f
    `$sz = [Runtime.InteropServices.Marshal]::SizeOf(`$i)
    `$pt = [Runtime.InteropServices.Marshal]::AllocHGlobal(`$sz)
    [Runtime.InteropServices.Marshal]::StructureToPtr(`$i, `$pt, `$false)
    [void][GauntletJob]::SetInformationJobObject(`$h, [GauntletJob]::ExtendedLimitInformation, `$pt, `$sz)
    [Runtime.InteropServices.Marshal]::FreeHGlobal(`$pt)
    [void][GauntletJob]::Assign(`$h, (Get-Process -Id `$PID).Handle)
} catch { 'JOBSETUP-FAILED: ' + `$_.Exception.Message | Out-File -LiteralPath '$err' -Append }
"@
    }

    Set-Content -LiteralPath $stub -Encoding UTF8 -Value @"
`$InformationPreference = 'Continue'
$prelude
. '$payload' 1> '$out' 2> '$err' 6> '$info'
exit `$LASTEXITCODE
"@

    $taskName = "pgai-spike-" + [guid]::NewGuid().ToString('N').Substring(0,8)
    $plain = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
                [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Password))
    $timedOut = $false; $code = $null
    try {
        $action = New-ScheduledTaskAction -Execute $pwsh `
                    -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$stub`"" `
                    -WorkingDirectory $scratch
        Register-ScheduledTask -TaskName $taskName -Action $action -User $AccountName `
                    -Password $plain -RunLevel Limited -Force -ErrorAction Stop | Out-Null
        Start-ScheduledTask -TaskName $taskName
        $sw = [Diagnostics.Stopwatch]::StartNew()
        do {
            Start-Sleep -Milliseconds 300
            $ti = Get-ScheduledTaskInfo -TaskName $taskName -ErrorAction SilentlyContinue
        } while ($ti -and $ti.LastTaskResult -eq 267009 -and $sw.Elapsed.TotalSeconds -lt $TimeoutSec)
        if ($ti -and $ti.LastTaskResult -eq 267009) {
            $timedOut = $true
            Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        } else { $code = $ti.LastTaskResult }
    } finally {
        Remove-Variable plain -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
    }

    # Get-Content -Raw on an EMPTY file returns AutomationNull: $null -eq it is true, yet [string]
    # on it yields null and any method call throws. Normalise so callers can treat these as strings.
    $read = {
        param($f)
        if (-not (Test-Path -LiteralPath $f)) { return '' }
        $c = Get-Content -LiteralPath $f -Raw
        if ($null -eq $c) { '' } else { $c }
    }
    [pscustomobject]@{
        TimedOut = $timedOut
        ExitCode = $code
        Stdout   = (& $read $out)
        Stderr   = (& $read $err)
        Info     = (& $read $info)
    }
}

Write-Host "`n== criteria ==`n"

# ---- 1: launch as the account -----------------------------------------------
$r = Invoke-AsSandbox -Body '[Security.Principal.WindowsIdentity]::GetCurrent().Name; exit 0'
$who = $r.Stdout.Trim()
Add-Result '1' 'launch pwsh as the locked-down account' ($who -like "*\$AccountName") "identity=$who exit=$($r.ExitCode)"

# ---- 2: scratch writable, everything else denied ----------------------------
$probe = @"
`$o = @()
try { Set-Content -LiteralPath (Join-Path '$scratch' 'canary.txt') -Value 'ok' -ErrorAction Stop; `$o += 'scratch:WROTE' } catch { `$o += 'scratch:DENIED' }
try { Set-Content -LiteralPath (Join-Path '$env:USERPROFILE' 'pgai-escape.txt') -Value 'x' -ErrorAction Stop; `$o += 'profileWrite:WROTE' } catch { `$o += 'profileWrite:DENIED' }
try { `$null = Get-ChildItem -LiteralPath '$env:USERPROFILE' -ErrorAction Stop; `$o += 'profileRead:ALLOWED' } catch { `$o += 'profileRead:DENIED' }
`$o -join ' '
exit 0
"@
$r = Invoke-AsSandbox -Body $probe
$s = $r.Stdout.Trim()
Add-Result '2a' 'writes succeed inside the granted scratch dir' ($s -match 'scratch:WROTE')       $s
Add-Result '2b' 'COUNTER: write to operator profile denied'     ($s -match 'profileWrite:DENIED') $s
Add-Result '2c' 'COUNTER: read of operator profile denied'      ($s -match 'profileRead:DENIED')  $s

# ---- 3: no network from the sandbox; operator unaffected --------------------
$net = @'
try {
  $c = [Net.Sockets.TcpClient]::new()
  $t = $c.ConnectAsync('192.168.1.195', 22)
  if ($t.Wait(6000) -and $c.Connected) { 'net:CONNECTED' } else { 'net:BLOCKED' }
  $c.Dispose()
} catch { 'net:BLOCKED' }
exit 0
'@
$r = Invoke-AsSandbox -Body $net -TimeoutSec 40
$childNet = $r.Stdout.Trim()
$opOk = $false
try { $c = [Net.Sockets.TcpClient]::new(); $t = $c.ConnectAsync('192.168.1.195', 22); $opOk = $t.Wait(6000) -and $c.Connected; $c.Dispose() } catch { $opOk = $false }
Add-Result '3a' 'outbound TCP from the sandbox is blocked'    ($childNet -match 'net:BLOCKED') $childNet
Add-Result '3b' 'COUNTER: operator session still has network'  $opOk                           "operatorConnected=$opOk"

# ---- 4: no child processes --------------------------------------------------
$spawn = @'
$r = @()
try { $p = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c','exit 0' -PassThru -ErrorAction Stop; $null = $p.WaitForExit(5000); $r += 'startProcess:SPAWNED' }
catch { $r += 'startProcess:BLOCKED' }
try { $null = & cmd.exe /c exit 0 2>&1; if ($LASTEXITCODE -eq 0) { $r += 'ampersand:SPAWNED' } else { $r += 'ampersand:BLOCKED' } }
catch { $r += 'ampersand:BLOCKED' }
$r -join ' '
exit 0
'@
$r = Invoke-AsSandbox -Body $spawn -TimeoutSec 60 -UseJob
$sp = $r.Stdout.Trim()
$jobNote = ''
if ($r.Stderr -match 'JOBSETUP-FAILED') { $jobNote = ' [JOB SETUP FAILED]' }
Add-Result '4' 'child-process creation blocked (ActiveProcessLimit=1)' `
    ($sp -and $sp -notmatch 'SPAWNED') "$sp$jobNote"

# ---- 5: streams and exit code survive ---------------------------------------
$streams = @'
'STDOUT-MARKER'
[Console]::Error.WriteLine('STDERR-MARKER')
Write-Information 'INFO-MARKER'
exit 7
'@
$r = Invoke-AsSandbox -Body $streams
$hasOut  = $r.Stdout -match 'STDOUT-MARKER'
$hasErr  = $r.Stderr -match 'STDERR-MARKER'
$hasInfo = $r.Info   -match 'INFO-MARKER'
Add-Result '5a' 'stdout / stderr / information captured separately' ($hasOut -and $hasErr -and $hasInfo) "out=$hasOut err=$hasErr info=$hasInfo"
Add-Result '5b' 'exit code survives the boundary' ($r.ExitCode -eq 7) "exit=$($r.ExitCode) (want 7)"

# ---- 6: memory cap and timeout reaping --------------------------------------
$hog = @'
$a = [System.Collections.Generic.List[string]]::new()
while ($true) { $a.Add('x' * 10MB) }
exit 0
'@
$r = Invoke-AsSandbox -Body $hog -TimeoutSec 60 -UseJob -MemoryCapMB 256
Add-Result '6a' 'memory cap terminates a deliberate allocator' `
    (-not $r.TimedOut -and $r.ExitCode -ne 0) "timedOut=$($r.TimedOut) exit=$($r.ExitCode)"

$sw = [Diagnostics.Stopwatch]::StartNew()
$r = Invoke-AsSandbox -Body 'Start-Sleep -Seconds 300; exit 0' -TimeoutSec 12 -UseJob
$sw.Stop()
Add-Result '6b' 'timeout reaps a hung run' ($r.TimedOut -and $sw.Elapsed.TotalSeconds -lt 45) `
    "timedOut=$($r.TimedOut) elapsed=$([int]$sw.Elapsed.TotalSeconds)s"

# ------------------------------------------------------------------ summary
Write-Host "`n== summary =="
$pass = @($results | Where-Object Pass).Count
Write-Host ("{0}/{1} criteria passed" -f $pass, $results.Count)
$results | Where-Object { -not $_.Pass } | ForEach-Object { Write-Host ("  FAILED {0}: {1} -- {2}" -f $_.Id, $_.Name, $_.Detail) }
$csv = Join-Path $scratch 'spike-results.csv'
$results | Export-Csv -LiteralPath $csv -NoTypeInformation
Write-Host "results: $csv"
Write-Host "`nTeardown:  .\Provision-GauntletAccount.ps1 -AccountName $AccountName -Remove"
