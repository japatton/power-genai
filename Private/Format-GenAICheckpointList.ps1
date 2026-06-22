function Format-GenAICheckpointList {
    <# .SYNOPSIS Render checkpoint records into colored @{ Text; Color } lines, newest first. #>
    [CmdletBinding()]
    param([object[]]$Checkpoints = @())
    $cps = @($Checkpoints)
    if ($cps.Count -eq 0) { return @(@{ Text = '(no checkpoints)'; Color = 'DarkGray' }) }
    $lines = [System.Collections.Generic.List[object]]::new()
    foreach ($c in ($cps | Sort-Object { [int]$_.Id } -Descending)) {
        $label = [string]$c.Label
        $lines.Add(@{ Text = ("#$($c.Id)  $($c.Created)  files=$($c.FileCount)  $label").TrimEnd(); Color = 'Gray' })
    }
    return $lines.ToArray()
}
