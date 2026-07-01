function Build-GenAITaskPlanMessages {
    <#
    .SYNOPSIS
        Compose the system+user messages for a /task plan generation call (pure).
    .DESCRIPTION
        Pure. Asks the model for a SMALL ordered list of concrete PowerShell-dev steps for -Goal, given
        the -RepoTree listing. -JsonMode $true requests a JSON object {"steps":[{"description":...}]};
        $false requests a numbered list. -Feedback (non-empty) appends a revision instruction (regenerate).
    .PARAMETER Goal
        The task goal.
    .PARAMETER RepoTree
        A newline-joined listing of the working-dir files (read-only context).
    .PARAMETER JsonMode
        Ask for a JSON steps object (else a numbered list).
    .PARAMETER Feedback
        Optional revision feedback from a regenerate.
    .EXAMPLE
        Build-GenAITaskPlanMessages -Goal 'add /foo' -RepoTree $tree -JsonMode $true
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Goal,
        [string]$RepoTree = '',
        [bool]$JsonMode = $true,
        [string]$Feedback = ''
    )
    $fmt = if ($JsonMode) {
        'Return ONLY a JSON object of the form {"steps":[{"description":"<one concrete step>"}]} and nothing else.'
    } else {
        'Return the plan as a numbered list, one concrete step per line, and nothing else.'
    }
    $sys = 'You are a senior PowerShell developer planning how to accomplish a development goal in an ' +
        'existing repository. Produce a SMALL ordered list of concrete, verifiable steps - each a single ' +
        'clear action (edit a specific file, add a function, write a test, update docs). Do not ' +
        'over-decompose and do not include shell commands to run. ' + $fmt
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.AppendLine("Goal: $Goal")
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Repo files:')
    [void]$sb.AppendLine($RepoTree)
    if (-not [string]::IsNullOrWhiteSpace($Feedback)) {
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine("Revise the previous plan per this feedback: $Feedback")
    }
    return @(
        @{ role = 'system'; content = $sys }
        @{ role = 'user'; content = $sb.ToString() }
    )
}
