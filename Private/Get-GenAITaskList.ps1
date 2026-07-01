function Get-GenAITaskList {
    <#
    .SYNOPSIS
        Enumerates all task records, sorted active-status first then most-recently-used.
    .DESCRIPTION
        Reads each <Root>\<name>\task.json via Import-GenAITask (skipping corrupt ones) and sorts by
        (Status -eq 'active') desc, then LastUsed (parsed [datetime], missing/garbage = oldest) desc.
        -Root defaults to Get-GenAITaskPath. Never crawls outside the registry.
    .PARAMETER Root
        Registry root (for tests); defaults to Get-GenAITaskPath.
    .EXAMPLE
        Get-GenAITaskList
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([string]$Root)
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAITaskPath }
    if (-not (Test-Path -LiteralPath $Root)) { return @() }
    $recs = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($d in @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue)) {
        if (Test-Path -LiteralPath (Join-Path $d.FullName 'task.json')) {
            $r = Import-GenAITask -Name $d.Name -Root $Root
            if ($r) { $recs.Add($r) }
        }
    }
    $sortKey = {
        $v = [string]$_.LastUsed
        try { [datetime]::Parse($v, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind) }
        catch { [datetime]::MinValue }
    }
    @($recs | Sort-Object @{ Expression = { [string]$_.Status -eq 'active' }; Descending = $true }, @{ Expression = $sortKey; Descending = $true })
}
