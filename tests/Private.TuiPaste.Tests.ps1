# Paste handling and multi-line input for the TUI input row (Private/GenAITuiPaste.ps1 and the
# places it plugs into). Everything here is driven with FAKE event streams: the pure layers are
# fully covered, but how a real Windows console delivers a paste is not something a unit test can
# establish - see the header of GenAITuiPaste.ps1.

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest

    # Raw-event builders, shaped like Read-GenAITuiEvent's output.
    function global:New-TestKey {
        param([string]$Char, [int]$Vk = 0, [switch]$Up, [switch]$Ctrl, [switch]$Alt, [switch]$Shift)
        $c = if ($Char) { [char]$Char[0] } else { [char]0 }
        if ($Vk -eq 0 -and $Char) { $Vk = [int][char]$Char.ToUpper()[0] }
        @{ Kind = 'Key'; KeyDown = (-not $Up); VirtualKey = $Vk; Char = $c; Ctrl = [bool]$Ctrl; Alt = [bool]$Alt; Shift = [bool]$Shift }
    }
    function global:New-TestEnter { param([switch]$Shift, [switch]$Ctrl) @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 13; Char = [char]13; Ctrl = [bool]$Ctrl; Alt = $false; Shift = [bool]$Shift } }
    function global:New-TestTyped {
        # The events a console produces for pasted TEXT: a down/up pair per character, Enter per line break.
        param([string]$Text)
        foreach ($ch in $Text.ToCharArray()) {
            if ($ch -eq "`n") { New-TestEnter; @{ Kind = 'Key'; KeyDown = $false; VirtualKey = 13; Char = [char]13; Ctrl = $false; Alt = $false; Shift = $false } }
            else { New-TestKey -Char ([string]$ch); New-TestKey -Char ([string]$ch) -Up }
        }
    }
}
AfterAll { Remove-Item function:global:New-TestKey, function:global:New-TestEnter, function:global:New-TestTyped -ErrorAction SilentlyContinue }

Describe 'Get-GenAITuiTextKey' {
    It 'classifies <Name> as <Expected>' -ForEach @(
        @{ Name = 'a printable key-down';        Ev = @{ Kind = 'Key'; KeyDown = $true;  VirtualKey = 65; Char = [char]'a' };                              Expected = 'a' }
        @{ Name = 'the same key going UP';       Ev = @{ Kind = 'Key'; KeyDown = $false; VirtualKey = 65; Char = [char]'a' };                              Expected = $null }
        @{ Name = 'a plain Enter';               Ev = @{ Kind = 'Key'; KeyDown = $true;  VirtualKey = 13; Char = [char]13 };                               Expected = "`n" }
        @{ Name = 'Shift+Enter (a chord)';       Ev = @{ Kind = 'Key'; KeyDown = $true;  VirtualKey = 13; Char = [char]13; Shift = $true };                Expected = $null }
        @{ Name = 'Ctrl+C (a chord)';            Ev = @{ Kind = 'Key'; KeyDown = $true;  VirtualKey = 67; Char = [char]3;  Ctrl = $true };                 Expected = $null }
        @{ Name = 'Alt+x (a chord)';             Ev = @{ Kind = 'Key'; KeyDown = $true;  VirtualKey = 88; Char = [char]'x'; Alt = $true };                 Expected = $null }
        @{ Name = 'AltGr+q (Ctrl+Alt types @)';  Ev = @{ Kind = 'Key'; KeyDown = $true;  VirtualKey = 81; Char = [char]'@'; Ctrl = $true; Alt = $true };   Expected = '@' }
        @{ Name = 'Tab';                         Ev = @{ Kind = 'Key'; KeyDown = $true;  VirtualKey = 9;  Char = [char]9 };                                Expected = '    ' }
        @{ Name = 'an arrow key';                Ev = @{ Kind = 'Key'; KeyDown = $true;  VirtualKey = 37; Char = [char]0 };                                Expected = $null }
        @{ Name = 'Backspace';                   Ev = @{ Kind = 'Key'; KeyDown = $true;  VirtualKey = 8;  Char = [char]8 };                                Expected = $null }
        @{ Name = 'a mouse event';               Ev = @{ Kind = 'Mouse'; Moved = $true };                                                                  Expected = $null }
    ) {
        InModuleScope PowerGenAI -Parameters @{ Ev = $Ev; Expected = $Expected } {
            param($Ev, $Expected)
            Get-GenAITuiTextKey -RawEvent $Ev | Should -Be $Expected
        }
    }
}

