function Format-GenAITaskRunProgress {
    <#
    .SYNOPSIS
        Builds the /task run all per-step header and the run summary line (pure).
    .DESCRIPTION
        Pure string builder. Kind 'step' -> "[char]0x25B8 [n/total] <desc>" (the panel active glyph). Kind 'summary' -> a line keyed by
        StopReason (complete / max / failed / declined / paused / none), with a "/task run all to resume" hint when
        steps remain. No IO, no state.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][ValidateSet('step', 'summary')][string]$Kind,
        [int]$StepNumber, [int]$Total, [string]$Description,
        [int]$Done, [string]$StopReason, [int]$StopStep
    )
    if ($Kind -eq 'step') {
        return (([char]0x25B8) + ' [' + $StepNumber + '/' + $Total + '] ' + $Description)
    }
    switch ($StopReason) {
        'complete' { return ('✓ Done - all steps complete or skipped (' + $Done + ' this run).') }
        'max'      { return ('■ Ran ' + $Done + ' step(s); more remain - /task run all to resume.') }
        'failed'   { return ('■ Stopped at step ' + $StopStep + ' (failed) - review, then /task run all to resume.') }
        'declined' { return ('■ Stopped at step ' + $StopStep + ' (declined) - /task run all to resume.') }
        'paused'   { return ('⏸ Paused at step ' + $StopStep + ' - verify not confirmed; /task run all to resume.') }
        'none'     { return ('■ Stopped - nothing actionable (' + $Done + ' done this run).') }
        default    { return ('■ Stopped (' + $Done + ' done this run) - /task run all to resume.') }
    }
}
