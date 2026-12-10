function Invoke-GenAIDistillOffer {
    <#
    .SYNOPSIS
        The single gate in front of an automatic distillation trigger.
    .DESCRIPTION
        Both automatic triggers (pre-compaction and session close) must behave identically: honour
        POWERGENAI_NO_DISTILL, ask exactly ONE question before any per-candidate review, and never let
        a failure propagate. This lives in one place so the two call sites cannot drift apart.

        The single question matters: declining an automatic trigger must cost one keystroke. Walking a
        user through a candidate queue they never asked for - especially while trying to exit - is how
        a confirmation gate decays into a formality.

        Nothing here throws. At session close a model error, a missing fast model, or an unavailable
        console must not stop the user leaving.

        The model call is TIME-BOUNDED here and nowhere else. "Exit is never blocked" (Decision 1)
        names a slow call, not just a failing one, and PowerShell 7's Invoke-RestMethod waits forever
        by default - so a gateway that accepts the connection and then stalls would hang /exit with no
        way out but Ctrl+C. The bound is applied at THIS layer, not in the provider, because only the
        automatic triggers have a deadline: an explicit /memory distill is something the user chose to
        wait for. Caveat: it reaches only http providers. The claude CLI path is a blocking shell-out
        with no timeout to give, so under /provider claude the automatic triggers remain unbounded.
    .PARAMETER Trigger
        'compact' or 'close' - forwarded to Invoke-GenAIMemoryDistill and recorded in its audit.
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .PARAMETER TimeoutSec
        Wall-clock bound on the model call (default 60). Generous for a fast model summarizing 20
        messages, short enough that a stalled gateway costs one minute rather than the session.
    .EXAMPLE
        Invoke-GenAIDistillOffer -Trigger 'close' | Out-Null
    .NOTES
        PowerShell 7.6+. Private (not exported). Never throws; always returns an [int] (0 when
        suppressed, declined, or on any failure).
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory = $true)][ValidateSet('compact', 'close')][string]$Trigger,
        [string]$Root,
        [int]$TimeoutSec = 60
    )

    try {
        if (-not [string]::IsNullOrWhiteSpace($env:POWERGENAI_NO_DISTILL)) { return 0 }
        if (@($script:genAIChatHistory).Count -eq 0) { return 0 }

        $when = if ($Trigger -eq 'close') { 'before exiting' } else { 'before compacting' }
        $ans = Read-GenAIPrompt -Prompt "Look for facts worth remembering ${when}? (y/N) "
        if ([string]$ans -notmatch '^(y|yes)$') { return 0 }

        return [int](Invoke-GenAIMemoryDistill -Trigger $Trigger -Root $Root -TimeoutSec $TimeoutSec)
    } catch {
        # Never block a compaction or an exit because distillation failed.
        return 0
    }
}
