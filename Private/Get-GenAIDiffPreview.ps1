function Get-GenAIDiffPreview {
    <#
    .SYNOPSIS
        Builds a simple line diff preview between two texts (for the /buildfeature overwrite gate).
    .DESCRIPTION
        Pure helper. Compares line arrays with Compare-Object and renders removed lines as "- x"
        and added lines as "+ y", capped at -MaxLines with an overflow summary line. Not a unified
        diff - just enough for a human to see what an overwrite changes.
        Case-sensitive. Output is unordered: removed lines are not positionally paired with added ones.
    .PARAMETER OldText
        Existing file content.
    .PARAMETER NewText
        Replacement content.
    .PARAMETER MaxLines
        Maximum diff lines to return before summarizing (default 40).
    .EXAMPLE
        Get-GenAIDiffPreview -OldText $old -NewText $new | ForEach-Object { Write-Host $_ }
    .NOTES
        Windows PowerShell 5.1. Private (not exported). Pure: same input -> same output.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$OldText = '',
        [AllowEmptyString()][string]$NewText = '',
        [int]$MaxLines = 40
    )

    $oldLines = ($OldText -replace "`r`n", "`n") -split "`n"
    $newLines = ($NewText -replace "`r`n", "`n") -split "`n"

    $diff = @(Compare-Object -CaseSensitive -ReferenceObject $oldLines -DifferenceObject $newLines)
    if ($diff.Count -eq 0) { return @() }

    $out = New-Object System.Collections.Generic.List[string]
    foreach ($d in $diff) {
        if ($out.Count -ge $MaxLines) { break }
        if ($d.SideIndicator -eq '<=') { $out.Add('- ' + $d.InputObject) }
        elseif ($d.SideIndicator -eq '=>') { $out.Add('+ ' + $d.InputObject) }
    }
    if ($diff.Count -gt $MaxLines) {
        $out.Add('... (' + ($diff.Count - $MaxLines) + ' more changed lines)')
    }
    return $out.ToArray()
}
