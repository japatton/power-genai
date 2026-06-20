function Get-GenAISessionList {
    <#
    .SYNOPSIS
        Enumerates all session records, sorted pinned-first then most-recently-used.
    .DESCRIPTION
        Reads each <Root>\<name>\session.json via Import-GenAISession (skipping corrupt ones) and
        returns the records sorted by Pinned (desc) then LastUsed (desc). LastUsed is sorted by its
        parsed [datetime] value (ISO 8601 round-trip), with missing/unparseable timestamps treated as
        oldest, so a bad value never throws or sorts ahead of a real date. -Root defaults to
        Get-GenAISessionPath. Never crawls outside the registry.
    .PARAMETER Root
        Registry root (for tests); defaults to Get-GenAISessionPath.
    .EXAMPLE
        Get-GenAISessionList
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [CmdletBinding()]
    param([string]$Root)
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Get-GenAISessionPath }
    if (-not (Test-Path -LiteralPath $Root)) { return @() }
    $recs = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($d in @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue)) {
        if (Test-Path -LiteralPath (Join-Path $d.FullName 'session.json')) {
            $r = Import-GenAISession -Name $d.Name -Root $Root
            if ($r) { $recs.Add($r) }
        }
    }
    $sortKey = {
        $v = [string]$_.LastUsed
        try { [datetime]::Parse($v, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind) }
        catch { [datetime]::MinValue }
    }
    @($recs | Sort-Object @{ Expression = { [bool]$_.Pinned }; Descending = $true }, @{ Expression = $sortKey; Descending = $true })
}
