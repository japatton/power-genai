function Read-GenAILine {
    <#
    .SYNOPSIS
        Reads one logical input with a single-line editor: history recall, cursor movement, Tab-completion, multi-line.
    .DESCRIPTION
        Used instead of Read-Host so keystrokes (Tab, arrows) can be intercepted. Reads one key at a
        time via $Host.UI.RawUI.ReadKey and applies it through the pure Step-GenAILineEditor reducer,
        then re-renders the line with the console cursor. Supports: printable insert at the cursor,
        Backspace/Delete, Left/Right/Home/End, Up/Down to recall previous inputs from -History, Esc to
        clear the line, and Tab to complete the "/<partial>" slash-command token (a second consecutive
        Tab at an ambiguous prefix lists the matches). Falls back to Read-Host where raw key reads
        aren't supported (ISE, VS Code, redirected input) or if a key read throws.

        Multi-line: a physical line ending in a backslash continues onto the next (the backslash is
        stripped and lines are joined with a newline; a "..." continuation prompt is shown), via the
        pure Resolve-GenAILineContinuation helper.

        Limitations: each physical line is a single visual line (no soft-wrap for input wider than the
        window); the input history is session-only and owned by the caller via -History.
    .PARAMETER Prompt
        The prompt string shown before input (default ">").
    .PARAMETER History
        Session input history (oldest first) for Up/Down recall. The caller appends submitted lines.
    .EXAMPLE
        $line = Read-GenAILine -Prompt ">" -History $script:genAIInputHistory
    .NOTES
        PowerShell 7.6+. Private (not exported). Needs a real console host for the editor;
        the editing logic itself lives in the testable Step-GenAILineEditor reducer.
    #>
    param(
        [string]$Prompt = ">",
        [string[]]$History = @()
    )

    $useRaw = $true
    try {
        if ($Host.Name -match 'ISE|Visual Studio Code') { $useRaw = $false }
        elseif (-not $Host.UI.RawUI) { $useRaw = $false }
    } catch { $useRaw = $false }

    $accumulated = ''
    $curPrompt = $Prompt

    while ($true) {
        $physical = ''

        if (-not $useRaw) {
            $physical = Read-Host -Prompt $curPrompt
        } else {
            try {
                $names = @($script:GenAISlashCommands.Keys)
                $width = if ($Host.UI.RawUI.BufferSize.Width -gt 0) { $Host.UI.RawUI.BufferSize.Width } else { 80 }

                Write-Host ("{0} " -f $curPrompt) -NoNewline
                $start   = $Host.UI.RawUI.CursorPosition
                $prevLen = 0
                $state   = Get-GenAIEditorState -HistoryIndex (@($History).Count)

                while ($true) {
                    $key   = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
                    $state = Step-GenAILineEditor -State $state -Vk $key.VirtualKeyCode -Char $key.Character -History $History -CommandNames $names -VimEnabled:([bool]$script:genAIVimEnabled)

                    if ($state.Action -eq 'Submit') {
                        $endX = $start.X + $state.Buffer.Length
                        if ($endX -gt ($width - 1)) { $endX = $width - 1 }
                        $Host.UI.RawUI.CursorPosition = New-Object System.Management.Automation.Host.Coordinates ($endX, $start.Y)
                        Write-Host ''
                        $physical = $state.Buffer
                        break
                    }

                    if ($state.Action -eq 'ListMatches') {
                        Write-Host ''
                        Write-Host ('  ' + (($state.Matches | ForEach-Object { '/' + $_ }) -join '   ')) -ForegroundColor DarkGray
                        Write-Host ("{0} " -f $curPrompt) -NoNewline
                        $start   = $Host.UI.RawUI.CursorPosition
                        $prevLen = 0
                    }

                    # --- Re-render the current line, then park the cursor ---
                    $Host.UI.RawUI.CursorPosition = $start
                    $pad = ''
                    if ($prevLen -gt $state.Buffer.Length) { $pad = ' ' * ($prevLen - $state.Buffer.Length) }
                    Write-Host ($state.Buffer + $pad) -NoNewline
                    $prevLen = $state.Buffer.Length

                    $targetX = $start.X + $state.Cursor
                    if ($targetX -gt ($width - 1)) { $targetX = $width - 1 }
                    if ($targetX -lt 0) { $targetX = 0 }
                    $Host.UI.RawUI.CursorPosition = New-Object System.Management.Automation.Host.Coordinates ($targetX, $start.Y)
                }
            } catch {
                # Raw key reading / cursor control failed for this host - degrade to a normal prompt.
                Write-Host ''
                $physical = Read-Host -Prompt $curPrompt
            }
        }

        $cont = Resolve-GenAILineContinuation -Line $physical
        if ($cont.Continues) {
            $accumulated += ($cont.Text + "`n")
            $curPrompt = '...'
            continue
        }
        return ($accumulated + $cont.Text)
    }
}