Describe 'ConvertTo-GenAITuiPasteEvent' {
    It 'collapses a pasted multi-line block into ONE Paste event, line breaks kept' {
        $events = @(New-TestTyped "first line`nsecond line")
        InModuleScope PowerGenAI -Parameters @{ Events = $events } {
            param($Events)
            $out = @(ConvertTo-GenAITuiPasteEvent -Events $Events)
            @($out | Where-Object { $_.Kind -eq 'Paste' }).Count | Should -Be 1
            $out[0].Kind | Should -Be 'Paste'
            $out[0].Text | Should -Be "first line`nsecond line"
            @($out | Where-Object { $_.Kind -eq 'Key' -and $_.KeyDown }).Count | Should -Be 0 -Because 'no key-down may survive to be replayed as typing'
        }
    }

    It 'drops the trailing line break, so a paste never sends itself' {
        $events = @(New-TestTyped "run this`n")
        InModuleScope PowerGenAI -Parameters @{ Events = $events } {
            param($Events)
            $out = @(ConvertTo-GenAITuiPasteEvent -Events $Events)
            $out[0].Text | Should -Be 'run this'
            @($out | Where-Object { $_.Kind -eq 'Key' -and $_.KeyDown -and $_.VirtualKey -eq 13 }).Count | Should -Be 0 -Because 'a surviving Enter would submit the paste'
        }
    }

    It 'leaves ordinary typing alone - a short run keeps its Enter, which must still submit' {
        $events = @(New-TestTyped "ok`n")
        InModuleScope PowerGenAI -Parameters @{ Events = $events } {
            param($Events)
            $out = @(ConvertTo-GenAITuiPasteEvent -Events $Events)
            @($out | Where-Object { $_.Kind -eq 'Paste' }).Count | Should -Be 0
            $out.Count | Should -Be $Events.Count
            @($out | Where-Object { $_.Kind -eq 'Key' -and $_.KeyDown -and $_.VirtualKey -eq 13 }).Count | Should -Be 1
        }
    }

    It 'treats Shift presses wrapped around capitals as part of the paste, not a break in it' {
        $events = @(
            (New-TestKey -Vk 16), (New-TestKey -Char 'H' -Shift), (New-TestKey -Char 'H' -Up), (New-TestKey -Vk 16 -Up)
        ) + @(New-TestTyped 'ello')
        InModuleScope PowerGenAI -Parameters @{ Events = $events } {
            param($Events)
            $out = @(ConvertTo-GenAITuiPasteEvent -Events $Events)
            @($out | Where-Object { $_.Kind -eq 'Paste' }).Text | Should -Be 'Hello'
        }
    }

    It 'ends the run at a real key (<Name>) and keeps that key in place' -ForEach @(
        @{ Name = 'Backspace'; Breaker = @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 8; Char = [char]8; Ctrl = $false; Alt = $false; Shift = $false } }
        @{ Name = 'Ctrl+C';    Breaker = @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 67; Char = [char]3; Ctrl = $true; Alt = $false; Shift = $false } }
        @{ Name = 'a resize';  Breaker = @{ Kind = 'Resize'; Width = 100; Height = 30 } }
    ) {
        $events = @(New-TestTyped 'alpha') + @($Breaker) + @(New-TestTyped 'bravo')
        InModuleScope PowerGenAI -Parameters @{ Events = $events } {
            param($Events)
            $out = @(ConvertTo-GenAITuiPasteEvent -Events $Events)
            $kinds = @($out | ForEach-Object { if ($_.Kind -eq 'Paste') { 'Paste:' + $_.Text } elseif ($_.Kind -eq 'Key' -and -not $_.KeyDown) { $null } else { [string]$_.Kind } }) | Where-Object { $_ }
            ($kinds -join ',') | Should -Match '^Paste:alpha,(Key|Resize),Paste:bravo$'
        }
    }

    It 'keeps a mouse click out of the paste and in order' {
        $click = @{ Kind = 'Mouse'; Moved = $false; MouseButton = 1; MouseX = 3; MouseY = 3; WheelDelta = 0 }
        $events = @(New-TestTyped 'alpha') + @($click)
        InModuleScope PowerGenAI -Parameters @{ Events = $events } {
            param($Events)
            $out = @(ConvertTo-GenAITuiPasteEvent -Events $Events)
            $out[0].Kind | Should -Be 'Paste'
            @($out | Where-Object { $_.Kind -eq 'Mouse' }).Count | Should -Be 1
        }
    }

    It 'returns nothing for an empty burst and passes a lone event through' {
        InModuleScope PowerGenAI {
            @(ConvertTo-GenAITuiPasteEvent -Events @()).Count | Should -Be 0
            $one = @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 65; Char = [char]'a' }
            $out = @(ConvertTo-GenAITuiPasteEvent -Events @($one))
            $out.Count | Should -Be 1
            $out[0].Kind | Should -Be 'Key'
        }
    }

    It 'reassembles a character that arrives as two UTF-16 units' {
        $emoji = [char]::ConvertFromUtf32(0x1F600)
        $events = @(New-TestTyped ('abc' + $emoji))
        InModuleScope PowerGenAI -Parameters @{ Events = $events; Emoji = $emoji } {
            param($Events, $Emoji)
            (@(ConvertTo-GenAITuiPasteEvent -Events $Events) | Where-Object { $_.Kind -eq 'Paste' }).Text | Should -Be ('abc' + $Emoji)
        }
    }
}

