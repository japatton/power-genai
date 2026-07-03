function New-GenAITaskRecord {
    <#
    .SYNOPSIS
        Builds a fresh task record (status 'new', empty Steps).
    .DESCRIPTION
        Pure. Returns @{ Name; Goal; WorkingDir; VerifyCommand; Status='new'; Model; Provider; Role;
        Steps=@(); Created; LastUsed }. Timestamps come from -Now so the helper stays pure.
    .PARAMETER Name
        Display name.
    .PARAMETER Goal
        The high-level objective.
    .PARAMETER WorkingDir
        Bound working directory.
    .PARAMETER VerifyCommand
        Human-fixed verify command (stored only; never run here). Optional.
    .PARAMETER Model / Provider / Role
        AI settings for later sub-projects. Optional.
    .PARAMETER Now
        ISO-8601 timestamp for Created/LastUsed.
    .EXAMPLE
        New-GenAITaskRecord -Name 'demo' -Goal 'add /foo' -WorkingDir 'C:\w' -Now (Get-Date).ToString('o')
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Pure record builder; returns a hashtable, changes no state.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Goal,
        [Parameter(Mandatory = $true)][string]$WorkingDir,
        [string]$VerifyCommand = '',
        [string]$Model = '',
        [string]$Provider = '',
        [string]$Role = '',
        [bool]$VerifyEnabled = $false,
        [Parameter(Mandatory = $true)][string]$Now
    )
    @{
        Name = $Name; Goal = $Goal; WorkingDir = $WorkingDir; VerifyCommand = $VerifyCommand
        Status = 'new'; Model = $Model; Provider = $Provider; Role = $Role; VerifyEnabled = $VerifyEnabled
        Steps = @(); Created = $Now; LastUsed = $Now
    }
}
