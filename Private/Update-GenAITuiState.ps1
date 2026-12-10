function Update-GenAITuiState {
    <#
    .SYNOPSIS
        The TUI state reducer: applies a semantic action, returning state + side-effect descriptors.
    .DESCRIPTION
        Deterministic (no I/O): mutates and returns the state plus an Effects array the impure
        loop executes (@{ Type='Copy'; Text } for clipboard, @{ Type='SubmitLine'; Text } for a
        submitted input line). Editor keys delegate to the existing Step-GenAILineEditor reducer
        (Context supplies its -History and -CommandNames); its Submit action becomes the
        SubmitLine effect, and ListMatches becomes a dim info line via Add-GenAITuiLine.
    .PARAMETER State
        The TUI state hashtable.
    .PARAMETER Action
        The semantic action from Convert-GenAITuiEvent.
    .PARAMETER Context
        @{ History = string[]; CommandNames = string[] } for the line editor.
    .EXAMPLE
        $r = Update-GenAITuiState -State $state -Action $action -Context $ctx
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Pure in-memory state reducer for the TUI event loop; no system state is changed, so ShouldProcess does not apply.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$State,
        [Parameter(Mandatory = $true)][hashtable]$Action,
        [hashtable]$Context = @{ History = @(); CommandNames = @() }
    )

    $effects = [System.Collections.Generic.List[hashtable]]::new()
    $W = Get-GenAITuiContentWidth -State $State
    $viewH = [int](Get-GenAITuiBottomLayout -State $State).ViewH

    $getVis = { @((Get-GenAITuiVisualLines -State $State -Width $W).ToArray()) }
    $clampOffset = { param($vis)
        $maxOffset = [Math]::Max(0, @($vis).Count - $viewH)
        $State.ScrollOffset = [Math]::Max(0, [Math]::Min([int]$State.ScrollOffset, $maxOffset))
    }
    $windowStart = { param($vis)
        $endIdx = @($vis).Count - [int]$State.ScrollOffset
        [Math]::Max(0, $endIdx - $viewH)
    }

    switch ([string]$Action.Type) {
        'ScrollUp' {
            $amt = if ("$($Action.Amount)" -eq 'Page') { $viewH } else { [int]$Action.Amount }
            $State.ScrollOffset = [int]$State.ScrollOffset + $amt
            & $clampOffset (& $getVis)
        }
        'ScrollDown' {
            $amt = if ("$($Action.Amount)" -eq 'Page') { $viewH } else { [int]$Action.Amount }
            $State.ScrollOffset = [Math]::Max(0, [int]$State.ScrollOffset - $amt)
            if ([int]$State.ScrollOffset -eq 0) { $State.NewWhileScrolled = 0 }
        }
        'ScrollTop' {
            $vis = & $getVis
            $State.ScrollOffset = [Math]::Max(0, @($vis).Count - $viewH)
        }
        'ScrollBottom' {
            $State.ScrollOffset = 0
            $State.NewWhileScrolled = 0
        }
        'SelectStart' {
            $vis = & $getVis
            $absRow = (& $windowStart $vis) + [int]$Action.Row
            $pos = ConvertTo-GenAITuiBufferPosition -VisualRows $vis -RowIndex $absRow -Column ([int]$Action.Col)
            $State.Selection.Active = $true
            $State.Selection.Dragging = $true
            $State.Selection.Anchor = @{ Line = $pos.Line; Char = $pos.Char }
            $State.Selection.Focus = @{ Line = $pos.Line; Char = $pos.Char }
            $State.Selection.EdgeDir = 0
            $State.Selection.LastCol = [int]$Action.Col
            $State.Status = ''
        }
        'SelectExtend' {
            if ($State.Selection.Dragging) {
                if ($Action.EdgeUp) { $State.ScrollOffset = [int]$State.ScrollOffset + 1 }
                elseif ($Action.EdgeDown) { $State.ScrollOffset = [Math]::Max(0, [int]$State.ScrollOffset - 1) }
                $vis = & $getVis
                & $clampOffset $vis
                $row = [Math]::Max(0, [Math]::Min([int]$Action.Row, $viewH - 1))
                $absRow = (& $windowStart $vis) + $row
                $pos = ConvertTo-GenAITuiBufferPosition -VisualRows $vis -RowIndex $absRow -Column ([int]$Action.Col)
                $State.Selection.Focus = @{ Line = $pos.Line; Char = $pos.Char }
                $State.Selection.EdgeDir = if ($Action.EdgeUp) { -1 } elseif ($Action.EdgeDown) { 1 } else { 0 }
                $State.Selection.LastCol = [int]$Action.Col
            }
        }
        'SelectEnd' {
            $State.Selection.Dragging = $false
            $State.Selection.EdgeDir = 0
        }
        'ClearSelection' {
            $State.Selection.Active = $false
            $State.Selection.Dragging = $false
            $State.Selection.EdgeDir = 0
        }
        'CopyOrClear' {
            if ($State.Selection.Active) {
                $text = Get-GenAITuiSelectionText -State $State
                if (-not [string]::IsNullOrEmpty($text)) {
                    $effects.Add(@{ Type = 'Copy'; Text = $text })
                    $State.Status = 'copied'
                } else {
                    $State.Status = ''
                }
                $State.Selection.Active = $false
                $State.Selection.Dragging = $false
            } elseif (-not [string]::IsNullOrEmpty([string]$State.Input.Buffer)) {
                $State.Input = Get-GenAIEditorState -HistoryIndex (@($Context.History).Count)
                $State.Autocomplete = @{ Visible = $false; Candidates = @(); Selected = 0 }
                $State.Status = 'input cleared'
            } else {
                $State.Status = 'type /exit to quit'
            }
        }
        'EditorKey' {
            $newInput = Step-GenAILineEditor -State $State.Input -Vk ([int]$Action.Vk) -Char ($Action.Char) -History @($Context.History) -CommandNames @($Context.CommandNames) -VimEnabled:([bool]$script:genAIVimEnabled)
            if ($newInput.Action -eq 'Submit') {
                $effects.Add(@{ Type = 'SubmitLine'; Text = [string]$newInput.Buffer })
                $State.Input = Get-GenAIEditorState -HistoryIndex (@($Context.History).Count + 1)
            } elseif ($newInput.Action -eq 'ListMatches') {
                Add-GenAITuiLine -State $State -Text ('  ' + (@($newInput.Matches | ForEach-Object { '/' + $_ }) -join '   ')) -Color 'DarkGray'
                $State.Input = Get-GenAIEditorNext -From $newInput
            } else {
                $State.Input = Get-GenAIEditorNext -From $newInput
            }
            # Recompute the live dropdown (slash-command, then @-file path) from the edited buffer.
            $cmdMeta = if ($Context.CommandMeta) { $Context.CommandMeta } else { @{} }
            $State.Autocomplete = Get-GenAITuiCompletionState -Buffer ([string]$State.Input.Buffer) -Cursor ([int]$State.Input.Cursor) -CommandMeta $cmdMeta -Cwd ([string]$Context.Cwd)
            $State.Status = ''
        }
        'EditorInsert' {
            # Insert text at the cursor in ONE step: a paste, or the line break from Shift+Enter.
            $ins = ConvertTo-GenAITuiInsertText -Text ([string]$Action.Text)
            if ($ins.Text.Length -gt 0) {
                $buf = [string]$State.Input.Buffer
                $cur = [Math]::Max(0, [Math]::Min([int]$State.Input.Cursor, $buf.Length))
                $State.Input.UndoBuffer = $buf
                $State.Input.UndoCursor = $cur
                $State.Input.Buffer = $buf.Substring(0, $cur) + $ins.Text + $buf.Substring($cur)
                $State.Input.Cursor = $cur + $ins.Text.Length
                $State.Input.Tabbed = $false
                if ($ins.Truncated) {
                    Add-GenAITuiLine -State $State -Text ('• That paste was cut at {0:N0} characters. Use /attach for a large file.' -f $ins.Text.Length) -Color 'notice-warn'
                }
                $cmdMeta = if ($Context.CommandMeta) { $Context.CommandMeta } else { @{} }
                $State.Autocomplete = Get-GenAITuiCompletionState -Buffer ([string]$State.Input.Buffer) -Cursor ([int]$State.Input.Cursor) -CommandMeta $cmdMeta -Cwd ([string]$Context.Cwd)
                $State.Status = ''
            }
        }
        'CompletionMove' {
            if ($State.Autocomplete -and $State.Autocomplete.Visible) {
                $count = @($State.Autocomplete.Candidates).Count
                if ($count -gt 0) {
                    $sel = [int]$State.Autocomplete.Selected + [int]$Action.Dir
                    if ($sel -lt 0) { $sel = 0 }
                    if ($sel -ge $count) { $sel = $count - 1 }
                    $State.Autocomplete.Selected = $sel
                }
            }
        }
        'CompletionAccept' {
            if ($State.Autocomplete -and $State.Autocomplete.Visible -and @($State.Autocomplete.Candidates).Count -gt 0) {
                $cands = @($State.Autocomplete.Candidates)
                $sel = [int]$State.Autocomplete.Selected
                if ($sel -lt 0) { $sel = 0 }
                if ($sel -ge $cands.Count) { $sel = $cands.Count - 1 }
                if ([string]$State.Autocomplete.Kind -eq 'path') {
                    # Replace just the @token span (TokenStart..cursor) with the candidate's Insert.
                    $ins = [string]$cands[$sel].Insert
                    $ts = [int]$State.Autocomplete.TokenStart
                    $buf = [string]$State.Input.Buffer
                    $cur = [Math]::Min([int]$State.Input.Cursor, $buf.Length)
                    if ($ts -lt 0) { $ts = 0 }
                    $State.Input.Buffer = $buf.Substring(0, $ts) + $ins + $buf.Substring($cur)
                    $State.Input.Cursor = $ts + $ins.Length
                } else {
                    $buf = '/' + [string]$cands[$sel].Name + ' '
                    $State.Input.Buffer = $buf
                    $State.Input.Cursor = $buf.Length
                }
                $State.Input.Tabbed = $false
            }
            # Recompute: a directory accept re-opens the dropdown to drill in; command/file closes it.
            $cmdMeta = if ($Context.CommandMeta) { $Context.CommandMeta } else { @{} }
            $State.Autocomplete = Get-GenAITuiCompletionState -Buffer ([string]$State.Input.Buffer) -Cursor ([int]$State.Input.Cursor) -CommandMeta $cmdMeta -Cwd ([string]$Context.Cwd)
            $State.Status = ''
        }
        'CompletionDismiss' {
            $State.Autocomplete = @{ Visible = $false; Candidates = @(); Selected = 0 }
        }
        'ReverseSearchStart' {
            $h = @($Context.History)
            $idx = if ($h.Count -gt 0) { $h.Count - 1 } else { -1 }
            $match = if ($idx -ge 0) { [string]$h[$idx] } else { '' }
            $State.ReverseSearch = @{ Active = $true; Query = ''; Index = $idx; Match = $match }
            $State.Autocomplete = @{ Visible = $false; Candidates = @(); Selected = 0 }
            $State.Status = ''
        }
        'ReverseSearchType' {
            if ($State.ReverseSearch) {
                $h = @($Context.History)
                $q = [string]$State.ReverseSearch.Query + [string]$Action.Char
                $idx = Get-GenAIReverseSearchMatch -History $h -Query $q -StartIndex ($h.Count - 1) -Direction -1
                $State.ReverseSearch.Query = $q
                $State.ReverseSearch.Index = $idx
                $State.ReverseSearch.Match = if ($idx -ge 0) { [string]$h[$idx] } else { '' }
            }
        }
        'ReverseSearchBackspace' {
            if ($State.ReverseSearch) {
                $q = [string]$State.ReverseSearch.Query
                if ($q.Length -gt 0) { $q = $q.Substring(0, $q.Length - 1) }
                $h = @($Context.History)
                $idx = Get-GenAIReverseSearchMatch -History $h -Query $q -StartIndex ($h.Count - 1) -Direction -1
                $State.ReverseSearch.Query = $q
                $State.ReverseSearch.Index = $idx
                $State.ReverseSearch.Match = if ($idx -ge 0) { [string]$h[$idx] } else { '' }
            }
        }
        'ReverseSearchNext' {
            if ($State.ReverseSearch) {
                $h = @($Context.History)
                $cur = [int]$State.ReverseSearch.Index
                $idx = Get-GenAIReverseSearchMatch -History $h -Query ([string]$State.ReverseSearch.Query) -StartIndex ($cur - 1) -Direction -1
                if ($idx -ge 0) {
                    $State.ReverseSearch.Index = $idx
                    $State.ReverseSearch.Match = [string]$h[$idx]
                }
            }
        }
        'ReverseSearchAccept' {
            if ($State.ReverseSearch) {
                $h = @($Context.History)
                $idx = [int]$State.ReverseSearch.Index
                if ($idx -ge 0 -and $idx -lt $h.Count) {
                    $b = [string]$h[$idx]
                    $State.Input.Buffer = $b
                    $State.Input.Cursor = $b.Length
                }
            }
            $State.ReverseSearch = @{ Active = $false; Query = ''; Index = -1; Match = '' }
        }
        'ReverseSearchCancel' {
            $State.ReverseSearch = @{ Active = $false; Query = ''; Index = -1; Match = '' }
        }
        'SessionPanelFocus' {
            if ($State.SessionPanel -and [bool]$State.SessionPanel.Visible) {
                $State.SidebarMode = 'sessions'
                $State.SessionPanel.Focused = $true
                $items = @($State.SessionPanel.Items)
                $sel = 0
                for ($i = 0; $i -lt $items.Count; $i++) { if ([bool]$items[$i].Active) { $sel = $i; break } }
                $State.SessionPanel.Selected = $sel
            }
        }
        'SessionBlur' {
            if ($State.SessionPanel) { $State.SessionPanel.Focused = $false }
        }
        'ToggleTaskPanel' {
            if ($State.SessionPanel) {
                $State.SessionPanel.Visible = $true
                $State.SessionPanel.Focused = $false
            }
            $State.SidebarMode = 'task'
        }
        'SessionMove' {
            if ($State.SessionPanel -and [bool]$State.SessionPanel.Focused) {
                $n = @($State.SessionPanel.Items).Count
                if ($n -gt 0) {
                    $sel = [int]$State.SessionPanel.Selected + [int]$Action.Dir
                    if ($sel -lt 0) { $sel = 0 }
                    if ($sel -ge $n) { $sel = $n - 1 }
                    $State.SessionPanel.Selected = $sel
                }
            }
        }
        'SessionActivate' {
            if ($State.SessionPanel) {
                $items = @($State.SessionPanel.Items)
                $sel = [int]$State.SessionPanel.Selected
                if ($sel -ge 0 -and $sel -lt $items.Count -and -not [bool]$items[$sel].Active) {
                    $effects.Add(@{ Type = 'SwitchSession'; Name = [string]$items[$sel].Name })
                }
                $State.SessionPanel.Focused = $false
            }
        }
        'TaskPanelFocus' {
            if ($State.TaskPanel -and $State.SessionPanel -and [bool]$State.SessionPanel.Visible -and [string]$State.SidebarMode -eq 'task') {
                $State.TaskPanel.Focused = $true
                $steps = @()
                if ($State.TaskPanel.Task) { $steps = @($State.TaskPanel.Task.Steps) }
                $sel = 0
                $found = $false
                for ($i = 0; $i -lt $steps.Count; $i++) {
                    if ([string]$steps[$i].Status -eq 'active') { $sel = $i; $found = $true; break }
                }
                if (-not $found) {
                    for ($i = 0; $i -lt $steps.Count; $i++) {
                        if ([string]$steps[$i].Status -notin @('done', 'skipped')) { $sel = $i; break }
                    }
                }
                $State.TaskPanel.Selected = $sel
            }
        }
        'TaskPanelBlur' {
            if ($State.TaskPanel) { $State.TaskPanel.Focused = $false }
        }
        'TaskPanelMove' {
            if ($State.TaskPanel -and [bool]$State.TaskPanel.Focused -and $State.TaskPanel.Task) {
                $n = @($State.TaskPanel.Task.Steps).Count
                if ($n -gt 0) {
                    $sel = [int]$State.TaskPanel.Selected + [int]$Action.Dir
                    if ($sel -lt 0) { $sel = 0 }
                    if ($sel -ge $n) { $sel = $n - 1 }
                    $State.TaskPanel.Selected = $sel
                }
            }
        }
        'TaskRunKey' {
            if ($State.TaskPanel) {
                $steps = @()
                if ($State.TaskPanel.Task) { $steps = @($State.TaskPanel.Task.Steps) }
                if ($steps.Count -gt 0) { $effects.Add(@{ Type = 'TaskRun' }) }
                $State.TaskPanel.Focused = $false
            }
        }
        'TaskSkipKey' {
            if ($State.TaskPanel) {
                $steps = @()
                if ($State.TaskPanel.Task) { $steps = @($State.TaskPanel.Task.Steps) }
                $sel = [int]$State.TaskPanel.Selected
                if ($sel -ge 0 -and $sel -lt $steps.Count) {
                    $effects.Add(@{ Type = 'TaskStep'; Verb = 'skip'; Num = [int]$steps[$sel].Num })
                }
                $State.TaskPanel.Focused = $false
            }
        }
        'TaskResetKey' {
            if ($State.TaskPanel) {
                $steps = @()
                if ($State.TaskPanel.Task) { $steps = @($State.TaskPanel.Task.Steps) }
                $sel = [int]$State.TaskPanel.Selected
                if ($sel -ge 0 -and $sel -lt $steps.Count) {
                    $effects.Add(@{ Type = 'TaskStep'; Verb = 'reset'; Num = [int]$steps[$sel].Num })
                }
                $State.TaskPanel.Focused = $false
            }
        }
        'Resize' {
            $State.Width = [int]$Action.Width
            $State.Height = [int]$Action.Height
            $W = Get-GenAITuiContentWidth -State $State
            $viewH = [int](Get-GenAITuiBottomLayout -State $State).ViewH
            & $clampOffset (& $getVis)
        }
    }

    return @{ State = $State; Effects = $effects.ToArray() }
}