Describe 'Read-GenAITuiEventBurst' {
    It 'drains everything already waiting, without blocking, when it is only typing' {
        InModuleScope PowerGenAI {
            $script:rbQueue = [System.Collections.Generic.Queue[object]]::new()
            $script:rbQueue.Enqueue(@{ Kind = 'Key'; KeyDown = $false; VirtualKey = 65; Char = [char]'a' })
            $script:rbWaits = [System.Collections.Generic.List[int]]::new()
            $reader = { param($ms) $script:rbWaits.Add([int]$ms); if ($script:rbQueue.Count -gt 0) { $script:rbQueue.Dequeue() } else { $null } }
            $burst = @(Read-GenAITuiEventBurst -First @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 65; Char = [char]'a' } -ReadEvent $reader)
            $burst.Count | Should -Be 2
            @($script:rbWaits | Where-Object { $_ -gt 0 }).Count | Should -Be 0 -Because 'a single keystroke must never cost a blocking wait'
        }
    }

    It 'waits briefly for a paste that arrives in chunks, and stops at silence' {
        InModuleScope PowerGenAI {
            # 'abcd' is waiting; the queue then runs dry; the tail wait delivers 'e'; then silence.
            $script:rbNow = [System.Collections.Generic.Queue[object]]::new()
            foreach ($c in 'b', 'c', 'd') { $script:rbNow.Enqueue(@{ Kind = 'Key'; KeyDown = $true; VirtualKey = 0; Char = [char]$c }) }
            $script:rbLate = [System.Collections.Generic.Queue[object]]::new()
            $script:rbLate.Enqueue(@{ Kind = 'Key'; KeyDown = $true; VirtualKey = 0; Char = [char]'e' })
            $script:rbWaits = [System.Collections.Generic.List[int]]::new()
            $reader = {
                param($ms)
                $script:rbWaits.Add([int]$ms)
                if ($script:rbNow.Count -gt 0) { return $script:rbNow.Dequeue() }
                if ($ms -gt 0 -and $script:rbLate.Count -gt 0) { return $script:rbLate.Dequeue() }
                return $null
            }
            $burst = @(Read-GenAITuiEventBurst -First @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 0; Char = [char]'a' } -ReadEvent $reader -TailWaitMs 30)
            (@($burst | ForEach-Object { [string]$_.Char }) -join '') | Should -Be 'abcde'
            @($script:rbWaits | Where-Object { $_ -eq 30 }).Count | Should -Be 2 -Because 'one wait that found the next chunk, one that found silence'
        }
    }

    It 'does not let mouse movement hold a burst open' {
        InModuleScope PowerGenAI {
            $script:rbNow = [System.Collections.Generic.Queue[object]]::new()
            foreach ($c in 'b', 'c', 'd') { $script:rbNow.Enqueue(@{ Kind = 'Key'; KeyDown = $true; VirtualKey = 0; Char = [char]$c }) }
            $script:rbMoves = 0
            $reader = {
                param($ms)
                if ($script:rbNow.Count -gt 0) { return $script:rbNow.Dequeue() }
                if ($ms -gt 0) { $script:rbMoves++; return @{ Kind = 'Mouse'; Moved = $true; WheelDelta = 0 } }   # an endless stream of movement
                return $null
            }
            $burst = @(Read-GenAITuiEventBurst -First @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 0; Char = [char]'a' } -ReadEvent $reader)
            $script:rbMoves | Should -Be 1
            $burst.Count | Should -Be 5
        }
    }

    It 'is bounded by -MaxEvents' {
        InModuleScope PowerGenAI {
            $reader = { param($ms) @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 0; Char = [char]'x' } }
            @(Read-GenAITuiEventBurst -First @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 0; Char = [char]'x' } -ReadEvent $reader -MaxEvents 50).Count | Should -Be 50
        }
    }
}

