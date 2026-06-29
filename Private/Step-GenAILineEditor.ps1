function Step-GenAILineEditor {
    <#
    .SYNOPSIS
        Pure state-transition for the interactive line editor: applies one keystroke to the line state.
    .DESCRIPTION
        The testable core shared by the TUI input row. Given the current editor state, a key
        (virtual-key code plus character), the session input history, and the registered command
        names, it returns the NEXT state plus an Action ('Continue', 'Submit', or 'ListMatches')
        and, for 'ListMatches', the sorted candidate Matches. No console I/O - the caller renders
        the returned state.

        Handled keys: printable chars (insert at cursor), Backspace/Delete, Left/Right, Home/End,
        Up/Down (input-history recall), Enter (Submit), Esc (clear line), Tab (slash-command
        completion, reusing Get-GenAICommonPrefix; a second consecutive ambiguous Tab lists matches).
    .PARAMETER State
        Hashtable with keys Buffer (string), Cursor (int, 0..Buffer.Length), HistoryIndex (int), Tabbed (bool).
    .PARAMETER Vk
        Virtual key code of the pressed key.
    .PARAMETER Char
        The key's character (used only for printable input).
    .PARAMETER History
        The session input history (oldest first). HistoryIndex == History.Count means "the new line".
    .PARAMETER CommandNames
        Registered slash-command names (without leading '/'), used for Tab completion.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: does not mutate the input State.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$State,
        [int]$Vk,
        $Char,
        [string[]]$History = @(),
        [string[]]$CommandNames = @(),
        [switch]$VimEnabled
    )

    # Work on copies so the function never mutates the caller's state.
    $buffer    = [string]$State.Buffer
    $cursor    = [int]$State.Cursor
    $histIdx   = [int]$State.HistoryIndex
    $tabbed    = [bool]$State.Tabbed
    $action    = 'Continue'
    $matchList = @()

    # In vim Normal/Visual mode, the modal reducer owns the keystroke entirely.
    $vimMode = if ([string]$State.VimMode) { [string]$State.VimMode } else { 'Insert' }
    if ($VimEnabled -and ($vimMode -eq 'Normal' -or $vimMode -eq 'Visual')) {
        return Step-GenAIVimNormal -State $State -Vk $Vk -Char $Char -History $History
    }

    switch ($Vk) {
        13 { $action = 'Submit' }                                                   # Enter

        27 {                                                                        # Esc
            if ($VimEnabled) {
                $vimMode = 'Normal'
                if ($cursor -gt 0) { $cursor-- }
            } else {
                $buffer = ''; $cursor = 0; $histIdx = $History.Count; $tabbed = $false
            }
        }

        8 {                                                                         # Backspace
            if ($cursor -gt 0) {
                $buffer = $buffer.Substring(0, $cursor - 1) + $buffer.Substring($cursor)
                $cursor--
            }
            $tabbed = $false
        }

        46 {                                                                        # Delete
            if ($cursor -lt $buffer.Length) {
                $buffer = $buffer.Substring(0, $cursor) + $buffer.Substring($cursor + 1)
            }
            $tabbed = $false
        }

        37 { if ($cursor -gt 0) { $cursor-- }; $tabbed = $false }                    # Left
        39 { if ($cursor -lt $buffer.Length) { $cursor++ }; $tabbed = $false }       # Right
        36 { $cursor = 0; $tabbed = $false }                                         # Home
        35 { $cursor = $buffer.Length; $tabbed = $false }                            # End

        38 {                                                                        # Up -> older
            if ($History.Count -gt 0 -and $histIdx -gt 0) {
                $histIdx--
                $buffer = [string]$History[$histIdx]
                $cursor = $buffer.Length
            }
            $tabbed = $false
        }

        40 {                                                                        # Down -> newer
            if ($histIdx -lt $History.Count) {
                $histIdx++
                if ($histIdx -ge $History.Count) {
                    $histIdx = $History.Count
                    $buffer = ''
                    $cursor = 0
                } else {
                    $buffer = [string]$History[$histIdx]
                    $cursor = $buffer.Length
                }
            }
            $tabbed = $false
        }

        9 {                                                                         # Tab -> /command completion
            $m = [regex]::Match($buffer, '^/(\S*)$')
            if ($m.Success) {
                $partial = $m.Groups[1].Value
                $pl      = $partial.ToLower()
                $names   = @($CommandNames) + @('help', 'exit', 'quit')
                $names   = @($names | Sort-Object -Unique)
                $hits    = @($names | Where-Object { $_.ToLower().StartsWith($pl) })

                if ($hits.Count -eq 1) {
                    $buffer = '/' + $hits[0] + ' '
                    $cursor = $buffer.Length
                    $tabbed = $false
                }
                elseif ($hits.Count -gt 1) {
                    $common = Get-GenAICommonPrefix $hits
                    if ($common.Length -gt $partial.Length) {
                        $buffer = '/' + $common
                        $cursor = $buffer.Length
                        $tabbed = $false
                    }
                    elseif (-not $tabbed) {
                        $tabbed = $true          # first ambiguous Tab arms the list
                    }
                    else {
                        $action    = 'ListMatches'
                        $matchList = @($hits | Sort-Object)
                        $tabbed    = $false
                    }
                }
                # zero hits: leave the line unchanged
            }
        }

        default {                                                                   # printable character
            $c = [string]$Char
            if ($c.Length -ge 1) {
                $code = [int][char]$c[0]
                if ($code -ge 32 -and $code -ne 127) {
                    $buffer = $buffer.Substring(0, $cursor) + $c[0] + $buffer.Substring($cursor)
                    $cursor++
                    $tabbed = $false
                }
            }
        }
    }

    return @{
        Buffer       = $buffer
        Cursor       = $cursor
        HistoryIndex = $histIdx
        Tabbed       = $tabbed
        Action       = $action
        Matches      = $matchList
        VimMode      = $vimMode
        PendingOp    = [string]$State.PendingOp
        Pending      = [string]$State.Pending
        Count        = [int]$State.Count
        VisualAnchor = $(if ($null -ne $State.VisualAnchor) { [int]$State.VisualAnchor } else { -1 })
        Register     = [string]$State.Register
        UndoBuffer   = $State.UndoBuffer
        UndoCursor   = [int]$State.UndoCursor
    }
}
