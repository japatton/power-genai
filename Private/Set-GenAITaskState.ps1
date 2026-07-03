function Set-GenAITaskState {
    <#
    .SYNOPSIS
        Returns a copy of a task record with LastUsed bumped and (optionally) Status/Steps updated.
    .DESCRIPTION
        Pure. Does not mutate the input. Keeps Name/Goal/WorkingDir/VerifyCommand/Model/Provider/Role/
        Created. Status and Steps change only when those parameters are supplied.
    .PARAMETER Task
        The existing record.
    .PARAMETER Status
        New status (optional).
    .PARAMETER Steps
        New steps array (optional).
    .PARAMETER Now
        ISO-8601 timestamp for LastUsed.
    .EXAMPLE
        Set-GenAITaskState -Task $t -Status 'active' -Now (Get-Date).ToString('o')
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Pure: returns a new record copy, mutates nothing.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Task,
        [string]$Status,
        [object[]]$Steps,
        [Parameter(Mandatory = $true)][string]$Now
    )
    $newStatus = if ($PSBoundParameters.ContainsKey('Status')) { [string]$Status } else { [string]$Task.Status }
    $newSteps = if ($PSBoundParameters.ContainsKey('Steps')) { @($Steps) } else { @($Task.Steps) }
    @{
        Name = [string]$Task.Name; Goal = [string]$Task.Goal; WorkingDir = [string]$Task.WorkingDir
        VerifyCommand = [string]$Task.VerifyCommand; Status = $newStatus
        Model = [string]$Task.Model; Provider = [string]$Task.Provider; Role = [string]$Task.Role
        VerifyEnabled = [bool]$Task.VerifyEnabled
        Steps = $newSteps; Created = [string]$Task.Created; LastUsed = $Now
    }
}
