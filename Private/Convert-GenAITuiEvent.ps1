function Convert-GenAITuiEvent {
    <#
    .SYNOPSIS
        Translates a raw console input event into a semantic TUI action.
    .DESCRIPTION
        Pure. Raw events are hashtables shaped like the native layer's output (Kind =
        Key|Mouse|Resize plus fields). Actions: EditorKey (passthrough to the line editor),
        ScrollUp/ScrollDown (Amount = lines or 'Page'), ScrollTop/ScrollBottom (Ctrl+Home/End),
        SelectStart/SelectExtend/SelectEnd (viewport-relative Row/Col), CopyOrClear (Ctrl+C),
        ClearSelection (Escape with an active selection), Resize, None. Screen rows: 1-3 header,
        4..H-2 viewport, H-1 status, H input; native mouse coordinates are 0-based.
    .PARAMETER RawEvent
        The raw event hashtable.
    .PARAMETER State
        Current TUI state (consulted for Height and selection drag/active flags).
    .EXAMPLE
        $action = Convert-GenAITuiEvent -RawEvent $ev -State $state
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$RawEvent,
        [Parameter(Mandatory = $true)][hashtable]$State
    )

    switch ([string]$RawEvent.Kind) {
        'Resize' { return @{ Type = 'Resize'; Width = [int]$RawEvent.Width; Height = [int]$RawEvent.Height } }
        'Mouse' {
            $wd = [int]$RawEvent.WheelDelta
            if ($wd -gt 0) { return @{ Type = 'ScrollUp'; Amount = 3 } }
            if ($wd -lt 0) { return @{ Type = 'ScrollDown'; Amount = 3 } }

            $H = [int]$State.Height
            $screenRow = [int]$RawEvent.MouseY + 1
            $viewTop = 4; $viewBottom = $H - 2
            $inView = ($screenRow -ge $viewTop -and $screenRow -le $viewBottom)

            if ($RawEvent.Moved) {
                if ($State.Selection.Dragging) {
                    return @{
                        Type = 'SelectExtend'
                        Row = ($screenRow - $viewTop)
                        Col = [int]$RawEvent.MouseX
                        EdgeUp = ($screenRow -lt $viewTop)
                        EdgeDown = ($screenRow -gt $viewBottom)
                    }
                }
                return @{ Type = 'None' }
            }
            if ([int]$RawEvent.MouseButton -eq 1) {
                if ($inView) { return @{ Type = 'SelectStart'; Row = ($screenRow - $viewTop); Col = [int]$RawEvent.MouseX } }
                return @{ Type = 'None' }
            }
            if ([int]$RawEvent.MouseButton -eq 0 -and $State.Selection.Dragging) { return @{ Type = 'SelectEnd' } }
            return @{ Type = 'None' }
        }
        'Key' {
            if (-not $RawEvent.KeyDown) { return @{ Type = 'None' } }
            $vk = [int]$RawEvent.VirtualKey
            $ctrl = [bool]$RawEvent.Ctrl
            if ($ctrl -and $vk -eq 67) { return @{ Type = 'CopyOrClear' } }
            if ($vk -eq 33) { return @{ Type = 'ScrollUp'; Amount = 'Page' } }
            if ($vk -eq 34) { return @{ Type = 'ScrollDown'; Amount = 'Page' } }
            if ($ctrl -and $vk -eq 36) { return @{ Type = 'ScrollTop' } }
            if ($ctrl -and $vk -eq 35) { return @{ Type = 'ScrollBottom' } }
            if ($vk -eq 27 -and $State.Selection.Active) { return @{ Type = 'ClearSelection' } }
            return @{ Type = 'EditorKey'; Vk = $vk; Char = $RawEvent.Char }
        }
    }
    return @{ Type = 'None' }
}
