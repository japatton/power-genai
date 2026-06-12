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
    $W = [Math]::Max(20, [int]$State.Width)
    $viewH = [Math]::Max(8, [int]$State.Height) - 5

    $getVis = { @(ConvertTo-GenAITuiVisualLine -Lines $State.Lines -Width $W) }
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
                $State.Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = @($Context.History).Count; Tabbed = $false }
                $State.Status = 'input cleared'
            } else {
                $State.Status = 'type /exit to quit'
            }
        }
        'EditorKey' {
            $newInput = Step-GenAILineEditor -State $State.Input -Vk ([int]$Action.Vk) -Char ($Action.Char) -History @($Context.History) -CommandNames @($Context.CommandNames)
            if ($newInput.Action -eq 'Submit') {
                $effects.Add(@{ Type = 'SubmitLine'; Text = [string]$newInput.Buffer })
                $State.Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = @($Context.History).Count + 1; Tabbed = $false }
            } elseif ($newInput.Action -eq 'ListMatches') {
                Add-GenAITuiLine -State $State -Text ('  ' + (@($newInput.Matches | ForEach-Object { '/' + $_ }) -join '   ')) -Color 'DarkGray'
                $State.Input = @{ Buffer = $newInput.Buffer; Cursor = $newInput.Cursor; HistoryIndex = $newInput.HistoryIndex; Tabbed = $newInput.Tabbed }
            } else {
                $State.Input = @{ Buffer = $newInput.Buffer; Cursor = $newInput.Cursor; HistoryIndex = $newInput.HistoryIndex; Tabbed = $newInput.Tabbed }
            }
            $State.Status = ''
        }
        'Resize' {
            $State.Width = [int]$Action.Width
            $State.Height = [int]$Action.Height
            $W = [Math]::Max(20, [int]$State.Width)
            $viewH = [Math]::Max(8, [int]$State.Height) - 5
            & $clampOffset (& $getVis)
        }
    }

    return @{ State = $State; Effects = $effects.ToArray() }
}
