BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIStreamPartialLine' {
    It 'shows the unfinished text of a paragraph' {
        InModuleScope PowerGenAI {
            $p = Get-GenAIStreamPartialLine -State @{ Buf = 'The answer is'; InCode = $false; Table = $null }
            $p.Text | Should -Be 'The answer is'
            $p.Color | Should -Be 'text'
            (@($p.Segments) | ForEach-Object { $_.Text }) -join '' | Should -Be 'The answer is'
        }
    }
    It 'colours an unfinished line inside a code block as code, unparsed' {
        InModuleScope PowerGenAI {
            $p = Get-GenAIStreamPartialLine -State @{ Buf = 'Get-Item **x'; InCode = $true; Table = $null }
            $p.Color | Should -Be 'code'
            @($p.Segments).Count | Should -Be 1
        }
    }
    It 'shows a pipe inside a code block (it is not a table there)' {
        InModuleScope PowerGenAI {
            (Get-GenAIStreamPartialLine -State @{ Buf = 'Get-Process | Sort-Object'; InCode = $true; Table = $null }).Text | Should -Be 'Get-Process | Sort-Object'
        }
    }
    It 'shows nothing for <Why>' -ForEach @(
        @{ Why = 'an empty buffer'; State = @{ Buf = ''; InCode = $false; Table = $null } }
        @{ Why = 'whitespace only'; State = @{ Buf = "   `r"; InCode = $false; Table = $null } }
        @{ Why = 'no state at all'; State = $null }
        @{ Why = 'text that could be a table row'; State = @{ Buf = '| name | val'; InCode = $false; Table = $null } }
        @{ Why = 'text that could be a table delimiter'; State = @{ Buf = '|---|--'; InCode = $false; Table = $null } }
        @{ Why = 'the start of a code fence'; State = @{ Buf = ([string]([char]96) * 3 + 'power'); InCode = $false; Table = $null } }
        @{ Why = 'a closing fence being typed'; State = @{ Buf = ([string]([char]96) * 2); InCode = $true; Table = $null } }
    ) {
        InModuleScope PowerGenAI -Parameters @{ State = $State } {
            param($State)
            $null -eq (Get-GenAIStreamPartialLine -State $State) | Should -BeTrue
        }
    }
    It 'shows nothing while a table is being buffered, whatever the text' {
        InModuleScope PowerGenAI {
            $tbl = [System.Collections.Generic.List[string]]::new(); $tbl.Add('| a | b |')
            $null -eq (Get-GenAIStreamPartialLine -State @{ Buf = 'plain words'; InCode = $false; Table = $tbl }) | Should -BeTrue
        }
    }
    It 'does not advance or alter the reducer state' {
        InModuleScope PowerGenAI {
            $s = @{ Buf = '# Head'; InCode = $false; Table = $null }
            [void](Get-GenAIStreamPartialLine -State $s)
            $s.Buf | Should -Be '# Head'
            $s.InCode | Should -BeFalse
        }
    }
    It 'the finished line the reducer emits matches what was shown provisionally' {
        InModuleScope PowerGenAI {
            $r = ConvertTo-GenAIStreamLine -State $null -Text 'Use **bold** and `code` here'
            @($r.Lines).Count | Should -Be 0
            $partial = Get-GenAIStreamPartialLine -State $r.State
            $done = ConvertTo-GenAIStreamLine -State $r.State -Text "`n"
            $partial.Text | Should -Be $done.Lines[0].Text
            $partial.Color | Should -Be $done.Lines[0].Color
            ($partial.Segments | ConvertTo-Json -Depth 4) | Should -Be ($done.Lines[0].Segments | ConvertTo-Json -Depth 4)
        }
    }
}

