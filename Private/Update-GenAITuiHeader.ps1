function Update-GenAITuiHeader {
    <#
    .SYNOPSIS
        Refreshes the TUI header fields from live session state (model, stream, JSON probe, turns).
    .DESCRIPTION
        Called by the TUI loop before each render so /model and /stream changes show
        immediately. JsonMode maps the cached probe tri-state ($null -> '?', $true -> 'on',
        $false -> 'off') and NEVER triggers a probe. Tokens and LastTurnSeconds are loop-owned
        and not touched here.
    .PARAMETER State
        The TUI state hashtable (mutates State.Header).
    .EXAMPLE
        Update-GenAITuiHeader -State $state
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Mutates only the in-memory TUI state hashtable; no system or persistent state is changed, so ShouldProcess does not apply.')]
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][hashtable]$State)

    $providerPrefix = ''
    if ($script:genAIProvider -and $script:genAIProvider.Name -ne 'stark') {
        $providerPrefix = [string]$script:genAIProvider.Name + ':'
    }
    $State.Header.Model = $providerPrefix + [string]$script:genAIActiveModel
    $State.Header.StreamOn = [bool]$script:genAIStreamEnabled
    $State.Header.JsonMode = if ($null -eq $script:genAIJsonModeSupported) { '?' }
        elseif ($script:genAIJsonModeSupported) { 'on' } else { 'off' }
    $State.Header.Turns = [int]([Math]::Floor(@($script:genAIChatHistory).Count / 2))
}
