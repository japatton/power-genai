function Get-GenAIRelativeTime {
    <#
    .SYNOPSIS
        Formats an ISO-8601 timestamp as a short relative age ('just now', 'Nm ago', 'Nh ago', 'Nd ago').
    .DESCRIPTION
        Pure. Parses -Iso (round-trip/invariant), subtracts it from -Now, and buckets the span into a
        compact human string: under a minute -> 'just now', under an hour -> minutes, under a day ->
        hours, otherwise days. Unparseable input returns ''. -Now is supplied by the caller (Get-Date at
        the call site) so this helper does no clock read and stays pure/testable. Shared by the launch
        session picker (Format-GenAISessionPicker) and the /session list rows.
    .PARAMETER Iso
        The ISO-8601 timestamp to age (e.g. a session's LastUsed).
    .PARAMETER Now
        The reference "now" the age is measured against.
    .EXAMPLE
        Get-GenAIRelativeTime -Iso $rec.LastUsed -Now (Get-Date)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [string]$Iso,
        [datetime]$Now = [datetime]::MinValue
    )
    $dt = [datetime]::MinValue
    try { $dt = [datetime]::Parse($Iso, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind) } catch { return '' }
    $span = $Now - $dt
    if ($span.TotalSeconds -lt 60) { return 'just now' }
    if ($span.TotalMinutes -lt 60) { return ([int]$span.TotalMinutes).ToString() + 'm ago' }
    if ($span.TotalHours -lt 24) { return ([int]$span.TotalHours).ToString() + 'h ago' }
    return ([int]$span.TotalDays).ToString() + 'd ago'
}