Describe 'Set-GenAITuiTailLine' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:S = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                LinesVersion = 0; VisCache = $null; ScrollOffset = 0; NewWhileScrolled = 0; Width = 20
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{ Line = 0; Char = 0 }; Focus = @{ Line = 0; Char = 0 } }
            }
            Add-GenAITuiLine -State $script:S -Text 'first line' -Color 'text'
            Add-GenAITuiLine -State $script:S -Text 'second' -Color 'text'
            $script:W = Get-GenAITuiContentWidth -State $script:S
            [void](Get-GenAITuiVisualLines -State $script:S -Width $script:W)      # cache in sync
        }
    }
    It 'replaces only the last line and returns the new line object' {
        InModuleScope PowerGenAI {
            $line = Set-GenAITuiTailLine -State $script:S -Text 'second, and growing' -Color 'text'
            $script:S.Lines.Count | Should -Be 2
            $script:S.Lines[0].Text | Should -Be 'first line'
            $script:S.Lines[1].Text | Should -Be 'second, and growing'
            [object]::ReferenceEquals($line, $script:S.Lines[1]) | Should -BeTrue
        }
    }
    It 'keeps the wrap cache in sync, and equal to a fresh wrap, as the line grows past the width' {
        InModuleScope PowerGenAI {
            foreach ($t in @('second line', 'second line that now wraps onto another row', 'second line that now wraps onto another row and then a third one too', 'short')) {
                [void](Set-GenAITuiTailLine -State $script:S -Text $t -Color 'text')
                [int]$script:S.VisCache.Version | Should -Be ([int]$script:S.LinesVersion) -Because 'an in-sync cache is maintained, not dropped'
                $cached = @(Get-GenAITuiVisualLines -State $script:S -Width $script:W)
                $fresh = @(ConvertTo-GenAITuiVisualLine -Lines $script:S.Lines -Width $script:W)
                ($cached | ConvertTo-Json -Depth 6) | Should -Be ($fresh | ConvertTo-Json -Depth 6)
            }
        }
    }
    It 'leaves a stale cache alone for the next read to rebuild' {
        InModuleScope PowerGenAI {
            $script:S.LinesVersion = [int]$script:S.LinesVersion + 5          # cache now out of date
            [void](Set-GenAITuiTailLine -State $script:S -Text 'changed' -Color 'text')
            [int]$script:S.VisCache.Version | Should -Not -Be ([int]$script:S.LinesVersion)
            $cached = @(Get-GenAITuiVisualLines -State $script:S -Width $script:W)
            $fresh = @(ConvertTo-GenAITuiVisualLine -Lines $script:S.Lines -Width $script:W)
            ($cached | ConvertTo-Json -Depth 6) | Should -Be ($fresh | ConvertTo-Json -Depth 6)
        }
    }
    It 'while scrolled up, moves the offset by the change in wrapped rows and adds no "new line"' {
        InModuleScope PowerGenAI {
            $script:S.ScrollOffset = 3
            $before = @(Get-GenAITuiVisualRowsForLine -Line $script:S.Lines[1] -LineIndex 1 -Width $script:W).Count
            [void](Set-GenAITuiTailLine -State $script:S -Text ('word ' * 20).Trim() -Color 'text')
            $after = @(Get-GenAITuiVisualRowsForLine -Line $script:S.Lines[1] -LineIndex 1 -Width $script:W).Count
            $after | Should -BeGreaterThan $before
            $script:S.ScrollOffset | Should -Be (3 + $after - $before)
            $script:S.NewWhileScrolled | Should -Be 0
        }
    }
    It 'does not move the offset when the user is at the bottom' {
        InModuleScope PowerGenAI {
            [void](Set-GenAITuiTailLine -State $script:S -Text ('word ' * 20).Trim() -Color 'text')
            $script:S.ScrollOffset | Should -Be 0
        }
    }
    It '-Remove deletes the last line, fixes the cache, and returns nothing' {
        InModuleScope PowerGenAI {
            $r = Set-GenAITuiTailLine -State $script:S -Remove
            $null -eq $r | Should -BeTrue
            $script:S.Lines.Count | Should -Be 1
            [int]$script:S.VisCache.Version | Should -Be ([int]$script:S.LinesVersion)
            # One row left: flatten both sides first, or a one-element pipeline serializes as a bare
            # object on one side and an array on the other.
            $cached = @(Get-GenAITuiVisualLines -State $script:S -Width $script:W | ForEach-Object { $_ })
            $fresh = @(ConvertTo-GenAITuiVisualLine -Lines $script:S.Lines -Width $script:W | ForEach-Object { $_ })
            $cached.Count | Should -Be 1
            (ConvertTo-Json -InputObject $cached -Depth 6) | Should -Be (ConvertTo-Json -InputObject $fresh -Depth 6)
        }
    }
    It '-Remove clears a selection that reaches into the removed line, and keeps one that does not' {
        InModuleScope PowerGenAI {
            $script:S.Selection = @{ Active = $true; Dragging = $false; Anchor = @{ Line = 0; Char = 0 }; Focus = @{ Line = 0; Char = 3 } }
            [void](Set-GenAITuiTailLine -State $script:S -Text 'x' -Color 'text')
            $script:S.Selection.Active | Should -BeTrue
            $script:S.Selection.Focus = @{ Line = 1; Char = 1 }
            [void](Set-GenAITuiTailLine -State $script:S -Remove)
            $script:S.Selection.Active | Should -BeFalse
        }
    }
    It 'is a no-op on an empty buffer' {
        InModuleScope PowerGenAI {
            $e = @{ Lines = [System.Collections.Generic.List[hashtable]]::new(); LinesVersion = 0; VisCache = $null; ScrollOffset = 0; Width = 20 }
            $null -eq (Set-GenAITuiTailLine -State $e -Text 'x') | Should -BeTrue
            $null -eq (Set-GenAITuiTailLine -State $e -Remove) | Should -BeTrue
            $e.LinesVersion | Should -Be 0
        }
    }
}

