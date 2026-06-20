function Format-GenAISessionPicker {
    <#
    .SYNOPSIS
        Renders the launch-time session picker to plain text rows (the thin shell prints them).
    .DESCRIPTION
        Pure. In 'list' mode: a title, one row per session ('> ' cursor on Selected, '*' active
        marker, name, working dir, relative last-used computed from -Now), a trailing '+ New session…'
        row (cursor when Selected == Items.Count), and a footer hint. In 'name' mode: a title and the
        name-entry line 'New session name: <NameInput>'. Relative time is derived from -Now so the
        function stays pure (no Get-Date).
    .PARAMETER Items
        Array of @{ Name; WorkingDir; Pinned; LastUsed; Active }.
    .PARAMETER Selected
        Cursor index over 0..Items.Count (the last index is the New entry).
    .PARAMETER Mode
        'list' or 'name'.
    .PARAMETER NameInput
        The in-progress new-session name (name mode).
    .PARAMETER Now
        Current time, used to render relative last-used strings.
    .EXAMPLE
        Format-GenAISessionPicker -Items $items -Selected 0 -Mode 'list' -NameInput '' -Now (Get-Date)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        $Items,
        [int]$Selected = 0,
        [string]$Mode = 'list',
        [string]$NameInput = '',
        [datetime]$Now = [datetime]::MinValue
    )

    $rel = {
        param([string]$iso)
        $dt = [datetime]::MinValue
        try { $dt = [datetime]::Parse($iso, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind) } catch { return '' }
        $span = $Now - $dt
        if ($span.TotalSeconds -lt 60) { return 'just now' }
        if ($span.TotalMinutes -lt 60) { return ([int]$span.TotalMinutes).ToString() + 'm ago' }
        if ($span.TotalHours -lt 24) { return ([int]$span.TotalHours).ToString() + 'h ago' }
        return ([int]$span.TotalDays).ToString() + 'd ago'
    }

    $rows = [System.Collections.Generic.List[string]]::new()
    $items = @($Items)

    if ($Mode -eq 'name') {
        $rows.Add('  Name your new session:')
        $rows.Add('')
        $rows.Add('  New session name: ' + $NameInput)
        $rows.Add('')
        $rows.Add('  [Enter] create   [Esc] back')
        return $rows.ToArray()
    }

    $rows.Add('  Resume a session:')
    $rows.Add('')
    for ($i = 0; $i -lt $items.Count; $i++) {
        $it = $items[$i]
        $cursor = if ($i -eq $Selected) { '> ' } else { '  ' }
        $active = if ([bool]$it.Active) { '*' } else { ' ' }
        $when = & $rel ([string]$it.LastUsed)
        $rows.Add($cursor + $active + ' ' + [string]$it.Name + '   ' + [string]$it.WorkingDir + '   ' + $when)
    }
    $newCursor = if ($Selected -ge $items.Count) { '> ' } else { '  ' }
    $rows.Add($newCursor + '  + New session…')
    $rows.Add('')
    $rows.Add('  [Enter] resume   [↑↓] pick   [n] new   [q] quit')
    return $rows.ToArray()
}

function Step-GenAISessionPicker {
    <#
    .SYNOPSIS
        Pure reducer for the launch-time session picker.
    .DESCRIPTION
        Given the picker State (@{ Items; Selected; Mode; NameInput }) and a Key (@{ Vk; Char }),
        returns @{ State; Result }. Result is $null until an action commits:
        @{ Action='resume'; Name }, @{ Action='new'; Name }, or @{ Action='quit' }. In 'list' mode
        Up/Down move the cursor over 0..Items.Count (last = New), Enter resumes a session or opens
        name entry on New, 'n' opens name entry, 'q'/Esc quit. In 'name' mode printable chars and
        Backspace edit NameInput, Enter (non-empty) commits a new session, Esc returns to the list.
    .PARAMETER State
        The picker state hashtable.
    .PARAMETER Key
        @{ Vk = <int virtual key>; Char = <string> }.
    .EXAMPLE
        Step-GenAISessionPicker -State $st -Key @{ Vk = 40; Char = '' }
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$State,
        [Parameter(Mandatory = $true)][hashtable]$Key
    )

    $vk = [int]$Key.Vk
    $ch = [string]$Key.Char
    $items = @($State.Items)
    $n = $items.Count
    $result = $null

    if ([string]$State.Mode -eq 'name') {
        if ($vk -eq 13) {
            $name = ([string]$State.NameInput).Trim()
            if (-not [string]::IsNullOrEmpty($name)) { $result = @{ Action = 'new'; Name = $name } }
        } elseif ($vk -eq 27) {
            $State.Mode = 'list'; $State.NameInput = ''
        } elseif ($vk -eq 8) {
            $s = [string]$State.NameInput
            if ($s.Length -gt 0) { $State.NameInput = $s.Substring(0, $s.Length - 1) }
        } elseif ($ch.Length -ge 1 -and [int][char]$ch[0] -ge 32) {
            $State.NameInput = [string]$State.NameInput + $ch[0]
        }
        return @{ State = $State; Result = $result }
    }

    switch ($vk) {
        38 { $State.Selected = [Math]::Max(0, [int]$State.Selected - 1) }
        40 { $State.Selected = [Math]::Min($n, [int]$State.Selected + 1) }
        13 {
            if ([int]$State.Selected -lt $n) { $result = @{ Action = 'resume'; Name = [string]$items[[int]$State.Selected].Name } }
            else { $State.Mode = 'name'; $State.NameInput = '' }
        }
        27 { $result = @{ Action = 'quit' } }
        default {
            if ($ch -in @('n', 'N')) { $State.Mode = 'name'; $State.NameInput = '' }
            elseif ($ch -in @('q', 'Q')) { $result = @{ Action = 'quit' } }
        }
    }
    return @{ State = $State; Result = $result }
}
