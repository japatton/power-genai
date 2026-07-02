function Set-GenAITaskStepStatus {
    <#
    .SYNOPSIS
        Returns a copy of a Steps array with one step's Status (and optionally Result) changed.
    .DESCRIPTION
        Pure. Rebuilds each step as a fresh hashtable; the step whose Index matches -Index gets the new
        Status (and Result when -Result is supplied, else its existing Result is kept). All other steps
        are copied unchanged. Does not mutate the input array. Unknown Index => every step copied as-is.
    .PARAMETER Steps
        The existing steps array.
    .PARAMETER Index
        The Index of the step to change.
    .PARAMETER Status
        The new status for that step.
    .PARAMETER Result
        Optional new Result for that step.
    .EXAMPLE
        Set-GenAITaskStepStatus -Steps $t.Steps -Index 0 -Status 'done' -Result 'applied: a.ps1'
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Pure: returns a new steps array, mutates nothing.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][object[]]$Steps,
        [Parameter(Mandatory = $true)][int]$Index,
        [Parameter(Mandatory = $true)][string]$Status,
        [string]$Result
    )
    $hasResult = $PSBoundParameters.ContainsKey('Result')
    @(foreach ($s in @($Steps)) {
        if ([int]$s.Index -eq $Index) {
            @{
                Index = [int]$s.Index; Description = [string]$s.Description; Status = $Status
                Result = if ($hasResult) { [string]$Result } else { [string]$s.Result }
            }
        } else {
            @{ Index = [int]$s.Index; Description = [string]$s.Description; Status = [string]$s.Status; Result = [string]$s.Result }
        }
    })
}