Describe 'Update-GenAITuiStreamTail' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:S = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                LinesVersion = 0; VisCache = $null; ScrollOffset = 0; NewWhileScrolled = 0; Width = 60
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{ Line = 0; Char = 0 }; Focus = @{ Line = 0; Char = 0 } }
            }
            Add-GenAITuiLine -State $script:S -Text '> question' -Color 'text'
            $script:Dot = [string][char]0x25CF + ' '
        }
    }
    It 'a growing line occupies ONE buffer line, then is replaced by the finished one' {
        InModuleScope PowerGenAI {
            $armed = $true
            foreach ($t in @('The', 'The answer', 'The answer is 4')) {
                $armed = Update-GenAITuiStreamTail -State $script:S -Line @{ Text = $t; Color = 'text' } -BulletArmed $armed
                $script:S.Lines.Count | Should -Be 2
                $script:S.Lines[1].Text | Should -Be ($script:Dot + $t)
            }
            $armed | Should -BeFalse -Because 'the provisional line took the bullet'
            $armed = Update-GenAITuiStreamTail -State $script:S -Line @{ Text = 'The answer is 42.'; Color = 'text' } -BulletArmed $armed -Final
            $script:S.Lines.Count | Should -Be 2
            $script:S.Lines[1].Text | Should -Be ($script:Dot + 'The answer is 42.')
            $null -eq $script:S.StreamTail | Should -BeTrue
        }
    }
    It 'only the first line of a reply gets the bullet' {
        InModuleScope PowerGenAI {
            $armed = Update-GenAITuiStreamTail -State $script:S -Line @{ Text = 'one'; Color = 'text' } -BulletArmed $true -Final
            $armed = Update-GenAITuiStreamTail -State $script:S -Line @{ Text = 'tw'; Color = 'text' } -BulletArmed $armed
            $armed = Update-GenAITuiStreamTail -State $script:S -Line @{ Text = 'two'; Color = 'text' } -BulletArmed $armed -Final
            @($script:S.Lines | ForEach-Object { $_.Text }) | Should -Be @('> question', ($script:Dot + 'one'), 'two')
        }
    }
    It 'prefixes the bullet onto segments as its own heading-coloured segment' {
        InModuleScope PowerGenAI {
            [void](Update-GenAITuiStreamTail -State $script:S -Line @{ Text = 'hi'; Color = 'text'; Segments = @(@{ Text = 'hi'; Color = 'text' }) } -BulletArmed $true)
            $segs = @($script:S.Lines[1].Segments)
            $segs.Count | Should -Be 2
            $segs[0].Text | Should -Be $script:Dot
            $segs[0].Color | Should -Be 'heading'
        }
    }
    It 'a finished line with nothing provisional is a plain append (the pre-existing behaviour)' {
        InModuleScope PowerGenAI {
            $armed = Update-GenAITuiStreamTail -State $script:S -Line @{ Text = 'whole line'; Color = 'bold' } -BulletArmed $false -Final
            $armed | Should -BeFalse
            $script:S.Lines.Count | Should -Be 2
            $script:S.Lines[1].Text | Should -Be 'whole line'
            $script:S.Lines[1].Color | Should -Be 'bold'
        }
    }
    It 'takes a provisional line down when the text turns out to be a table row, and hands the bullet back' {
        InModuleScope PowerGenAI {
            $armed = Update-GenAITuiStreamTail -State $script:S -Line @{ Text = 'name'; Color = 'text' } -BulletArmed $true
            $armed | Should -BeFalse
            $armed = Update-GenAITuiStreamTail -State $script:S -Line $null -BulletArmed $armed
            $armed | Should -BeTrue -Because 'the bullet was on the line that was just removed'
            $script:S.Lines.Count | Should -Be 1
            $armed = Update-GenAITuiStreamTail -State $script:S -Line @{ Text = 'table top border'; Color = 'text' } -BulletArmed $armed -Final
            $script:S.Lines[1].Text | Should -Be ($script:Dot + 'table top border')
        }
    }
    It 'a $null line with nothing provisional changes nothing' {
        InModuleScope PowerGenAI {
            Update-GenAITuiStreamTail -State $script:S -Line $null -BulletArmed $true | Should -BeTrue
            $script:S.Lines.Count | Should -Be 1
        }
    }
    It 'never replaces a line somebody else appended after the provisional one' {
        InModuleScope PowerGenAI {
            $armed = Update-GenAITuiStreamTail -State $script:S -Line @{ Text = 'partial'; Color = 'text' } -BulletArmed $false
            Add-GenAITuiLine -State $script:S -Text 'a notice from elsewhere' -Color 'notice-dim'
            $armed = Update-GenAITuiStreamTail -State $script:S -Line @{ Text = 'partial and more'; Color = 'text' } -BulletArmed $armed -Final
            @($script:S.Lines | ForEach-Object { $_.Text }) | Should -Be @('> question', 'partial', 'a notice from elsewhere', 'partial and more')
        }
    }
    It 'does not remove somebody else''s line either' {
        InModuleScope PowerGenAI {
            [void](Update-GenAITuiStreamTail -State $script:S -Line @{ Text = 'partial'; Color = 'text' } -BulletArmed $false)
            Add-GenAITuiLine -State $script:S -Text 'a notice from elsewhere' -Color 'notice-dim'
            [void](Update-GenAITuiStreamTail -State $script:S -Line $null -BulletArmed $false)
            $script:S.Lines.Count | Should -Be 3
        }
    }
}