Describe 'Expand-GenAITuiPasteBurst' {
    It 'returns the Paste event and queues what followed it' {
        $rest = @(New-TestTyped "ello`nworld") + @(@{ Kind = 'Resize'; Width = 90; Height = 30 })
        InModuleScope PowerGenAI -Parameters @{ Rest = $rest } {
            param($Rest)
            $script:xbSrc = [System.Collections.Generic.Queue[object]]::new()
            foreach ($e in $Rest) { $script:xbSrc.Enqueue($e) }
            $queue = [System.Collections.Generic.Queue[object]]::new()
            $first = @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 72; Char = [char]'h'; Ctrl = $false; Alt = $false; Shift = $false }
            $ev = Expand-GenAITuiPasteBurst -First $first -Queue $queue -ReadEvent { param($ms) if ($script:xbSrc.Count -gt 0) { $script:xbSrc.Dequeue() } else { $null } }
            $ev.Kind | Should -Be 'Paste'
            $ev.Text | Should -Be "hello`nworld"
            @($queue | Where-Object { $_.Kind -eq 'Resize' }).Count | Should -Be 1
            @($queue | Where-Object { $_.Kind -eq 'Key' -and $_.KeyDown }).Count | Should -Be 0
        }
    }

    It 'returns a lone keystroke untouched and queues nothing' {
        InModuleScope PowerGenAI {
            $queue = [System.Collections.Generic.Queue[object]]::new()
            $first = @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 72; Char = [char]'h' }
            $ev = Expand-GenAITuiPasteBurst -First $first -Queue $queue -ReadEvent { param($ms) $null }
            [object]::ReferenceEquals($ev, $first) | Should -BeTrue
            $queue.Count | Should -Be 0
        }
    }

    It 'never throws: a failing reader degrades to the event it was given' {
        InModuleScope PowerGenAI {
            $queue = [System.Collections.Generic.Queue[object]]::new()
            $first = @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 72; Char = [char]'h' }
            { Expand-GenAITuiPasteBurst -First $first -Queue $queue -ReadEvent { param($ms) throw 'console gone' } } | Should -Not -Throw
            $ev = Expand-GenAITuiPasteBurst -First $first -Queue $queue -ReadEvent { param($ms) throw 'console gone' }
            [object]::ReferenceEquals($ev, $first) | Should -BeTrue
            $queue.Count | Should -Be 0
        }
    }

    It 'tolerates a missing queue' {
        InModuleScope PowerGenAI {
            $first = @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 72; Char = [char]'h' }
            (Expand-GenAITuiPasteBurst -First $first -Queue $null -ReadEvent { param($ms) $null }).Kind | Should -Be 'Key'
        }
    }
}

Describe 'ConvertTo-GenAITuiInsertText' {
    It 'normalises line endings and tabs, and strips other control characters' {
        InModuleScope PowerGenAI {
            $esc = [string][char]27
            $r = ConvertTo-GenAITuiInsertText -Text ("a`r`nb`rc`td" + $esc + '[31mred' + [char]7)
            $r.Text | Should -Be "a`nb`nc    d[31mred"
            $r.Truncated | Should -BeFalse
        }
    }
    It 'cuts an oversized paste and says so' {
        InModuleScope PowerGenAI {
            $r = ConvertTo-GenAITuiInsertText -Text ('x' * 50) -MaxChars 20
            $r.Text.Length | Should -Be 20
            $r.Truncated | Should -BeTrue
        }
    }
    It 'handles empty and null' {
        InModuleScope PowerGenAI {
            (ConvertTo-GenAITuiInsertText -Text '').Text | Should -Be ''
            (ConvertTo-GenAITuiInsertText -Text $null).Text | Should -Be ''
        }
    }
}

