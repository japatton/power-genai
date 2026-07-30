<#
.SYNOPSIS
Provision (or remove) the locked-down local account the /gauntlet sandbox executes as.

.DESCRIPTION
This is the reviewable provisioning artifact the design spec promises the ISSO. It creates a
non-administrative local account with:

  - no group membership beyond Users
  - deny-interactive and deny-remote-interactive logon rights (it may only be used via
    the batch/network logon the harness performs)
  - an account-scoped outbound firewall block (New-NetFirewallRule -LocalUser <SDDL>), so the
    block follows the ACCOUNT and never becomes host-wide
  - explicit deny ACEs on the operator's profile and the PowerGenAI app-data root, so operator
    data is DENIED rather than merely ungranted
  - write access to nothing except a per-run scratch directory granted at run time

It never stores the password. The caller supplies it as a SecureString and is responsible for
retention (a LAPS-managed password satisfies the design).

.PARAMETER AccountName
Local account to create. Defaults to 'pgai-gauntlet'.

.PARAMETER Password
The account password, as a SecureString.

.PARAMETER ProtectPath
Paths to place explicit deny ACEs on. Defaults to the operator profile and the PowerGenAI
app-data root.

.PARAMETER Remove
Tear down: remove the account, its firewall rule, and the deny ACEs.

.EXAMPLE
$p = Read-Host -AsSecureString 'password'
.\Provision-GauntletAccount.ps1 -Password $p

.EXAMPLE
.\Provision-GauntletAccount.ps1 -Remove
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$AccountName = 'pgai-gauntlet',
    [System.Security.SecureString]$Password,
    [string[]]$ProtectPath,
    [switch]$Remove
)

$ErrorActionPreference = 'Stop'
$ruleName = "PowerGenAI gauntlet - block outbound for $AccountName"

function Get-AccountSid {
    param([string]$Name)
    try { (New-Object System.Security.Principal.NTAccount($Name)).Translate([System.Security.Principal.SecurityIdentifier]).Value }
    catch { $null }
}

# Default protections: the operator's profile and the app-data root that holds sessions/memory.
if (-not $ProtectPath) {
    $ProtectPath = @($env:USERPROFILE, (Join-Path $env:APPDATA 'PowerGenAI')) |
        Where-Object { $_ -and (Test-Path -LiteralPath $_) }
}

# ---------------------------------------------------------------- teardown
if ($Remove) {
    $sid = Get-AccountSid -Name $AccountName
    foreach ($p in $ProtectPath) {
        if (-not (Test-Path -LiteralPath $p)) { continue }
        if (-not $sid) { continue }
        if ($PSCmdlet.ShouldProcess($p, 'remove deny ACE')) {
            $acl = Get-Acl -LiteralPath $p
            $removed = @($acl.Access | Where-Object { $_.IdentityReference.Value -eq $sid -or $_.IdentityReference.Value -like "*\$AccountName" })
            foreach ($ace in $removed) { [void]$acl.RemoveAccessRule($ace) }
            if ($removed.Count -gt 0) { Set-Acl -LiteralPath $p -AclObject $acl }
        }
    }
    if (Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue) {
        if ($PSCmdlet.ShouldProcess($ruleName, 'remove firewall rule')) {
            Remove-NetFirewallRule -DisplayName $ruleName
        }
    }
    if (Get-LocalUser -Name $AccountName -ErrorAction SilentlyContinue) {
        if ($PSCmdlet.ShouldProcess($AccountName, 'remove local account')) {
            Remove-LocalUser -Name $AccountName
        }
    }
    Write-Information "Removed $AccountName, its firewall rule, and its deny ACEs." -InformationAction Continue
    return
}

if (-not $Password) { throw 'Password is required unless -Remove is specified.' }

