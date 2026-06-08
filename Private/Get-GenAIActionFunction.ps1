function Get-GenAIActionFunction {
    <#
    .SYNOPSIS
        Finds the backing function name invoked by a slash command's Action scriptblock.
    .DESCRIPTION
        Parses the Action scriptblock's AST and returns the first invoked command that resolves to a
        Function (stripping a leading 'global:'), e.g. the /models action -> 'Get-GenAIModels'. Returns
        $null when no command in the action is a function (e.g. /clear, which only assigns and writes
        to the host). Used by /man to locate the Get-Help target.
    .PARAMETER Action
        The command's Action scriptblock (from the slash-command registry).
    .NOTES
        Windows PowerShell 5.1. Private (not exported).
    #>
    [CmdletBinding()]
    param([scriptblock]$Action)

    if ($null -eq $Action) { return $null }

    $cmds = $Action.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
    foreach ($c in $cmds) {
        $name = $c.GetCommandName()
        if (-not $name) { continue }
        $name = $name -replace '^global:', ''
        if (Get-Command -Name $name -CommandType Function -ErrorAction SilentlyContinue) {
            return $name
        }
    }
    return $null
}
