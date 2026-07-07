function Get-GenAIActivityVerbs {
    <#
    .SYNOPSIS
        The thinking-status verb cycle (data): what the spinner says while the model works.
    .DESCRIPTION
        Single source for the Claude-Code-style activity verbs. The spinner ThreadJob receives this
        array via -ArgumentList (thread jobs cannot call module functions) and composes the same
        string Format-GenAIActivityStatus defines - the formatter is the tested contract. Pure.
    .EXAMPLE
        $verbs = Get-GenAIActivityVerbs
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param()
    return @('Thinking', 'Reasoning', 'Composing', 'Distilling', 'Weaving', 'Pondering', 'Synthesizing', 'Brewing')
}

function Format-GenAIActivityStatus {
    <#
    .SYNOPSIS
        Composes the live thinking status: '<Verb>... (<N>s)', verb advancing every 4 seconds.
    .DESCRIPTION
        Pure contract for the spinner's status text (the ThreadJob inlines this same composition).
        The verb index is floor(Seconds/4) modulo the verb count; negative seconds clamp to 0.
    .PARAMETER Verbs
        The verb cycle (Get-GenAIActivityVerbs).
    .PARAMETER Seconds
        Elapsed whole seconds since the turn started.
    .EXAMPLE
        Format-GenAIActivityStatus -Verbs (Get-GenAIActivityVerbs) -Seconds 12
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string[]]$Verbs, [int]$Seconds)
    if ($Seconds -lt 0) { $Seconds = 0 }
    $verb = $Verbs[[int][Math]::Floor($Seconds / 4) % [Math]::Max(1, $Verbs.Count)]
    return ($verb + '... (' + $Seconds + 's)')
}