Describe 'Invoke-GenAIChatTurn -OnPartial' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:genAIChatHistory = @()
            $script:genAIActiveModel = 'test-model'
            $script:genAIStreamEnabled = $true
            $script:genAIShowTokens = $false
            $script:genAIProjectContext = $null
            $script:genAIActiveRole = $null
            $script:genAIPendingAttachment = $null
            $script:genAITuiState = $null
            $script:genAITuiActive = $false
            $script:genAIProvider = $null
            $script:genAIStreamInterrupted = $false
        }
    }
    It 'reports the unfinished line after each chunk, and the finished line through -OnLine' {
        InModuleScope PowerGenAI {
            Mock Update-GenAIRecallBlock { }
            Mock Invoke-GenAIStreamCall {
                & $OnChunk 'Hel'; & $OnChunk 'lo wor'; & $OnChunk "ld`nSec"; & $OnChunk 'ond'
                "Hello world`nSecond"
            }
            $script:ev = [System.Collections.Generic.List[string]]::new()
            $r = Invoke-GenAIChatTurn -UserInput 'hi' -OnLine { param($Text, $Color) $script:ev.Add("LINE:$Text") } -OnPartial {
                param($Line) $script:ev.Add($(if ($null -eq $Line) { 'PART:<none>' } else { "PART:$($Line.Text)" }))
            }
            $r | Should -Be "Hello world`nSecond"
            @($script:ev) | Should -Be @('PART:Hel', 'PART:Hello wor', 'LINE:Hello world', 'PART:Sec', 'PART:Second', 'LINE:Second')
        }
    }
    It 'reports <none> once a line is complete and nothing new has started' {
        InModuleScope PowerGenAI {
            Mock Update-GenAIRecallBlock { }
            Mock Invoke-GenAIStreamCall { & $OnChunk 'abc'; & $OnChunk "`n"; 'abc' }
            $script:ev = [System.Collections.Generic.List[string]]::new()
            [void](Invoke-GenAIChatTurn -UserInput 'hi' -OnLine { param($Text, $Color) $script:ev.Add("LINE:$Text") } -OnPartial {
                param($Line) $script:ev.Add($(if ($null -eq $Line) { 'PART:<none>' } else { "PART:$($Line.Text)" }))
            })
            @($script:ev) | Should -Be @('PART:abc', 'LINE:abc', 'PART:<none>')
        }
    }
    It 'never shows a table row provisionally' {
        InModuleScope PowerGenAI {
            Mock Update-GenAIRecallBlock { }
            Mock Invoke-GenAIStreamCall { & $OnChunk '| a | b'; & $OnChunk " |`n|---|---|`n| 1 | 2 |`n"; 'table' }
            $script:parts = [System.Collections.Generic.List[object]]::new()
            [void](Invoke-GenAIChatTurn -UserInput 'hi' -OnLine { param($Text, $Color) } -OnPartial { param($Line) $script:parts.Add($Line) })
            @($script:parts | Where-Object { $null -ne $_ }).Count | Should -Be 0
        }
    }
    It 'without -OnPartial a turn behaves exactly as before' {
        InModuleScope PowerGenAI {
            Mock Update-GenAIRecallBlock { }
            Mock Invoke-GenAIStreamCall { & $OnChunk 'Hel'; & $OnChunk "lo`n"; 'Hello' }
            $script:ev = [System.Collections.Generic.List[string]]::new()
            Invoke-GenAIChatTurn -UserInput 'hi' -OnLine { param($Text, $Color) $script:ev.Add($Text) } | Should -Be 'Hello'
            @($script:ev) | Should -Be @('Hello')
        }
    }
    It 'end to end: the screen buffer holds each line once, whatever the chunking' {
        InModuleScope PowerGenAI {
            Mock Update-GenAIRecallBlock { }
            $text = "First paragraph of the reply.`n`n- a bullet`n- another`n`nLast line"
            $state = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                LinesVersion = 0; VisCache = $null; ScrollOffset = 0; NewWhileScrolled = 0; Width = 60
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{ Line = 0; Char = 0 }; Focus = @{ Line = 0; Char = 0 } }
            }
            $script:st = $state
            $script:armed = $true
            $script:chunks = @(for ($i = 0; $i -lt $text.Length; $i += 3) { $text.Substring($i, [Math]::Min(3, $text.Length - $i)) })
            Mock Invoke-GenAIStreamCall { foreach ($c in $script:chunks) { & $OnChunk $c }; 'done' }
            [void](Invoke-GenAIChatTurn -UserInput 'hi' -OnLine {
                param($Text, $Color, $Segments)
                $script:armed = Update-GenAITuiStreamTail -State $script:st -Final -BulletArmed $script:armed -Line @{ Text = [string]$Text; Color = [string]$Color; Segments = $Segments }
            } -OnPartial {
                param($Line)
                $script:armed = Update-GenAITuiStreamTail -State $script:st -Line $Line -BulletArmed $script:armed
            })
            $dot = [string][char]0x25CF + ' '
            @($state.Lines | ForEach-Object { $_.Text }) | Should -Be @(($dot + 'First paragraph of the reply.'), '', '- a bullet', '- another', '', 'Last line')
            $null -eq $state.StreamTail | Should -BeTrue
        }
    }
}