# ---------------------------------------------------------------- account
if (Get-LocalUser -Name $AccountName -ErrorAction SilentlyContinue) {
    # Converge to the requested state: the supplied password is authoritative. Without this the
    # account keeps whatever password it was first created with, and a later run launches with a
    # freshly generated one and fails with "The user name or password is incorrect".
    Write-Information "Account $AccountName already exists; reapplying configuration and resetting its password." -InformationAction Continue
    if ($PSCmdlet.ShouldProcess($AccountName, 'reset password')) {
        Set-LocalUser -Name $AccountName -Password $Password
    }
} elseif ($PSCmdlet.ShouldProcess($AccountName, 'create local account')) {
    # -Description is capped at 48 characters by New-LocalUser; longer text is a binding error.
    New-LocalUser -Name $AccountName -Password $Password -PasswordNeverExpires `
        -UserMayNotChangePassword -Description 'PowerGenAI gauntlet sandbox account' | Out-Null
}

# Users only. Explicitly ensure it is NOT an administrator.
if ($PSCmdlet.ShouldProcess($AccountName, 'confine group membership to Users')) {
    foreach ($g in @(Get-LocalGroup)) {
        $isMember = $false
        try { $isMember = @(Get-LocalGroupMember -Group $g -ErrorAction Stop |
                            Where-Object { $_.Name -like "*\$AccountName" }).Count -gt 0 } catch { }
        if ($isMember -and $g.Name -ne 'Users') { Remove-LocalGroupMember -Group $g -Member $AccountName }
    }
}

$sid = Get-AccountSid -Name $AccountName
if (-not $sid) { throw "Could not resolve the SID for $AccountName." }
Write-Information "Account SID: $sid" -InformationAction Continue

# ---------------------------------------------------------------- logon rights
# Deny interactive and remote-interactive logon: the harness uses a batch/network logon only.
# secedit is the supported surface for user-rights assignment without extra modules.
if ($PSCmdlet.ShouldProcess($AccountName, 'deny interactive and remote logon rights')) {
    $inf = Join-Path $env:TEMP "pgai-rights-$([guid]::NewGuid().ToString('N')).inf"
    $db  = Join-Path $env:TEMP "pgai-rights-$([guid]::NewGuid().ToString('N')).sdb"
    $cur = Join-Path $env:TEMP "pgai-rights-cur-$([guid]::NewGuid().ToString('N')).inf"
    secedit /export /areas USER_RIGHTS /cfg $cur | Out-Null
    $lines = Get-Content -LiteralPath $cur
    function Merge-Right {
        param([string]$RightName, [string[]]$Lines, [string]$Sid)
        $existing = @($Lines | Where-Object { $_ -match "^$RightName\s*=" })
        if ($existing.Count -gt 0) {
            $vals = ($existing[0] -split '=', 2)[1].Trim()
            if ($vals -notmatch [regex]::Escape("*$Sid")) { $vals = "$vals,*$Sid" }
            "$RightName = $vals"
        } else { "$RightName = *$Sid" }
    }
    $deny = @(
        (Merge-Right -RightName 'SeDenyInteractiveLogonRight'       -Lines $lines -Sid $sid)
        (Merge-Right -RightName 'SeDenyRemoteInteractiveLogonRight' -Lines $lines -Sid $sid)
    )
    @(
        '[Unicode]'
        'Unicode=yes'
        '[Version]'
        'signature="$CHICAGO$"'
        'Revision=1'
        '[Privilege Rights]'
    ) + $deny | Set-Content -LiteralPath $inf -Encoding Unicode
    secedit /configure /db $db /cfg $inf /areas USER_RIGHTS | Out-Null
    Remove-Item -LiteralPath $inf, $db, $cur -Force -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------- network
# Account-scoped, so it blocks THIS account and leaves the operator's own traffic alone.
if (Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue) {
    Remove-NetFirewallRule -DisplayName $ruleName
}
if ($PSCmdlet.ShouldProcess($ruleName, 'create account-scoped outbound block')) {
    New-NetFirewallRule -DisplayName $ruleName -Direction Outbound -Action Block `
        -LocalUser "D:(A;;CC;;;$sid)" -Profile Any -Enabled True | Out-Null
}

# ---------------------------------------------------------------- deny ACEs
foreach ($p in $ProtectPath) {
    if (-not (Test-Path -LiteralPath $p)) { continue }
    if ($PSCmdlet.ShouldProcess($p, "deny all access to $AccountName")) {
        $acl = Get-Acl -LiteralPath $p
        # Pass a SecurityIdentifier OBJECT, not the SID string: the string overload is treated as
        # an account NAME and fails with "Some or all identity references could not be translated".
        $sidObj = New-Object System.Security.Principal.SecurityIdentifier($sid)
        $ace = New-Object System.Security.AccessControl.FileSystemAccessRule(
            $sidObj, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Deny')
        $acl.AddAccessRule($ace)
        Set-Acl -LiteralPath $p -AclObject $acl
    }
}

Write-Information "Provisioned $AccountName (SID $sid): Users-only, logon-restricted, outbound-blocked, denied on $($ProtectPath.Count) path(s)." -InformationAction Continue
