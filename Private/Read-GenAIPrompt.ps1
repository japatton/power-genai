function Read-GenAIPrompt {
    <#
    .SYNOPSIS
        Prompts the human for one line of input - Read-Host when the TUI is not active, an inline prompt in the TUI.
    .DESCRIPTION
        The mode-aware replacement for Read-Host in interactive commands (e.g. /buildfeature's
        function-name and confirm-gate prompts). When the TUI is not live (e.g. under tests), this
        delegates to Read-Host unchanged. TUI mode repurposes the pinned input row: the
        prompt text becomes the row label, a nested event loop accepts editor keys only
        (history recall and Tab completion are inert; scroll/selection ignored), and Enter
        returns the typed text. The previous input state and label are restored afterward and
        the main loop is asked for a full repaint. The answer is always HUMAN-typed input.
    .PARAMETER Prompt
        The prompt text (rendered as 'text: ' in the TUI row; passed to Read-Host when the TUI is not active).
    .EXAMPLE
        $name = Read-GenAIPrompt -Prompt 'Enter a function name (e.g., Invoke-ServerPing)'
    .NOTES
        PowerShell 7.6+. Private (not exported). The nested TUI loop is thin CI-untested glue
        over the tested reducer/composer pipeline.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Prompt)

    if (-not $script:genAITuiActive -or -not $script:genAITuiState) {
        return Read-Host -Prompt $Prompt
    }

    $state = $script:genAITuiState
    if ($script:genAITuiSpinnerJob) {
        Stop-GenAISpinner -Job $script:genAITuiSpinnerJob -Row (Get-GenAITuiStatusRow -State $state) -Col 3 -Len ([Math]::Max(11, [Math]::Min(34, [int]$state.Width - 4)))
        $script:genAITuiSpinnerJob = $null
    }
    $savedInput = $state.Input
    $savedPrompt = $state.InputPrompt
    # A modal prompt owns the input surface: drop any carry-over selection so Ctrl+C
    # means 'clear prompt input' here (the nested loop does not execute Copy effects).
    $state.Selection = @{ Active = $false; Dragging = $false; Anchor = @{ Line = 0; Char = 0 }; Focus = @{ Line = 0; Char = 0 } }
    $state.InputPrompt = $Prompt + ': '
    $state.Input = Get-GenAIEditorState -HistoryIndex 0
    $ctx = @{ History = @(); CommandNames = @() }

    $prev = @()
    $dirty = $true
    try {
        while ($true) {
            if ($dirty) {
                $prev = Invoke-GenAITuiRender -PreviousRows $prev -Frame (Get-GenAITuiFrame -State $state)
                $dirty = $false
            }
            $ev = Read-GenAITuiEvent -TimeoutMs 100
            if ($null -eq $ev) { continue }
            $action = Convert-GenAITuiEvent -RawEvent $ev -State $state
            if ($action.Type -notin @('EditorKey', 'CopyOrClear', 'Resize')) { continue }
            $r = Update-GenAITuiState -State $state -Action $action -Context $ctx
            $dirty = $true
            foreach ($fx in @($r.Effects)) {
                if ($fx.Type -eq 'SubmitLine') {
                    return [string]$fx.Text
                }
            }
        }
    } finally {
        $state.Input = $savedInput
        $state.InputPrompt = $savedPrompt
        $script:genAITuiForceRepaint = $true
    }
}
