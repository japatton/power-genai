BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest

    New-Item -ItemType Directory -Path (Join-Path $TestDrive 'Public') | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $TestDrive 'Private') | Out-Null
    Set-Content -LiteralPath (Join-Path $TestDrive 'Public/Foo.ps1') -Value 'x'
    Set-Content -LiteralPath (Join-Path $TestDrive 'Public/Bar.ps1') -Value 'y'
    Set-Content -LiteralPath (Join-Path $TestDrive 'readme.md') -Value 'z'
    $script:TD = $TestDrive
}

Describe 'Get-GenAITuiPathComplete' {
    It 'is hidden when there is no @token before the cursor' {
        InModuleScope PowerGenAI -Parameters @{ Td = $script:TD } {
            param($Td)
            (Get-GenAITuiPathComplete -Buffer 'no token here' -Cursor 13 -BaseDir $Td).Visible | Should -BeFalse
        }
    }
    It 'is hidden with an empty BaseDir (keeps the reducer pure when no cwd given)' {
        InModuleScope PowerGenAI {
            (Get-GenAITuiPathComplete -Buffer 'see @' -Cursor 5 -BaseDir '').Visible | Should -BeFalse
        }
    }
    It 'lists directory entries for a bare @, directories first' {
        InModuleScope PowerGenAI -Parameters @{ Td = $script:TD } {
            param($Td)
            $r = Get-GenAITuiPathComplete -Buffer 'see @' -Cursor 5 -BaseDir $Td
            $r.Visible | Should -BeTrue
            $r.Kind | Should -Be 'path'
            $r.Candidates[0].Name | Should -Be 'Private/'   # dirs sort before files
            ($r.Candidates.Name) | Should -Contain 'readme.md'
        }
    }
    It 'filters by the leaf prefix and reports the @-token start index' {
        InModuleScope PowerGenAI -Parameters @{ Td = $script:TD } {
            param($Td)
            $r = Get-GenAITuiPathComplete -Buffer 'x @Pub' -Cursor 6 -BaseDir $Td
            $r.Candidates.Count | Should -Be 1
            $r.Candidates[0].Name | Should -Be 'Public/'
            $r.Candidates[0].Insert | Should -Be '@Public/'
            $r.TokenStart | Should -Be 2   # the '@' is at index 2
        }
    }
    It 'drills into a subdirectory when the partial ends with a slash' {
        InModuleScope PowerGenAI -Parameters @{ Td = $script:TD } {
            param($Td)
            $r = Get-GenAITuiPathComplete -Buffer '@Public/' -Cursor 8 -BaseDir $Td
            ($r.Candidates.Name | Sort-Object) | Should -Be @('Bar.ps1', 'Foo.ps1')
            ($r.Candidates | Where-Object Name -eq 'Bar.ps1').Insert | Should -Be '@Public/Bar.ps1 '
        }
    }
    It 'is hidden when nothing matches the leaf' {
        InModuleScope PowerGenAI -Parameters @{ Td = $script:TD } {
            param($Td)
            (Get-GenAITuiPathComplete -Buffer '@zzz' -Cursor 4 -BaseDir $Td).Visible | Should -BeFalse
        }
    }
}

Describe '@-path completion through the reducer' {
    BeforeEach {
        InModuleScope PowerGenAI -Parameters @{ Td = $script:TD } {
            param($Td)
            $script:st = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                Width = 60; Height = 14
                NewWhileScrolled = 0
                Status = ''
                Autocomplete = @{ Visible = $false; Candidates = @(); Selected = 0 }
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
            }
            $script:ctx = @{ History = @(); CommandNames = @(); CommandMeta = @{}; Cwd = $Td }
        }
    }

    It 'opens the @-path dropdown as the user types a path' {
        InModuleScope PowerGenAI {
            # type '@'
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='EditorKey'; Vk=50; Char='@' } -Context $script:ctx
            $r.State.Autocomplete.Visible | Should -BeTrue
            $r.State.Autocomplete.Kind | Should -Be 'path'
        }
    }

    It 'accepting a directory inserts the path and re-opens to drill in' {
        InModuleScope PowerGenAI {
            $script:st.Input.Buffer = 'x @Pub'
            $script:st.Input.Cursor = 6
            $script:st.Autocomplete = Get-GenAITuiPathComplete -Buffer 'x @Pub' -Cursor 6 -BaseDir $script:ctx.Cwd
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='CompletionAccept' } -Context $script:ctx
            $r.State.Input.Buffer | Should -Be 'x @Public/'
            $r.State.Input.Cursor | Should -Be 10
            $r.State.Autocomplete.Visible | Should -BeTrue   # directory -> drilled in
            ($r.State.Autocomplete.Candidates.Name | Sort-Object) | Should -Be @('Bar.ps1', 'Foo.ps1')
        }
    }

    It 'accepting a file inserts the path with a trailing space and closes the dropdown' {
        InModuleScope PowerGenAI {
            $script:st.Input.Buffer = 'x @Public/Ba'
            $script:st.Input.Cursor = 12
            $script:st.Autocomplete = Get-GenAITuiPathComplete -Buffer 'x @Public/Ba' -Cursor 12 -BaseDir $script:ctx.Cwd
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='CompletionAccept' } -Context $script:ctx
            $r.State.Input.Buffer | Should -Be 'x @Public/Bar.ps1 '
            $r.State.Autocomplete.Visible | Should -BeFalse
        }
    }
}
