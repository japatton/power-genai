function Get-GenAIProfile {
    <#
    .SYNOPSIS
        Resolves the active deployment profile and the capability flags derived from it.
    .DESCRIPTION
        PowerGenAI ships configured for an IL5 deployment. Some of that configuration exists for the
        ACCREDITATION rather than for engineering reasons, and on an ordinary workstation it is pure
        friction: PSScriptAnalyzer is treated as permanently absent, the gauntlet demands a
        provisioned account plus a vault, and audit logs are mandatory.

        The 'open' profile relaxes exactly those accreditation artifacts. It deliberately does NOT
        touch the controls that protect the OPERATOR rather than the ATO, because those are worth
        having on any machine and are the reason the AI-assisted commands were safe to ship at all:

          - every write stays behind a human confirm (/apply, /buildfeature, /task run)
          - model output is never piped into /run or !
          - generated code is still statically validated before the gauntlet executes it
          - a distilled memory never overwrites a human-authored fact

        Nor does it flip executing capabilities on by default: /task verify and /gauntlet still
        require their own opt-in in both profiles. Convenience is not a reason to make an executing
        capability easier to trigger by accident.

        Profiles:
          il5   (DEFAULT)  Ships this way. Nothing about the current posture changes unless the
                           operator sets POWERGENAI_PROFILE deliberately.
          open             Non-accredited workstation. PSScriptAnalyzer is expected rather than
                           assumed absent; the gauntlet's dev backend is permitted on Windows; audit
                           logging can be switched off.

        Set with $POWERGENAI_PROFILE. Anything unrecognised resolves to il5 - an unknown value must
        not silently grant relaxations, so the fail-safe direction is the stricter profile.
    .PARAMETER Name
        Override the profile instead of reading $POWERGENAI_PROFILE. For tests.
    .EXAMPLE
        if ((Get-GenAIProfile).AllowUnsandboxedOnWindows) { ... }
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $false)][string]$Name)

    if (-not $PSBoundParameters.ContainsKey('Name')) { $Name = $env:POWERGENAI_PROFILE }
    $resolved = if ($Name -and $Name.Trim().ToLower() -eq 'open') { 'open' } else { 'il5' }
    $isOpen = ($resolved -eq 'open')

    [pscustomobject]@{
        Name = $resolved

        # --- accreditation artifacts, relaxed in 'open' -----------------------------------------
        # PSScriptAnalyzer is never installed on an IL5 box, so its absence there is normal and
        # silent. On a workstation its absence means a real check is missing and worth saying so.
        ExpectScriptAnalyzer      = $isOpen
        # IL5 requires the gauntlet run under a provisioned locked-down account with a vault-held
        # credential. On a workstation that is a wall in front of the tool's only purpose, and the
        # dev backend (which still needs its own explicit opt-in) is the sane answer - including on
        # Windows, where it is refused outright under il5.
        AllowUnsandboxedOnWindows = $isOpen
        # Audit logs are an accreditation requirement. Off-IL5 they are useful but not mandatory,
        # so POWERGENAI_NO_AUDIT is honoured only here.
        AuditRequired             = (-not $isOpen)
        # The deploy-boundary rule (only code ships; docs/tests are dev-only) is an IL5 packaging
        # constraint, not a property of the software.
        EnforceDeployBoundary     = (-not $isOpen)

        # --- deliberately IDENTICAL in both profiles ---------------------------------------------
        # Recorded as flags so the invariants are visible in one place and a future change has to
        # argue with them explicitly rather than drift.
        RequireWriteConfirm       = $true   # /apply, /buildfeature, /task run always ask
        NeverExecuteModelOutput   = $true   # /run and ! take human-typed input only
        RequireStaticPreflight    = $true   # the gauntlet still validates before executing
        ProtectHumanMemory        = $true   # distillation never overwrites a human fact
    }
}
