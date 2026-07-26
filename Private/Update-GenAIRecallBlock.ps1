function Update-GenAIRecallBlock {
    <#
    .SYNOPSIS
        Computes this turn's recalled-memory block into module state.
    .DESCRIPTION
        Scores the cached memory store against the turn text, formats the chosen bodies, and stores
        the result in $script:GenAIRecalledBlock (the string Get-GenAISystemPrompt injects) plus
        $script:GenAIRecalledNames (what the TUI notice reports).

        Called ONCE per turn, before the system prompt is composed. Using module state rather than a
        parameter is deliberate: Invoke-GenAIClaudeTurn is called from inside Invoke-GenAIChatTurn and
        composes its OWN system prompt, so a parameter would have to be threaded through both call
        sites - and any future caller that forgot would silently lose recall on that provider.

        Also consumes $script:genAIRecallForced (set by /recall) exactly once, matching /attach's
        one-shot semantics.
    .PARAMETER UserText
        The user's message for this turn.
    .PARAMETER AssistantText
        The previous assistant reply, scored at half weight.
    .EXAMPLE
        Update-GenAIRecallBlock -UserText $userInput -AssistantText $lastReply
    .NOTES
        PowerShell 7.6+. Private (not exported). Mutates module state; no I/O.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Populates in-memory module state for the current turn; no system state changes.')]
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$UserText = '',
        [AllowEmptyString()][string]$AssistantText = ''
    )

    $forced = @($script:genAIRecallForced)
    $script:genAIRecallForced = @()          # one-shot, like /attach

    $chosen = @(Select-GenAIRecalledMemory -Memories @($script:GenAIMemory) `
        -UserText $UserText -AssistantText $AssistantText -Force $forced)

    $script:GenAIRecalledNames = @($chosen | ForEach-Object { [string]$_.Name })
    $script:GenAIRecalledBlock = Format-GenAIRecalledMemory -Recalled $chosen -AllMemories @($script:GenAIMemory)
}
