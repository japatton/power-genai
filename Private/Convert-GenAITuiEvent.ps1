function Convert-GenAITuiEvent {
    <#
    .SYNOPSIS
        Translates a raw console input event into a semantic TUI action.
    .DESCRIPTION
        Pure. Raw events are hashtables shaped like the native layer's output (Kind =
        Key|Mouse|Resize plus fields). Actions: EditorKey (passthrough to the line editor),
        ScrollUp/ScrollDown (Amount = lines or 'Page'), ScrollTop/ScrollBottom (Ctrl+Home/End),
        SelectStart/SelectExtend/SelectEnd (viewport-relative Row/Col), CopyOrClear (Ctrl+C),
        ClearSelection (Escape with an active selection), Resize, None. Screen geometry is
        layout-driven: the header occupies the first (Get-GenAITuiHeaderHeight) rows, then
        Get-GenAITuiBottomLayout's ViewH viewport rows, then the status/input box (boxed or the
        classic single-row footer); native mouse coordinates are 0-based.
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
        'Paste' {
            # A collapsed paste burst (ConvertTo-GenAITuiPasteEvent). It goes to the editor only when
            # the editor owns the keyboard; a focused panel or reverse-search drops it, exactly as
            # those modes swallow typed characters they have no use for.
            $tpP = $State.TaskPanel
            $spP = $State.SessionPanel
            if (($tpP -and [bool]$tpP.Focused) -or ($spP -and [bool]$spP.Focused)) { return @{ Type = 'None' } }
            if ($State.ReverseSearch -and $State.ReverseSearch.Active) { return @{ Type = 'None' } }
            return @{ Type = 'EditorInsert'; Text = [string]$RawEvent.Text }
        }
        'Resize' { return @{ Type = 'Resize'; Width = [int]$RawEvent.Width; Height = [int]$RawEvent.Height } }
        'Mouse' {
            $wd = [int]$RawEvent.WheelDelta
            if ($wd -gt 0) { return @{ Type = 'ScrollUp'; Amount = 3 } }
            if ($wd -lt 0) { return @{ Type = 'ScrollDown'; Amount = 3 } }

            $screenRow = [int]$RawEvent.MouseY + 1
            $viewTop = (Get-GenAITuiHeaderHeight) + 1; $viewBottom = $viewTop + [int](Get-GenAITuiBottomLayout -State $State).ViewH - 1
            $inView = ($screenRow -ge $viewTop -and $screenRow -le $viewBottom)

            # When the sidebar is visible the conversation occupies only the content columns; clamp
            # selection there so drags never bleed into the sidebar (which has no mouse role in v1).
            $contentW = Get-GenAITuiContentWidth -State $State
            $mx = [int]$RawEvent.MouseX
            $col = [Math]::Min($mx, [Math]::Max(0, $contentW - 1))

            if ($RawEvent.Moved) {
                if ($State.Selection.Dragging) {
                    return @{
                        Type = 'SelectExtend'
                        Row = ($screenRow - $viewTop)
                        Col = $col
                        EdgeUp = ($screenRow -lt $viewTop)
                        EdgeDown = ($screenRow -gt $viewBottom)
                    }
                }
                return @{ Type = 'None' }
            }
            if ([int]$RawEvent.MouseButton -eq 1) {
                if ($inView -and $mx -lt $contentW) { return @{ Type = 'SelectStart'; Row = ($screenRow - $viewTop); Col = $col } }
                return @{ Type = 'None' }
            }
            if ([int]$RawEvent.MouseButton -eq 0 -and $State.Selection.Dragging) { return @{ Type = 'SelectEnd' } }
            return @{ Type = 'None' }
        }
        'Key' {
            if (-not $RawEvent.KeyDown) { return @{ Type = 'None' } }
            $vk = [int]$RawEvent.VirtualKey
            $ctrl = [bool]$RawEvent.Ctrl

            # Task panel: when focused it owns nav keys (mirrors the session block) and swallows the
            # rest; Ctrl+T or Esc blurs. Placed first so a focused task panel wins the Ctrl+T cycle and
            # the session block. Guarded so a state without TaskPanel is unaffected.
            $tp = $State.TaskPanel
            if ($tp -and [bool]$tp.Focused) {
                if ($ctrl -and $vk -eq 84) { return @{ Type = 'TaskPanelBlur' } }   # Ctrl+T toggles off
                switch ($vk) {
                    38 { return @{ Type = 'TaskPanelMove'; Dir = -1 } }   # Up
                    40 { return @{ Type = 'TaskPanelMove'; Dir = 1 } }    # Down
                    13 { return @{ Type = 'TaskRunKey' } }                # Enter -> run next actionable
                    27 { return @{ Type = 'TaskPanelBlur' } }             # Esc
                }
                if (-not $ctrl) {
                    $ch = [string]$RawEvent.Char
                    if ($ch -eq 's' -or $ch -eq 'S') { return @{ Type = 'TaskSkipKey' } }
                    if ($ch -eq 'r' -or $ch -eq 'R') { return @{ Type = 'TaskResetKey' } }
                }
                return @{ Type = 'None' }   # nav mode swallows all other keys
            }

            # Ctrl+T cycles the sidebar: task-mode + panel visible -> focus the task panel; else flip
            # the sidebar to the task view. (A focused task panel already handled Ctrl+T above as blur.)
            # Placed before the focused-session nav block so it fires from any session state.
            if ($ctrl -and $vk -eq 84) {
                if ([string]$State.SidebarMode -eq 'task' -and $State.SessionPanel -and [bool]$State.SessionPanel.Visible) {
                    return @{ Type = 'TaskPanelFocus' }
                }
                return @{ Type = 'ToggleTaskPanel' }
            }

            # Session switcher panel: when focused, it owns nav keys (and swallows the rest); when
            # only visible, Ctrl+S grabs focus. Guarded so a state without SessionPanel is unaffected.
            $sp = $State.SessionPanel
            if ($sp -and [bool]$sp.Focused) {
                if ($ctrl -and $vk -eq 83) { return @{ Type = 'SessionBlur' } }   # Ctrl+S toggles off
                switch ($vk) {
                    38 { return @{ Type = 'SessionMove'; Dir = -1 } }   # Up
                    40 { return @{ Type = 'SessionMove'; Dir = 1 } }    # Down
                    13 { return @{ Type = 'SessionActivate' } }         # Enter
                    27 { return @{ Type = 'SessionBlur' } }             # Esc
                }
                return @{ Type = 'None' }   # nav mode swallows all other keys
            }
            if ($ctrl -and $vk -eq 83 -and $sp -and [bool]$sp.Visible) { return @{ Type = 'SessionPanelFocus' } }

            # Ctrl+R reverse-incremental-search mode owns the keystroke while active.
            if ($State.ReverseSearch -and $State.ReverseSearch.Active) {
                if ($ctrl -and $vk -eq 82) { return @{ Type = 'ReverseSearchNext' } }       # Ctrl+R again -> older
                if ($vk -eq 27) { return @{ Type = 'ReverseSearchCancel' } }                 # Esc
                if ($vk -eq 13) { return @{ Type = 'ReverseSearchAccept' } }                 # Enter
                if ($vk -eq 8)  { return @{ Type = 'ReverseSearchBackspace' } }              # Backspace
                if (@(37, 39, 36, 35, 38, 40) -contains $vk) { return @{ Type = 'ReverseSearchAccept' } }  # arrows/Home/End exit to edit
                $ch = [string]$RawEvent.Char
                if ($ch.Length -ge 1 -and [int][char]$ch[0] -ge 32) { return @{ Type = 'ReverseSearchType'; Char = $ch[0] } }
                return @{ Type = 'None' }
            }

            # Shift+Enter, Ctrl+Enter or Ctrl+J add a line break instead of sending. Three spellings
            # because terminals disagree about which they pass through. Checked before the dropdown
            # so that "start a new line" never turns into "accept a completion".
            if (($vk -eq 13 -and ([bool]$RawEvent.Shift -or $ctrl)) -or ($ctrl -and $vk -eq 74)) {
                return @{ Type = 'EditorInsert'; Text = "`n" }
            }

            # While the slash-command dropdown is open, a few keys drive the popup instead of the
            # editor; everything else (printable chars, Backspace) falls through to EditorKey, whose
            # buffer edit re-runs the matcher and updates/closes the popup.
            if ($State.Autocomplete -and $State.Autocomplete.Visible -and -not $ctrl) {
                switch ($vk) {
                    38 { return @{ Type = 'CompletionMove'; Dir = -1 } }   # Up
                    40 { return @{ Type = 'CompletionMove'; Dir = 1 } }    # Down
                    9  { return @{ Type = 'CompletionAccept' } }           # Tab
                    13 { return @{ Type = 'CompletionAccept' } }           # Enter
                    27 { return @{ Type = 'CompletionDismiss' } }          # Esc
                }
            }

            if ($ctrl -and $vk -eq 82) { return @{ Type = 'ReverseSearchStart' } }   # Ctrl+R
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