Describe 'Convert-GenAITuiEvent: paste and the newline chords' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:st = @{
                Height = 20; Width = 80
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{ Line = 0; Char = 0 }; Focus = @{ Line = 0; Char = 0 } }
                Autocomplete = @{ Visible = $false; Candidates = @(); Selected = 0 }
                ReverseSearch = @{ Active = $false; Query = ''; Index = -1; Match = '' }
                SessionPanel = @{ Visible = $true; Focused = $false; Selected = 0 }
                TaskPanel = @{ Focused = $false; Selected = 0 }
                SidebarMode = 'sessions'
            }
        }
    }

    It 'maps a Paste event to EditorInsert carrying its text' {
        InModuleScope PowerGenAI {
            $a = Convert-GenAITuiEvent -RawEvent @{ Kind = 'Paste'; Text = "a`nb" } -State $script:st
            $a.Type | Should -Be 'EditorInsert'
            $a.Text | Should -Be "a`nb"
        }
    }

    It 'drops a paste while <Mode> owns the keyboard' -ForEach @(
        @{ Mode = 'the session panel' }
        @{ Mode = 'the task panel' }
        @{ Mode = 'reverse search' }
    ) {
        InModuleScope PowerGenAI -Parameters @{ Mode = $Mode } {
            param($Mode)
            switch ($Mode) {
                'the session panel' { $script:st.SessionPanel.Focused = $true }
                'the task panel'    { $script:st.TaskPanel.Focused = $true }
                'reverse search'    { $script:st.ReverseSearch.Active = $true }
            }
            (Convert-GenAITuiEvent -RawEvent @{ Kind = 'Paste'; Text = 'abc' } -State $script:st).Type | Should -Be 'None'
        }
    }

    It 'maps <Name> to a line break' -ForEach @(
        @{ Name = 'Shift+Enter'; Ev = @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 13; Char = [char]13; Shift = $true; Ctrl = $false } }
        @{ Name = 'Ctrl+Enter';  Ev = @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 13; Char = [char]10; Shift = $false; Ctrl = $true } }
        @{ Name = 'Ctrl+J';      Ev = @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 74; Char = [char]10; Shift = $false; Ctrl = $true } }
    ) {
        InModuleScope PowerGenAI -Parameters @{ Ev = $Ev } {
            param($Ev)
            $a = Convert-GenAITuiEvent -RawEvent $Ev -State $script:st
            $a.Type | Should -Be 'EditorInsert'
            $a.Text | Should -Be "`n"
        }
    }

    It 'still sends on a plain Enter' {
        InModuleScope PowerGenAI {
            $a = Convert-GenAITuiEvent -RawEvent @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 13; Char = [char]13; Shift = $false; Ctrl = $false } -State $script:st
            $a.Type | Should -Be 'EditorKey'
            $a.Vk | Should -Be 13
        }
    }

    It 'Shift+Enter starts a new line even while the command dropdown is open' {
        InModuleScope PowerGenAI {
            $script:st.Autocomplete = @{ Visible = $true; Candidates = @(@{ Name = 'help' }); Selected = 0 }
            (Convert-GenAITuiEvent -RawEvent @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 13; Char = [char]13; Shift = $true; Ctrl = $false } -State $script:st).Type | Should -Be 'EditorInsert'
            (Convert-GenAITuiEvent -RawEvent @{ Kind = 'Key'; KeyDown = $true; VirtualKey = 13; Char = [char]13; Shift = $false; Ctrl = $false } -State $script:st).Type | Should -Be 'CompletionAccept'
        }
    }
}

