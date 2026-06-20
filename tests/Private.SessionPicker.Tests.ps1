# tests/Private.SessionPicker.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAISessionPicker' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:items = @(
                @{ Name = 'acme'; WorkingDir = 'C:\work\acme'; Pinned = $true;  LastUsed = '2026-06-19T16:00:00'; Active = $true },
                @{ Name = 'lab';  WorkingDir = 'C:\labs';      Pinned = $false; LastUsed = '2026-06-18T12:00:00'; Active = $false }
            )
            $script:now = [datetime]::Parse('2026-06-19T18:00:00')
        }
    }
    It 'renders a title, both session names, the New row, and a footer hint' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAISessionPicker -Items $script:items -Selected 0 -Mode 'list' -NameInput '' -Now $script:now)
            $joined = $rows -join "`n"
            $joined | Should -Match 'acme'
            $joined | Should -Match 'lab'
            $joined | Should -Match 'New session'
            $joined | Should -Match '\[Enter\]'
        }
    }
    It 'marks the cursor row and the active session' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAISessionPicker -Items $script:items -Selected 0 -Mode 'list' -NameInput '' -Now $script:now)
            ($rows | Where-Object { $_ -match '^> ' }).Count | Should -Be 1
            ($rows | Where-Object { $_ -match '\*' }).Count  | Should -BeGreaterThan 0
        }
    }
    It 'shows a relative last-used time' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAISessionPicker -Items $script:items -Selected 0 -Mode 'list' -NameInput '' -Now $script:now)
            ($rows -join "`n") | Should -Match '2h ago'
        }
    }
    It 'renders the name-entry prompt in name mode' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAISessionPicker -Items $script:items -Selected 2 -Mode 'name' -NameInput 'proj' -Now $script:now)
            ($rows -join "`n") | Should -Match 'New session name: proj'
        }
    }
    It 'still shows the New row when there are no sessions' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAISessionPicker -Items @() -Selected 0 -Mode 'list' -NameInput '' -Now $script:now)
            ($rows -join "`n") | Should -Match 'New session'
        }
    }
}
Describe 'Step-GenAISessionPicker' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:st = @{ Items = @(@{ Name='a' }, @{ Name='b' }); Selected = 0; Mode = 'list'; NameInput = '' }
        }
    }
    It 'moves the selection down and clamps at the New entry (index = count)' {
        InModuleScope PowerGenAI {
            $s1 = (Step-GenAISessionPicker -State $script:st -Key @{ Vk=40; Char='' }).State
            $s2 = (Step-GenAISessionPicker -State $s1 -Key @{ Vk=40; Char='' }).State
            $s3 = (Step-GenAISessionPicker -State $s2 -Key @{ Vk=40; Char='' }).State
            $s2.Selected | Should -Be 2
            $s3.Selected | Should -Be 2
        }
    }
    It 'moves up and clamps at 0' {
        InModuleScope PowerGenAI {
            $s = (Step-GenAISessionPicker -State $script:st -Key @{ Vk=38; Char='' }).State
            $s.Selected | Should -Be 0
        }
    }
    It 'Enter on a session returns a resume result' {
        InModuleScope PowerGenAI {
            $r = Step-GenAISessionPicker -State $script:st -Key @{ Vk=13; Char='' }
            $r.Result.Action | Should -Be 'resume'
            $r.Result.Name | Should -Be 'a'
        }
    }
    It 'Enter on the New entry switches to name mode (no result yet)' {
        InModuleScope PowerGenAI {
            $script:st.Selected = 2
            $r = Step-GenAISessionPicker -State $script:st -Key @{ Vk=13; Char='' }
            $r.Result | Should -BeNullOrEmpty
            $r.State.Mode | Should -Be 'name'
        }
    }
    It 'n enters name mode from the list' {
        InModuleScope PowerGenAI {
            $r = Step-GenAISessionPicker -State $script:st -Key @{ Vk=78; Char='n' }
            $r.State.Mode | Should -Be 'name'
        }
    }
    It 'typing and backspace edit the name buffer; Enter commits a new result' {
        InModuleScope PowerGenAI {
            $st = @{ Items = @(@{ Name='a' }); Selected = 1; Mode = 'name'; NameInput = '' }
            $st = (Step-GenAISessionPicker -State $st -Key @{ Vk=80; Char='p' }).State
            $st = (Step-GenAISessionPicker -State $st -Key @{ Vk=88; Char='x' }).State
            $st.NameInput | Should -Be 'px'
            $st = (Step-GenAISessionPicker -State $st -Key @{ Vk=8; Char='' }).State
            $st.NameInput | Should -Be 'p'
            $r = Step-GenAISessionPicker -State $st -Key @{ Vk=13; Char='' }
            $r.Result.Action | Should -Be 'new'
            $r.Result.Name | Should -Be 'p'
        }
    }
    It 'Esc in name mode returns to the list without a result' {
        InModuleScope PowerGenAI {
            $st = @{ Items = @(@{ Name='a' }); Selected = 1; Mode = 'name'; NameInput = 'zz' }
            $r = Step-GenAISessionPicker -State $st -Key @{ Vk=27; Char='' }
            $r.Result | Should -BeNullOrEmpty
            $r.State.Mode | Should -Be 'list'
        }
    }
    It 'q (and Esc) in list mode quits' {
        InModuleScope PowerGenAI {
            (Step-GenAISessionPicker -State $script:st -Key @{ Vk=81; Char='q' }).Result.Action | Should -Be 'quit'
            (Step-GenAISessionPicker -State $script:st -Key @{ Vk=27; Char='' }).Result.Action | Should -Be 'quit'
        }
    }
}
