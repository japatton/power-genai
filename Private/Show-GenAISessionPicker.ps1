function Show-GenAISessionPicker {
    <#
    .SYNOPSIS
        Interactive launch-time session picker (thin shell over the pure render/reducer).
    .DESCRIPTION
        Builds the item list from Get-GenAITuiSessionItems (LastUsed pulled from the registry records
        for relative time), then loops reading keys with [Console]::ReadKey and feeding them to
        Step-GenAISessionPicker, reprinting via Format-GenAISessionPicker until a result commits.
        Returns @{ Action='resume'; Name } | @{ Action='new'; Name } | @{ Action='quit' }.
        CI-untested (requires a real console).
    .EXAMPLE
        $choice = Show-GenAISessionPicker
    .NOTES
        PowerShell 7.6+. Private (not exported). Thin native shell.
    #>
    [CmdletBinding()]
    param()

    $items = @(Get-GenAITuiSessionItems | ForEach-Object {
        @{ Name = $_.Name; WorkingDir = $_.WorkingDir; Pinned = $_.Pinned; Active = $_.Active; LastUsed = '' }
    })
    # Get-GenAITuiSessionItems omits LastUsed; pull it from the registry records for relative time.
    $byName = @{}
    foreach ($r in @(Get-GenAISessionList)) { $byName[[string]$r.Name] = [string]$r.LastUsed }
    foreach ($it in $items) { $it.LastUsed = [string]$byName[[string]$it.Name] }

    $state = @{ Items = $items; Selected = 0; Mode = 'list'; NameInput = '' }
    for ($i = 0; $i -lt $items.Count; $i++) { if ([bool]$items[$i].Active) { $state.Selected = $i; break } }

    while ($true) {
        $now = Get-Date
        $rows = @(Format-GenAISessionPicker -Items $state.Items -Selected $state.Selected -Mode $state.Mode -NameInput $state.NameInput -Now $now)
        [Console]::Clear()
        foreach ($row in $rows) { Write-Host $row }
        $k = [Console]::ReadKey($true)
        $r = Step-GenAISessionPicker -State $state -Key @{ Vk = [int]$k.Key.value__; Char = [string]$k.KeyChar }
        $state = $r.State
        if ($r.Result) { [Console]::Clear(); return $r.Result }
    }
}