Describe 'Update-GenAITuiState: EditorInsert' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:st = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{ Line = 0; Char = 0 }; Focus = @{ Line = 0; Char = 0 } }
                Input = (Get-GenAIEditorState)
                Width = 60; Height = 20
                NewWhileScrolled = 0
                Status = 'stale status'
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
            }
            $script:ctx = @{ History = @(); CommandNames = @('help') }
        }
    }

    It 'inserts at the cursor, moves the cursor past it, and submits nothing' {
        InModuleScope PowerGenAI {
            $script:st.Input.Buffer = 'say:  please'
            $script:st.Input.Cursor = 5
            $r = Update-GenAITuiState -State $script:st -Action @{ Type = 'EditorInsert'; Text = "one`r`ntwo" } -Context $script:ctx
            $r.State.Input.Buffer | Should -Be "say: one`ntwo please"
            $r.State.Input.Cursor | Should -Be 12
            @($r.Effects | Where-Object { $_.Type -eq 'SubmitLine' }).Count | Should -Be 0
            $r.State.Status | Should -Be ''
        }
    }

    It 'a line break from Shift+Enter becomes part of the message that Enter then sends' {
        InModuleScope PowerGenAI {
            $s = $script:st
            foreach ($ch in 'a', 'b') { $s = (Update-GenAITuiState -State $s -Action @{ Type = 'EditorKey'; Vk = [int][char]$ch.ToUpper(); Char = [char]$ch } -Context $script:ctx).State }
            $s = (Update-GenAITuiState -State $s -Action @{ Type = 'EditorInsert'; Text = "`n" } -Context $script:ctx).State
            $s = (Update-GenAITuiState -State $s -Action @{ Type = 'EditorKey'; Vk = 67; Char = [char]'c' } -Context $script:ctx).State
            $s.Input.Buffer | Should -Be "ab`nc"
            $r = Update-GenAITuiState -State $s -Action @{ Type = 'EditorKey'; Vk = 13; Char = [char]13 } -Context $script:ctx
            $sent = @($r.Effects | Where-Object { $_.Type -eq 'SubmitLine' })
            $sent.Count | Should -Be 1
            $sent[0].Text | Should -Be "ab`nc"
            $r.State.Input.Buffer | Should -Be ''
        }
    }

    It 'remembers the buffer from before the insert, for undo' {
        InModuleScope PowerGenAI {
            $script:st.Input.Buffer = 'keep'
            $script:st.Input.Cursor = 4
            $r = Update-GenAITuiState -State $script:st -Action @{ Type = 'EditorInsert'; Text = ' more' } -Context $script:ctx
            $r.State.Input.UndoBuffer | Should -Be 'keep'
            $r.State.Input.UndoCursor | Should -Be 4
        }
    }

    It 'ignores an insert that is empty after cleaning' {
        InModuleScope PowerGenAI {
            $script:st.Input.Buffer = 'x'
            $script:st.Input.Cursor = 1
            $r = Update-GenAITuiState -State $script:st -Action @{ Type = 'EditorInsert'; Text = [string][char]7 } -Context $script:ctx
            $r.State.Input.Buffer | Should -Be 'x'
            $r.State.Status | Should -Be 'stale status' -Because 'nothing happened'
        }
    }
}

