function Test-GenAIGauntletBackend {
    <#
    .SYNOPSIS
        Resolves and qualifies the gauntlet's isolation backend. Returns a record whose Qualified
        property is the ONLY thing that may permit execution.
    .DESCRIPTION
        Gates 1 and 2 of the three the design requires (gate 3, the typed confirmation, belongs to
        the /gauntlet command):

          gate 1  $POWERGENAI_ENABLE_GAUNTLET must be set. Unset in the shipped configuration, so a
                  deployment that copies the module changes nothing about its posture.
          gate 2  $POWERGENAI_GAUNTLET_BACKEND must NAME the isolation. An admin picks it; the tool
                  never picks one silently.

        REFUSE, NEVER DEGRADE. Every failure path here returns Qualified = $false with a Reason.
        There is deliberately no fallback that would run generated code as the current user, and no
        prompt fallback for a missing credential - a human typing a password into a terminal is
        precisely what the credential design says never happens.

        Backends:

          account:<name>    A dedicated locked-down local account (the V1 implementation). Qualifies
                            only when the account exists, is NOT an administrator, an account-scoped
                            outbound firewall block is present, and the credential resolves from the
                            configured vault.
          dev-unsandboxed   Developer boxes only. Runs with NO isolation, so it demands
                            $POWERGENAI_GAUNTLET_DEV_UNSANDBOXED=1 as a second opt-in and REFUSES on
                            Windows outright - it must never be the thing running on a deployed host.
          appcontainer      Reserved. Researched and stronger, but deferred; refuses as
                            not-implemented rather than silently resolving to something weaker.

        Credentials come from Microsoft.PowerShell.SecretManagement (Get-Secret), which is the
        vendor-neutral surface: whatever vault the site runs - Azure Key Vault, HashiCorp, KeePass -
        exposes the same call, so nothing here is tied to a product. Per the maintainer's
        disposition, the harness never stores, caches or rotates the secret.
    .PARAMETER Backend
        Override the backend string instead of reading $POWERGENAI_GAUNTLET_BACKEND. For tests.
    .PARAMETER SkipCredential
        Qualify everything except the vault lookup. Used by '/gauntlet list', which reports whether
        a host could run the harness without pulling a secret to answer the question.
    .EXAMPLE
        $b = Test-GenAIGauntletBackend
        if (-not $b.Qualified) { Write-Warning $b.Reason; return }
    .NOTES
        PowerShell 7.6+. Private (not exported). Executes nothing.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)][string]$Backend,
        [Parameter(Mandatory = $false)][switch]$SkipCredential
    )

    $result = [ordered]@{
        Qualified   = $false
        Backend     = ''
        Kind        = ''
        AccountName = ''
        Credential  = $null
        Reason      = ''
    }

    # ---- gate 1 -------------------------------------------------------------------------------
    if ([string]::IsNullOrWhiteSpace($env:POWERGENAI_ENABLE_GAUNTLET)) {
        $result.Reason = 'POWERGENAI_ENABLE_GAUNTLET is not set. The gauntlet executes model-authored code and is off by default; set it deliberately, on a host where that has been approved.'
        return [pscustomobject]$result
    }

    # ---- gate 2 -------------------------------------------------------------------------------
    if (-not $PSBoundParameters.ContainsKey('Backend')) { $Backend = $env:POWERGENAI_GAUNTLET_BACKEND }
    if ([string]::IsNullOrWhiteSpace($Backend)) {
        $result.Reason = 'POWERGENAI_GAUNTLET_BACKEND names the required isolation and is not set. Expected "account:<name>", or "dev-unsandboxed" on a developer box. There is no default: the tool will not choose an isolation level on your behalf.'
        return [pscustomobject]$result
    }
    $result.Backend = $Backend

    switch -Regex ($Backend) {

        '^appcontainer$' {
            $result.Kind = 'appcontainer'
            $result.Reason = 'The appcontainer backend is reserved but not implemented. It refuses rather than resolving to a weaker isolation you did not ask for.'
            return [pscustomobject]$result
        }

        '^dev-unsandboxed$' {
            $result.Kind = 'dev-unsandboxed'
            # Under the il5 profile this backend is refused on Windows outright: a deployed host
            # must name real isolation. The 'open' profile permits it, because on a non-accredited
            # Windows workstation the account+vault requirement is a wall in front of the tool's
            # only purpose. The second opt-in below still applies either way - the profile relaxes
            # WHERE this backend is allowed, never whether it needs asking for.
            if ($IsWindows -and -not (Get-GenAIProfile).AllowUnsandboxedOnWindows) {
                $result.Reason = 'dev-unsandboxed refuses on Windows under the il5 profile. It provides NO isolation and a deployed host must name a real backend. On a non-accredited workstation set POWERGENAI_PROFILE=open.'
                return [pscustomobject]$result
            }
            if ($env:POWERGENAI_GAUNTLET_DEV_UNSANDBOXED -ne '1') {
                $result.Reason = 'dev-unsandboxed additionally requires POWERGENAI_GAUNTLET_DEV_UNSANDBOXED=1, because it runs generated code with no isolation at all.'
                return [pscustomobject]$result
            }
            $result.Qualified = $true
            $result.Reason = 'dev-unsandboxed: NO ISOLATION. Generated code runs as you, in a scratch directory, bounded only by a timeout.'
            return [pscustomobject]$result
        }

        '^account:(.+)$' {
            $name = $Matches[1].Trim()
            $result.Kind = 'account'
            $result.AccountName = $name

            if (-not $IsWindows) {
                $result.Reason = "The account backend requires Windows; this host is not Windows."
                return [pscustomobject]$result
            }
            if ([string]::IsNullOrWhiteSpace($name)) {
                $result.Reason = 'The account backend needs an account name: "account:<name>".'
                return [pscustomobject]$result
            }

            $user = Get-LocalUser -Name $name -ErrorAction SilentlyContinue
            if (-not $user) {
                $result.Reason = "Local account '$name' does not exist. Provision it first (docs/superpowers/spikes/Provision-GauntletAccount.ps1)."
                return [pscustomobject]$result
            }
            if (-not $user.Enabled) {
                $result.Reason = "Local account '$name' is disabled."
                return [pscustomobject]$result
            }

            # An administrator sandbox is not a sandbox. Checked rather than assumed, because the
            # whole containment argument rests on this account being unprivileged.
            # Fail CLOSED when membership cannot be read. This used to swallow the error and carry on
            # with an empty list, so the one check the containment argument rests on passed whenever
            # it could not run - and Get-LocalGroupMember is known to throw on a group holding an
            # orphaned SID, which is common on a domain-joined box.
            $admins = @()
            try { $admins = @(Get-LocalGroupMember -Group 'Administrators' -ErrorAction Stop) } catch {
                $result.Reason = "Could not read the Administrators group to confirm '$name' is unprivileged ($($_.Exception.Message)). Refusing: an unverified sandbox account is not a sandbox."
                return [pscustomobject]$result
            }
            if ($admins | Where-Object { $_.Name -like "*\$name" }) {
                $result.Reason = "Local account '$name' is a member of Administrators. Refusing: an administrative sandbox provides no containment."
                return [pscustomobject]$result
            }

            # The account-scoped outbound block is the network control. Its absence is a refusal,
            # not a warning - on an air-gapped network it still governs lateral movement.
            $sid = $null
            try { $sid = (New-Object System.Security.Principal.NTAccount($name)).Translate([System.Security.Principal.SecurityIdentifier]).Value } catch { Write-Verbose ("SID lookup for '$name' failed: " + $_.Exception.Message) }
            if (-not $sid) {
                $result.Reason = "Could not resolve a SID for '$name'."
                return [pscustomobject]$result
            }
            $rule = @(Get-NetFirewallRule -Direction Outbound -Action Block -Enabled True -ErrorAction SilentlyContinue |
                      Where-Object { try { (($_ | Get-NetFirewallSecurityFilter -ErrorAction Stop).LocalUser) -match [regex]::Escape($sid) } catch { $false } })
            if ($rule.Count -eq 0) {
                $result.Reason = "No enabled outbound Block rule scoped to '$name' was found. Refusing: without it the sandbox has network access."
                return [pscustomobject]$result
            }

            if ($SkipCredential) {
                $result.Qualified = $true
                $result.Reason = "account:$name qualifies (credential not checked)."
                return [pscustomobject]$result
            }

            $cred = Get-GenAIGauntletCredential -AccountName $name
            if (-not $cred.Credential) {
                # Fail closed. A prompt here would put a human at a terminal typing the password the
                # design states it never handles.
                $result.Reason = "Credential for '$name' could not be retrieved: $($cred.Reason)"
                return [pscustomobject]$result
            }
            $result.Credential = $cred.Credential
            $result.Qualified  = $true
            $result.Reason     = "account:$name qualifies."
            return [pscustomobject]$result
        }

        default {
            $result.Reason = "Unknown backend '$Backend'. Expected 'account:<name>', 'dev-unsandboxed', or the reserved 'appcontainer'."
            return [pscustomobject]$result
        }
    }
}

