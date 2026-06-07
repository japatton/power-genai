function Read-GenAILine {
    <#
    .SYNOPSIS
        Reads one line of input with Tab-completion for slash commands.
    .DESCRIPTION
        A minimal console line editor used instead of Read-Host so Tab can be intercepted (Read-Host
        never exposes keystrokes). Reads one key at a time via $Host.UI.RawUI.ReadKey. Tab completes
        the "/<partial>" token against the registered commands; a second Tab at an ambiguous prefix
        lists the matches. Handles printable characters, Backspace, Enter, and Esc (clear line).
        Falls back to Read-Host where raw key reads aren't supported (ISE, VS Code, redirected input)
        or if a key read throws. v1 has no history or in-line cursor movement — the cursor stays at end.
    .PARAMETER Prompt
        The prompt string shown before input (default ">").
    .EXAMPLE
        $line = Read-GenAILine -Prompt ">"
    .NOTES
        Windows PowerShell 5.1. Private (not exported). Needs a real console host for completion.
    #>
    param([string]$Prompt = ">")

    $useRaw = $true
    try {
        if ($Host.Name -match 'ISE|Visual Studio Code') { $useRaw = $false }
        elseif (-not $Host.UI.RawUI) { $useRaw = $false }
    } catch { $useRaw = $false }

    if (-not $useRaw) { return (Read-Host -Prompt $Prompt) }

    # Erase $oldText from the screen (cursor is at its end) and write $newText in its place.
    $eraseAndWrite = {
        param($oldText, $newText)
        $n = $oldText.Length
        if ($n -gt 0) { Write-Host (("`b" * $n) + (' ' * $n) + ("`b" * $n)) -NoNewline }
        Write-Host $newText -NoNewline
    }

    try {
        Write-Host ("{0} " -f $Prompt) -NoNewline
        $buffer     = ''
        $tabbedOnce = $false   # a second consecutive Tab at an ambiguous prefix lists matches

        while ($true) {
            $key = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
            $vk  = $key.VirtualKeyCode
            $ch  = $key.Character

            switch ($vk) {
                13 {   # Enter
                    Write-Host ''
                    return $buffer
                }
                8 {    # Backspace
                    if ($buffer.Length -gt 0) {
                        $buffer = $buffer.Substring(0, $buffer.Length - 1)
                        Write-Host "`b `b" -NoNewline
                    }
                    $tabbedOnce = $false
                }
                27 {   # Escape clears the current line
                    & $eraseAndWrite $buffer ''
                    $buffer = ''
                    $tabbedOnce = $false
                }
                9 {    # Tab → complete the slash-command token (only when typing "/<partial>")
                    $m = [regex]::Match($buffer, '^/(\S*)$')
                    if ($m.Success) {
                        $partial = $m.Groups[1].Value
                        $pl      = $partial.ToLower()
                        $names   = @($script:GenAISlashCommands.Keys) + @('help', 'exit', 'quit')
                        $names   = @($names | Sort-Object -Unique)
                        $hits    = @($names | Where-Object { $_.ToLower().StartsWith($pl) })

                        if ($hits.Count -eq 1) {
                            $new = '/' + $hits[0] + ' '
                            & $eraseAndWrite $buffer $new
                            $buffer = $new
                            $tabbedOnce = $false
                        }
                        elseif ($hits.Count -gt 1) {
                            # Longest common prefix (case-insensitive), preserving first hit's case.
                            $common = $hits[0]
                            foreach ($h in $hits) {
                                $max = [Math]::Min($common.Length, $h.Length)
                                $i = 0
                                while ($i -lt $max -and [char]::ToLower($common[$i]) -eq [char]::ToLower($h[$i])) { $i++ }
                                $common = $common.Substring(0, $i)
                            }
                            if ($common.Length -gt $partial.Length) {
                                $new = '/' + $common
                                & $eraseAndWrite $buffer $new
                                $buffer = $new
                                $tabbedOnce = $false
                            }
                            elseif (-not $tabbedOnce) {
                                $tabbedOnce = $true   # press Tab again to list the matches
                            }
                            else {
                                Write-Host ''
                                Write-Host ('  ' + (($hits | Sort-Object | ForEach-Object { '/' + $_ }) -join '   ')) -ForegroundColor DarkGray
                                Write-Host ("{0} " -f $Prompt) -NoNewline
                                Write-Host $buffer -NoNewline
                                $tabbedOnce = $false
                            }
                        }
                    }
                }
                default {
                    # Printable character (skip control chars and DEL; allow unicode >= 128).
                    if ($ch -and [int]$ch -ge 32 -and [int]$ch -ne 127) {
                        $buffer += $ch
                        Write-Host $ch -NoNewline
                        $tabbedOnce = $false
                    }
                }
            }
        }
    } catch {
        # Raw key reading failed for this host — degrade to a normal prompt.
        Write-Host ''
        return (Read-Host -Prompt $Prompt)
    }
}