Describe 'a provisional line in a rendered frame' {
    # The loop that draws frames needs a real console and is not run by CI. The frame builder is
    # pure, so this is the closest check there is that a line still being written reaches the screen.
    It 'appears in the frame while it grows, once, and is replaced by the finished line' {
        InModuleScope PowerGenAI {
            $st = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                LinesVersion = 0; VisCache = $null
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{ Line = 0; Char = 0 }; Focus = @{ Line = 0; Char = 0 } }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 60; Height = 16
                NewWhileScrolled = 0
                Status = ''
                Header = @{ Version = '2.0.0'; Model = 'test-model'; Turns = 0; Tokens = 0 }
            }
            $esc = [char]27
            $plain = { param($f) @($f.Rows | ForEach-Object { $_ -replace "$esc\[[0-9;]*m", '' }) }
            $armed = $true
            $reducer = $null
            foreach ($chunk in @('The quick ', 'brown fox ', 'jumps')) {
                $r = ConvertTo-GenAIStreamLine -State $reducer -Text $chunk; $reducer = $r.State
                $armed = Update-GenAITuiStreamTail -State $st -Line (Get-GenAIStreamPartialLine -State $reducer) -BulletArmed $armed
                $rows = & $plain (Get-GenAITuiFrame -State $st)
                @($rows | Where-Object { $_ -match [regex]::Escape($reducer.Buf.TrimEnd()) }).Count | Should -Be 1
            }
            $r = ConvertTo-GenAIStreamLine -State $reducer -Text " over the dog.`n"
            foreach ($l in $r.Lines) {
                $armed = Update-GenAITuiStreamTail -State $st -Final -BulletArmed $armed -Line @{ Text = $l.Text; Color = $l.Color; Segments = $l.Segments }
            }
            $rows = & $plain (Get-GenAITuiFrame -State $st)
            @($rows | Where-Object { $_ -match 'The quick brown fox jumps over the dog\.' }).Count | Should -Be 1
            @($rows | Where-Object { $_ -match 'The quick' }).Count | Should -Be 1 -Because 'the provisional copy must be gone'
            $st.Lines.Count | Should -Be 1
        }
    }
}
