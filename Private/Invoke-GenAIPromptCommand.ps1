function Invoke-GenAIPromptCommand {
    <#
    .SYNOPSIS
        Runs a Prompt-type slash command's action and returns the prompt it built - or why it did not.
    .DESCRIPTION
        A Prompt command's action does not talk to the model; it BUILDS the text that will be sent
        (skills, the /triage-* bundle, /explain-error, generated Prompt commands). The contract is:
        the last STRING the action emits is the prompt, and everything else it emits (Write-Host
        notices, warnings, error records) is for the human.

        This exists because that contract used to be applied inline in the TUI loop behind
        `catch { $captured = @() }`. An action that THREW therefore produced no prompt and no
        notices: the command appeared in /help and in the dropdown, accepted its argument, and did
        nothing at all - no turn, no message, no error. Every skill shipped in that state for weeks.
        The specific cause was fixed, but the swallow that hid it was not, so the next throwing
        Prompt command (a user skill, a generated command) would have vanished the same way.

        Never throws and never returns silence. Exactly one of these holds on return:
          - Prompt is non-blank            -> send it
          - Failed is $true, Message set   -> the action threw
          - Notices is non-empty           -> the action explained itself (e.g. "no error to explain")
          - Message is set                 -> the action emitted nothing at all, which is reported
    .PARAMETER Name
        The command name (for the messages).
    .PARAMETER Action
        The command's registered action scriptblock.
    .PARAMETER CommandArgs
        The rest of the input line.
    .EXAMPLE
        $r = Invoke-GenAIPromptCommand -Name 'code-review' -Action $cmdInfo.Action -CommandArgs $cmdArgs
        if ($r.Prompt) { Invoke-GenAIChatTurn -UserInput $r.Prompt ... }
    .NOTES
        PowerShell 7.6+. Private (not exported). Runs the action, which is trusted registry code -
        never model output.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][scriptblock]$Action,
        [AllowEmptyString()][AllowNull()][string]$CommandArgs = ''
    )
    $out = @{ Prompt = ''; Notices = @(); Failed = $false; Message = '' }
    try {
        $captured = @(& $Action $CommandArgs *>&1)
    } catch {
        $out.Failed = $true
        $out.Message = "Command failed: /$Name - $($_.Exception.Message)"
        return $out
    }
    $out.Notices = @($captured | Where-Object { $_ -isnot [string] })
    $prompt = @($captured | Where-Object { $_ -is [string] }) | Select-Object -Last 1
    if (-not [string]::IsNullOrWhiteSpace([string]$prompt)) {
        $out.Prompt = [string]$prompt
        return $out
    }
    # No prompt. An error record among the notices means the action failed without throwing; the
    # record itself is displayed by the caller, so only the flag is needed here.
    if (@($out.Notices | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] }).Count -gt 0) {
        $out.Failed = $true
    }
    if (@($out.Notices).Count -eq 0) {
        $out.Message = "/$Name produced no prompt, so nothing was sent to the model."
    }
    return $out
}