Describe 'Get-GenAITuiInputLayout with line breaks' {
    It 'starts a new row at each line break and maps the cursor onto it' {
        InModuleScope PowerGenAI {
            $buf = "one`ntwo`nthree"
            $l = Get-GenAITuiInputLayout -Prompt '> ' -Buffer $buf -Cursor $buf.Length -Width 40
            $l.TotalRows | Should -Be 3
            $l.Rows[0] | Should -Be '> one'
            $l.Rows[1] | Should -Be 'two'
            $l.Rows[2] | Should -Be 'three'
            $l.CursorRow | Should -Be 2
            $l.CursorCol | Should -Be 5
        }
    }

    It 'puts the cursor at the END of a line when it sits just before the line break' {
        InModuleScope PowerGenAI {
            # Buffer "ab<LF>cd": cursor 2 is after 'b', before the break -> row 0, past '> ab'.
            $l = Get-GenAITuiInputLayout -Prompt '> ' -Buffer "ab`ncd" -Cursor 2 -Width 40
            $l.CursorRow | Should -Be 0
            $l.CursorCol | Should -Be 4
            # cursor 3 is after the break -> start of row 1.
            $l2 = Get-GenAITuiInputLayout -Prompt '> ' -Buffer "ab`ncd" -Cursor 3 -Width 40
            $l2.CursorRow | Should -Be 1
            $l2.CursorCol | Should -Be 0
        }
    }

    It 'gives a trailing line break an empty row for the cursor' {
        InModuleScope PowerGenAI {
            $l = Get-GenAITuiInputLayout -Prompt '> ' -Buffer "ab`n" -Cursor 3 -Width 40
            $l.TotalRows | Should -Be 2
            $l.Rows[1] | Should -Be ''
            $l.CursorRow | Should -Be 1
            $l.CursorCol | Should -Be 0
        }
    }

    It 'wraps a long logical line on its own, independent of the others' {
        InModuleScope PowerGenAI {
            # innerW 10. Line 1 = '> ' + 12 chars = 14 cells -> 2 rows. Line 2 = 'z' -> 1 row.
            $l = Get-GenAITuiInputLayout -Prompt '> ' -Buffer ("abcdefghijkl`nz") -Cursor 14 -Width 14
            $l.TotalRows | Should -Be 3
            $l.Rows[0] | Should -Be '> abcdefgh'
            $l.Rows[1] | Should -Be 'ijkl'
            $l.Rows[2] | Should -Be 'z'
            $l.CursorRow | Should -Be 2
            $l.CursorCol | Should -Be 1
        }
    }

    It 'shows a five-row window that follows the cursor through a long paste' {
        InModuleScope PowerGenAI {
            $buf = (1..12 | ForEach-Object { "line$_" }) -join "`n"
            $end = Get-GenAITuiInputLayout -Prompt '> ' -Buffer $buf -Cursor $buf.Length -Width 40
            $end.TotalRows | Should -Be 12
            @($end.Rows).Count | Should -Be 5
            $end.Rows[4] | Should -Be 'line12'
            $end.CursorRow | Should -Be 4
            $top = Get-GenAITuiInputLayout -Prompt '> ' -Buffer $buf -Cursor 0 -Width 40
            $top.Rows[0] | Should -Be '> line1'
            $top.CursorRow | Should -Be 0
        }
    }

    It 'no row ever contains a raw line break' {
        InModuleScope PowerGenAI {
            $l = Get-GenAITuiInputLayout -Prompt '> ' -Buffer "a`n`nb`n" -Cursor 0 -Width 30
            @($l.Rows | Where-Object { $_ -match "`n" }).Count | Should -Be 0
        }
    }

    It 'is unchanged for a buffer with no line break (<Len> chars at width <W>, cursor <Cur>)' -ForEach @(
        @{ Len = 0; W = 14; Cur = 0 }, @{ Len = 7; W = 14; Cur = 3 }, @{ Len = 8; W = 14; Cur = 8 }, @{ Len = 18; W = 14; Cur = 18 }
        @{ Len = 100; W = 14; Cur = 100 }, @{ Len = 100; W = 14; Cur = 0 }, @{ Len = 100; W = 14; Cur = 57 }, @{ Len = 36; W = 40; Cur = 36 }
    ) {
        InModuleScope PowerGenAI -Parameters @{ Len = $Len; W = $W; Cur = $Cur } {
            param($Len, $W, $Cur)
            # The single-line arithmetic this function used before it learned about line breaks.
            $prompt = '> '; $buf = ('abcdefghij' * 10).Substring(0, $Len)
            $innerW = [Math]::Max(1, $W - 4); $text = $prompt + $buf; $curIdx = $prompt.Length + $Cur
            $total = [Math]::Max(1, [int][Math]::Ceiling(($text.Length + 1) / [double]$innerW))
            $rowAbs = [int][Math]::Floor($curIdx / $innerW)
            $winStart = 0
            if ($total -gt 5) { $winStart = [Math]::Max(0, [Math]::Min($rowAbs - 4, $total - 5)) }
            $l = Get-GenAITuiInputLayout -Prompt $prompt -Buffer $buf -Cursor $Cur -Width $W
            $l.TotalRows | Should -Be $total
            $l.CursorRow | Should -Be ($rowAbs - $winStart)
            $l.CursorCol | Should -Be ($curIdx % $innerW)
            @($l.Rows).Count | Should -Be ([Math]::Min(5, $total))
            (@($l.Rows) -join '') | Should -Be $text.Substring([Math]::Min($text.Length, $winStart * $innerW), [Math]::Min($text.Length - [Math]::Min($text.Length, $winStart * $innerW), 5 * $innerW))
        }
    }
}

Describe 'Get-GenAITuiFrame never writes a raw line break' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:st = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{ Line = 0; Char = 0 }; Focus = @{ Line = 0; Char = 0 } }
                Input = @{ Buffer = "first`nsecond"; Cursor = 12; HistoryIndex = 0; Tabbed = $false }
                NewWhileScrolled = 0
                Status = ''
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
            }
        }
    }

    It 'in the <Name> layout (<W>x<H>)' -ForEach @(
        @{ Name = 'boxed'; W = 60; H = 24 }
        @{ Name = 'classic single-row'; W = 60; H = 10 }
    ) {
        InModuleScope PowerGenAI -Parameters @{ W = $W; H = $H } {
            param($W, $H)
            $script:st.Width = $W; $script:st.Height = $H
            $f = Get-GenAITuiFrame -State $script:st
            $f.Rows.Count | Should -Be $H
            @($f.Rows | Where-Object { $_ -match "[`r`n]" }).Count | Should -Be 0
            ($f.Rows -join '|') | Should -Match 'first'
            ($f.Rows -join '|') | Should -Match 'second'
        }
    }

    It 'shows the break as a glyph on the single-row input' {
        InModuleScope PowerGenAI {
            $script:st.Width = 60; $script:st.Height = 10
            $f = Get-GenAITuiFrame -State $script:st
            ($f.Rows -join '|') | Should -Match ('first' + [char]0x21B5 + 'second')
        }
    }

    It 'shows the break as a glyph in a reverse-search match' {
        InModuleScope PowerGenAI {
            $script:st.Width = 60; $script:st.Height = 24
            $script:st.ReverseSearch = @{ Active = $true; Query = 'fir'; Index = 0; Match = "first`nsecond" }
            $f = Get-GenAITuiFrame -State $script:st
            @($f.Rows | Where-Object { $_ -match "[`r`n]" }).Count | Should -Be 0
            ($f.Rows -join '|') | Should -Match ('first' + [char]0x21B5 + 'second')
        }
    }
}