function Get-GenAIGauntletCredential {
    <#
    .SYNOPSIS
        Retrieves the sandbox account credential from the configured secret vault. Never prompts.
    .DESCRIPTION
        Uses Microsoft.PowerShell.SecretManagement, the vendor-neutral vault surface, so the site's
        choice of vault is not this module's concern. Configuration:

          $POWERGENAI_GAUNTLET_SECRET   the secret's name (defaults to the account name)
          $POWERGENAI_GAUNTLET_VAULT    the vault name (optional; omit to use the default vault)

        Returns @{ Credential; Reason }. Credential is $null on every failure, and the caller must
        treat that as a refusal - there is no prompt fallback, by design.
    .PARAMETER AccountName
        The account the credential is for; also the default secret name.
    .NOTES
        PowerShell 7.6+. Private (not exported). Never logs or persists the secret.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$AccountName)

    $out = @{ Credential = $null; Reason = '' }

    if (-not (Get-Module -ListAvailable Microsoft.PowerShell.SecretManagement)) {
        $out.Reason = 'Microsoft.PowerShell.SecretManagement is not installed, so no vault can be queried.'
        return $out
    }
    $secretName = if ($env:POWERGENAI_GAUNTLET_SECRET) { $env:POWERGENAI_GAUNTLET_SECRET } else { $AccountName }

    try {
        $params = @{ Name = $secretName; ErrorAction = 'Stop' }
        if ($env:POWERGENAI_GAUNTLET_VAULT) { $params['Vault'] = $env:POWERGENAI_GAUNTLET_VAULT }
        $secret = Get-Secret @params

        if ($secret -is [System.Management.Automation.PSCredential]) {
            $out.Credential = $secret
        } elseif ($secret -is [System.Security.SecureString]) {
            $out.Credential = New-Object System.Management.Automation.PSCredential($AccountName, $secret)
        } else {
            # Refuse a plaintext String secret rather than converting it: accepting one would mean
            # the password had already been handled in the clear somewhere upstream.
            $out.Reason = "Secret '$secretName' is a $($secret.GetType().Name); expected a PSCredential or SecureString."
            return $out
        }
    } catch {
        $out.Reason = "vault lookup for '$secretName' failed: $($_.Exception.Message)"
        return $out
    }
    $out.Reason = 'ok'
    return $out
}
