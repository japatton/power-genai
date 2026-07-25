function Import-GenAISession {
    <#
    .SYNOPSIS
        Loads one session record from the registry, or $null if missing/corrupt.
    .DESCRIPTION
        Reads <Root>\<safe-name>\session.json, normalizes Messages to @{ role; content } hashtables,
        and returns the record. Returns $null (no throw) when the file is absent or unparsable.
    .PARAMETER Name
        Session display name (sanitized to find the folder).
    .PARAMETER Root
        Registry root (for tests); defaults to Get-GenAISessionPath.
    .EXAMPLE
        Import-GenAISession -Name 'My Proj'
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$Root
    )
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAISessionPath }
    # Resolve-GenAISafeNamePath, not the bare sanitizer: a session directory created under the
    # pre-Unicode ASCII spelling must still be found (see that helper).
    $file = Join-Path (Resolve-GenAISafeNamePath -Root $Root -Name $Name) 'session.json'
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    try { $obj = (Get-Content -LiteralPath $file -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop) } catch { return $null }
    if (-not $obj) { return $null }
    $messages = @(foreach ($m in @($obj.Messages)) { @{ role = [string]$m.role; content = [string]$m.content } })
    @{
        Name = [string]$obj.Name; WorkingDir = [string]$obj.WorkingDir
        Created = [string]$obj.Created; LastUsed = [string]$obj.LastUsed; Pinned = [bool]$obj.Pinned
        Model = [string]$obj.Model; Role = [string]$obj.Role; Provider = [string]$obj.Provider; Messages = $messages
    }
}
