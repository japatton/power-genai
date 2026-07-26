function Get-GenAIMemoryTriggerWord {
    <#
    .SYNOPSIS
        Derives a capped list of trigger keywords from a fact's text.
    .DESCRIPTION
        Pure helper (no I/O). Runs the fact text through Get-GenAIMemoryTokenSet - the same tokenizer
        the recall scorer uses on the turn text - and keeps the first -Max words in text order.

        Using the shared tokenizer is the point: a derived trigger is guaranteed to be matchable by
        the scorer. Deriving with different rules would silently produce triggers that can never fire.

        Deterministic: no AI call. The user can always hand-edit the triggers: line afterward.
    .PARAMETER Text
        The fact body.
    .PARAMETER Max
        Maximum number of triggers to keep (default 8).
    .EXAMPLE
        Get-GenAIMemoryTriggerWord -Text 'The test suite needs Pester 5'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [int]$Max = 8
    )

    if ($Max -le 0) { return @() }
    $all = @(Get-GenAIMemoryTokenSet -Text $Text)
    if ($all.Count -le $Max) { return @($all) }
    return @($all[0..($Max - 1)])
}
