function Import-GenAITask {
    <#
    .SYNOPSIS
        Loads one task record from the registry, or $null if missing/corrupt.
    .DESCRIPTION
        Reads <Root>\<safe-name>\task.json, normalizes fields and the Steps array, and returns the
        record. Returns $null (no throw) when the file is absent or unparsable.
    .PARAMETER Name
        Task display name (sanitized to find the folder).
    .PARAMETER Root
        Registry root (for tests); defaults to Get-GenAITaskPath.
    .EXAMPLE
        Import-GenAITask -Name 'My Task'
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$Root
    )
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAITaskPath }
    # Resolve-GenAISafeNamePath, not the bare sanitizer: a task directory created under the
    # pre-Unicode ASCII spelling must still be found (see that helper).
    $file = Join-Path (Resolve-GenAISafeNamePath -Root $Root -Name $Name -Kind task) 'task.json'
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    try { $obj = (Get-Content -LiteralPath $file -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop) } catch { return $null }
    if (-not $obj) { return $null }
    $steps = @(foreach ($s in @($obj.Steps)) {
        @{ Index = [int]$s.Index; Description = [string]$s.Description; Status = [string]$s.Status; Result = [string]$s.Result }
    })
    @{
        Name = [string]$obj.Name; Goal = [string]$obj.Goal; WorkingDir = [string]$obj.WorkingDir
        VerifyCommand = [string]$obj.VerifyCommand; Status = [string]$obj.Status
        Model = [string]$obj.Model; Provider = [string]$obj.Provider; Role = [string]$obj.Role
        VerifyEnabled = [bool]$obj.VerifyEnabled
        Steps = $steps; Created = [string]$obj.Created; LastUsed = [string]$obj.LastUsed
    }
}
