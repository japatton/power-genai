# global: on purpose. Import-GenAISkill registers each skill's action with .GetNewClosure(), which
# it needs to capture the per-skill variable - but GetNewClosure rebinds the scriptblock to a NEW
# dynamic module, and a module's PRIVATE functions are not visible from there. Every skill therefore
# failed at invoke time with "The term 'Get-GenAISkillPrompt' is not recognized", producing an
# ErrorRecord instead of a prompt, and the TUI's Prompt branch silently does nothing when no string
# comes back - so /code-review, /commit-msg, /readme and /oneshot-script all registered fine and then
# did nothing at all. Global registration makes the name resolvable from the closure; the function
# still EXECUTES in module scope, so its own calls to private helpers keep working.
function global:Get-GenAISkillPrompt {
    <#
    .SYNOPSIS
        Composes the prompt string for a skill invocation (instructions + context + user input).
    .DESCRIPTION
        Given a parsed skill (from ConvertFrom-GenAISkillFile) and the user's argument text, gathers
        the skill's allowlisted local context (via Get-GenAISkillContext) and builds the final prompt
        with ConvertTo-GenAITextPrompt - which redacts secrets and caps length. Returns the prompt
        string; the REPL dispatcher sends it to the gateway as the next turn (skills are 'Prompt'-type
        commands). Does not call the gateway itself.
    .PARAMETER Skill
        A skill hashtable with Body and Context (as returned by ConvertFrom-GenAISkillFile).
    .PARAMETER UserInput
        The argument text the user typed after the slash command (may be empty).
    .EXAMPLE
        $prompt = Get-GenAISkillPrompt -Skill $skill -UserInput 'focus on error handling'
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Skill,
        [string]$UserInput = ''
    )

    $ctx = ''
    if ($Skill.Context -and ([string]$Skill.Context).ToLower() -ne 'none') {
        $ctx = Get-GenAISkillContext -Name $Skill.Context
    }

    $parts = @()
    if (-not [string]::IsNullOrWhiteSpace($ctx)) { $parts += ("--- Local context ($($Skill.Context)) ---`n" + $ctx) }
    if (-not [string]::IsNullOrWhiteSpace($UserInput)) { $parts += $UserInput }
    $body = ($parts -join "`n`n")

    return ConvertTo-GenAITextPrompt -Instruction ([string]$Skill.Body) -Body $body
}
