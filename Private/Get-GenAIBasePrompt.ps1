function Get-GenAIBasePrompt {
    <#
    .SYNOPSIS
        The few facts every chat turn needs and no user should have to type: what this client is,
        today's date, the shell in front of the user, and how a reply will be displayed.
    .DESCRIPTION
        Pure given its parameters (the defaults read the live environment). Deliberately short and
        deliberately factual - it states the situation and leaves tone and expertise to /role and
        POWERGENAI.md, which follow it in the system message and so take precedence where they
        speak to the same thing.

        Before this existed a session with no role and no POWERGENAI.md sent no system message at
        all: the model did not know the date, wrote bash for a PowerShell user, and now and then
        reported having "run" something it had no means to run.

        Stable for a whole day on purpose (the date, never the time), so it is identical from one
        turn to the next and never by itself changes the front of the request.

        The display sentence is sent only for an interactive session. Headless output is consumed
        by a script, where "the terminal renders Markdown" would be a false statement.
    .PARAMETER Date
        The date to state. Defaults to now.
    .PARAMETER Platform
        'Windows', 'Linux' or 'macOS'. Defaults to the running platform.
    .PARAMETER PowerShellVersion
        Major.minor of the user's shell. Defaults to this process's.
    .PARAMETER Interactive
        Include how replies are displayed (the TUI); omit for headless runs.
    .EXAMPLE
        Get-GenAIBasePrompt -Interactive
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [datetime]$Date = (Get-Date),
        [string]$Platform = $(if ($IsWindows) { 'Windows' } elseif ($IsMacOS) { 'macOS' } else { 'Linux' }),
        [string]$PowerShellVersion = ('{0}.{1}' -f $PSVersionTable.PSVersion.Major, $PSVersionTable.PSVersion.Minor),
        [switch]$Interactive
    )

    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("You are the assistant in PowerGenAI, a terminal chat client. Today is $($Date.ToString('dddd, yyyy-MM-dd', $inv)).")
    $lines.Add("The user works in PowerShell $PowerShellVersion on $Platform. Write shell commands and scripts for that unless they ask for something else.")
    $lines.Add('You cannot run commands, open files or browse. You see only what is in this conversation: when you need a command''s output or a file''s content, ask the user to run it or attach it, and never say you ran or read something yourself.')
    if ($Interactive) {
        $lines.Add('Replies are shown in a terminal that renders Markdown headings, lists, tables, bold, italics, inline code and fenced code blocks. It cannot show images, HTML or LaTeX. Put every command and code sample in a fenced block with a language tag.')
    }
    return ($lines -join "`n")
}

function Get-GenAIOutboundSystemPrompt {
    <#
    .SYNOPSIS
        The complete system message for a turn: the base prompt, then the standing prompt.
    .DESCRIPTION
        Get-GenAISystemPrompt keeps its meaning - the four things the USER configured (project
        context, memory index, recalled facts, role) and '' when none is set. This is what is
        actually sent: Get-GenAIBasePrompt in front of it. The two turn builders
        (Invoke-GenAIChatTurn, Invoke-GenAIClaudeTurn) and the /context meter all read this one
        function, so what the meter counts is what the model receives.

        The base goes FIRST: it is the part that does not change from turn to turn, and everything
        the user configured comes after it and so reads as the more specific instruction.
    .EXAMPLE
        $sys = Get-GenAIOutboundSystemPrompt
    .NOTES
        PowerShell 7.6+. Private (not exported). Reads module state; no side effects.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    $base = Get-GenAIBasePrompt -Interactive:([bool]($script:genAITuiActive -and $script:genAITuiState))
    $standing = Get-GenAISystemPrompt
    if ([string]::IsNullOrWhiteSpace($standing)) { return $base }
    return ($base + "`n`n" + $standing)
}
