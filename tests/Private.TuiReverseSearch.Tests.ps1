BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIReverseSearchMatch' {
    BeforeAll {
        $script:H = @('git status', 'ls', 'git commit', 'help')
    }
    It 'returns -1 for empty history' {
        InModuleScope PowerGenAI { Get-GenAIReverseSearchMatch -History @() -Query 'x' | Should -Be -1 }
    }
    It 'finds the most recent entry containing the query' {
        InModuleScope PowerGenAI -Parameters @{ H = $script:H } {
            param($H)
            Get-GenAIReverseSearchMatch -History $H -Query 'git' -StartIndex ($H.Count - 1) | Should -Be 2
        }
    }
    It 'is case-insensitive' {
        InModuleScope PowerGenAI -Parameters @{ H = $script:H } {
            param($H)
            Get-GenAIReverseSearchMatch -History $H -Query 'GIT' -StartIndex ($H.Count - 1) | Should -Be 2
        }
    }
    It 'an empty query returns the start index entry' {
        InModuleScope PowerGenAI -Parameters @{ H = $script:H } {
            param($H)
            Get-GenAIReverseSearchMatch -History $H -Query '' -StartIndex ($H.Count - 1) | Should -Be 3
        }
    }
    It 'scans toward older entries from the start index' {
        InModuleScope PowerGenAI -Parameters @{ H = $script:H } {
            param($H)
            Get-GenAIReverseSearchMatch -History $H -Query 'git' -StartIndex 1 | Should -Be 0
        }
    }
    It 'returns -1 when nothing matches' {
        InModuleScope PowerGenAI -Parameters @{ H = $script:H } {
            param($H)
            Get-GenAIReverseSearchMatch -History $H -Query 'zzz' -StartIndex ($H.Count - 1) | Should -Be -1
        }
    }
}

Describe 'Reverse search through the TUI reducer' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:st = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 60; Height = 14
                NewWhileScrolled = 0
                Status = ''
                Autocomplete = @{ Visible = $false; Candidates = @(); Selected = 0 }
                ReverseSearch = @{ Active = $false; Query = ''; Index = -1; Match = '' }
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
            }
            $script:ctx = @{ History = @('git status', 'ls', 'git commit', 'help'); CommandNames = @(); CommandMeta = @{} }
        }
    }
    It 'Start activates search on the most recent entry' {
        InModuleScope PowerGenAI {
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='ReverseSearchStart' } -Context $script:ctx
            $r.State.ReverseSearch.Active | Should -BeTrue
            $r.State.ReverseSearch.Index | Should -Be 3
            $r.State.ReverseSearch.Match | Should -Be 'help'
        }
    }
    It 'typing narrows to the most recent match; Ctrl+R Next steps older' {
        InModuleScope PowerGenAI {
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='ReverseSearchStart' } -Context $script:ctx
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='ReverseSearchType'; Char='g' } -Context $script:ctx
            $r.State.ReverseSearch.Match | Should -Be 'git commit'
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='ReverseSearchNext' } -Context $script:ctx
            $r.State.ReverseSearch.Match | Should -Be 'git status'
        }
    }
    It 'Backspace widens the query again' {
        InModuleScope PowerGenAI {
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='ReverseSearchStart' } -Context $script:ctx
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='ReverseSearchType'; Char='z' } -Context $script:ctx
            $r.State.ReverseSearch.Index | Should -Be -1   # no match for 'z'
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='ReverseSearchBackspace' } -Context $script:ctx
            $r.State.ReverseSearch.Query | Should -Be ''
            $r.State.ReverseSearch.Index | Should -Be 3    # empty query -> newest
        }
    }
    It 'Accept puts the match into the buffer and exits search' {
        InModuleScope PowerGenAI {
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='ReverseSearchStart' } -Context $script:ctx
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='ReverseSearchType'; Char='g' } -Context $script:ctx
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='ReverseSearchAccept' } -Context $script:ctx
            $r.State.ReverseSearch.Active | Should -BeFalse
            $r.State.Input.Buffer | Should -Be 'git commit'
            $r.State.Input.Cursor | Should -Be ('git commit'.Length)
        }
    }
    It 'Cancel exits without changing the buffer' {
        InModuleScope PowerGenAI {
            $script:st.Input.Buffer = 'keep me'
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='ReverseSearchStart' } -Context $script:ctx
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='ReverseSearchCancel' } -Context $script:ctx
            $r.State.ReverseSearch.Active | Should -BeFalse
            $r.State.Input.Buffer | Should -Be 'keep me'
        }
    }
}

Describe 'Reverse search event mapping' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:st = @{
                Height = 14; Width = 60
                Selection = @{ Active = $false; Dragging = $false }
                Autocomplete = @{ Visible = $false }
                ReverseSearch = @{ Active = $false; Query = ''; Index = -1; Match = '' }
            }
        }
    }
    It 'Ctrl+R starts search when not active' {
        InModuleScope PowerGenAI {
            $a = Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=82; Ctrl=$true; Char='' } -State $script:st
            $a.Type | Should -Be 'ReverseSearchStart'
        }
    }
    It 'maps keys to search actions while active' {
        InModuleScope PowerGenAI {
            $script:st.ReverseSearch.Active = $true
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=82; Ctrl=$true; Char='' } -State $script:st).Type | Should -Be 'ReverseSearchNext'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=27; Ctrl=$false; Char='' } -State $script:st).Type | Should -Be 'ReverseSearchCancel'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=13; Ctrl=$false; Char='' } -State $script:st).Type | Should -Be 'ReverseSearchAccept'
            (Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=8; Ctrl=$false; Char='' } -State $script:st).Type | Should -Be 'ReverseSearchBackspace'
            $t = Convert-GenAITuiEvent -RawEvent @{ Kind='Key'; KeyDown=$true; VirtualKey=71; Ctrl=$false; Char='g' } -State $script:st
            $t.Type | Should -Be 'ReverseSearchType'
            $t.Char | Should -Be 'g'
        }
    }
}

Describe 'Reverse search frame rendering' {
    It 'renders the reverse-i-search prompt on the input row' {
        InModuleScope PowerGenAI {
            $st = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 60; Height = 14
                NewWhileScrolled = 0
                Status = ''
                InputPrompt = '> '
                Autocomplete = @{ Visible = $false; Candidates = @(); Selected = 0 }
                ReverseSearch = @{ Active = $true; Query = 'gi'; Index = 2; Match = 'git commit' }
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
            }
            $f = Get-GenAITuiFrame -State $st
            $f.Rows.Count | Should -Be 14
            $f.Rows[-1] | Should -Match 'reverse-i-search'
            $f.Rows[-1] | Should -Match 'git commit'
        }
    }
}
