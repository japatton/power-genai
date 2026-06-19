function Set-GenAISessionState {
    <#
    .SYNOPSIS
        Returns a copy of a session record with live state (messages/settings) and LastUsed updated.
    .DESCRIPTION
        Pure. Used to snapshot the live conversation/settings into the active record before saving.
        Does not mutate the input record. Keeps Name/WorkingDir/Created/Pinned from the original.
    .PARAMETER Session
        The existing record.
    .PARAMETER Messages
        The conversation history to store.
    .PARAMETER Model / Role / Provider
        Current settings.
    .PARAMETER Now
        ISO-8601 timestamp for LastUsed.
    .EXAMPLE
        Set-GenAISessionState -Session $s -Messages $h -Model $m -Now (Get-Date).ToString('o')
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Session,
        [object[]]$Messages = @(),
        [string]$Model = '',
        [string]$Role = '',
        [string]$Provider = '',
        [Parameter(Mandatory = $true)][string]$Now
    )
    @{
        Name = [string]$Session.Name; WorkingDir = [string]$Session.WorkingDir
        Created = [string]$Session.Created; LastUsed = $Now; Pinned = [bool]$Session.Pinned
        Model = $Model; Role = $Role; Provider = $Provider; Messages = @($Messages)
    }
}
