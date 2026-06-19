function New-GenAISessionRecord {
    <#
    .SYNOPSIS
        Builds a fresh session record (empty conversation).
    .DESCRIPTION
        Pure. Returns @{ Name; WorkingDir; Created; LastUsed; Pinned=$false; Model; Role; Provider;
        Messages=@() }. Timestamps are taken from -Now (callers pass Get-Date so the helper stays pure).
    .PARAMETER Name
        Display name.
    .PARAMETER WorkingDir
        Bound working directory (a real path).
    .PARAMETER Model
        Active model id.
    .PARAMETER Role
        Active role name (optional).
    .PARAMETER Provider
        Active provider name (optional).
    .PARAMETER Now
        ISO-8601 timestamp for Created/LastUsed.
    .EXAMPLE
        New-GenAISessionRecord -Name 'demo' -WorkingDir 'C:\work' -Model (Get-GenAIDefaultModel) -Now (Get-Date).ToString('o')
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$WorkingDir,
        [string]$Model = '',
        [string]$Role = '',
        [string]$Provider = '',
        [Parameter(Mandatory = $true)][string]$Now
    )
    @{
        Name = $Name; WorkingDir = $WorkingDir; Created = $Now; LastUsed = $Now; Pinned = $false
        Model = $Model; Role = $Role; Provider = $Provider; Messages = @()
    }
}