Describe 'multi-line input: echo, history, and native execution' {
    It 'echoes one scrollback line per line of the message' {
        InModuleScope PowerGenAI {
            $glyph = [string][char]0x276F
            $lines = @(Get-GenAITuiEchoLine -Text "explain this:`r`nGet-Date`n  | fl")
            $lines.Count | Should -Be 3
            $lines[0] | Should -Be ($glyph + ' explain this:')
            $lines[1] | Should -Be '  Get-Date'
            $lines[2] | Should -Be '    | fl'
            @(Get-GenAITuiEchoLine -Text 'one line')[0] | Should -Be ($glyph + ' one line')
            @(Get-GenAITuiEchoLine -Text 'one line').Count | Should -Be 1
        }
    }

    It 'round-trips a multi-line entry through the one-entry-per-line history file' {
        InModuleScope PowerGenAI {
            $path = Join-Path $TestDrive 'history.txt'
            $history = @('plain', "two`nlines", "three`r`nline`nentry", 'after')
            Save-GenAIInputHistory -Path $path -History $history
            @(Get-Content -LiteralPath $path).Count | Should -Be 4 -Because 'each entry must stay on ONE file line'
            $back = @(Import-GenAIInputHistory -Path $path)
            $back.Count | Should -Be 4
            $back[0] | Should -Be 'plain'
            $back[1] | Should -Be "two`nlines"
            $back[2] | Should -Be "three`nline`nentry"
            $back[3] | Should -Be 'after'
        }
    }

    It 'reads a history file written before multi-line input unchanged' {
        InModuleScope PowerGenAI {
            $path = Join-Path $TestDrive 'old-history.txt'
            Set-Content -LiteralPath $path -Value @('Get-Date', 'a\nb is a regex, not a break') -Encoding UTF8
            $back = @(Import-GenAIInputHistory -Path $path)
            $back[1] | Should -Be 'a\nb is a regex, not a break'
        }
    }

    It 'refuses to execute a multi-line ! command, and runs nothing' {
        InModuleScope PowerGenAI {
            $script:nlLines = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $script:nlLines.Add([string]$Object) }
            $marker = Join-Path $TestDrive 'ran.txt'
            Invoke-GenAINativeCommand -CommandLine ("Set-Content -LiteralPath '$marker' -Value one`nSet-Content -LiteralPath '$marker' -Value two")
            $marker | Should -Not -Exist
            @($script:nlLines | Where-Object { $_ -match 'Not run' -and $_ -match 'has 2' }).Count | Should -Be 1
        }
    }

    It 'still runs a single line, including one with a trailing line break' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            $marker = Join-Path $TestDrive 'ran-once.txt'
            Invoke-GenAINativeCommand -CommandLine ("Set-Content -LiteralPath '$marker' -Value ok`n")
            $marker | Should -Exist
        }
    }
}

Describe 'Invoke-GenAITuiLoop paste wiring' {
    # The loop needs a real console, so its wiring is pinned by reading its source - the same
    # technique the dispatch wiring tests use.
    It 'routes freshly read events through the burst expander, never queued ones' {
        InModuleScope PowerGenAI {
            $body = [string]${function:Invoke-GenAITuiLoop}
            $body | Should -Match 'Expand-GenAITuiPasteBurst -First \$ev -Queue \$state\.PendingEvents'
            $body | Should -Match '-not \$evFromQueue'
        }
    }
    It 'honours POWERGENAI_NO_PASTE and holds off after a slow iteration' {
        InModuleScope PowerGenAI {
            $body = [string]${function:Invoke-GenAITuiLoop}
            $body | Should -Match 'POWERGENAI_NO_PASTE'
            $body | Should -Match '-not \$pasteHold'
            $body | Should -Match '\$pasteClock\.ElapsedMilliseconds -gt 150'
        }
    }
    It 'echoes a submitted message line by line' {
        InModuleScope PowerGenAI {
            ([string]${function:Invoke-GenAITuiLoop}) | Should -Match 'Get-GenAITuiEchoLine -Text \$userInput'
        }
    }
}
