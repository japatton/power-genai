BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAITuiAutocomplete' {
    BeforeAll {
        $script:Meta = @{
            model    = @{ Description = 'Switch the active model'; Type = 'Action' }
            models   = @{ Description = 'List models';            Type = 'Action' }
            compact  = @{ Description = 'Summarize history';       Type = 'Action' }
            readme   = @{ Description = 'Repo README prompt';      Type = 'Prompt' }
        }
    }

    Context 'visibility rule' {
        It 'is hidden for an empty buffer' {
            InModuleScope PowerGenAI -Parameters @{ Meta = $script:Meta } {
                param($Meta)
                (Get-GenAITuiAutocomplete -Buffer '' -CommandMeta $Meta).Visible | Should -BeFalse
            }
        }
        It 'is hidden when the buffer does not start with a slash' {
            InModuleScope PowerGenAI -Parameters @{ Meta = $script:Meta } {
                param($Meta)
                (Get-GenAITuiAutocomplete -Buffer 'mod' -CommandMeta $Meta).Visible | Should -BeFalse
            }
        }
        It 'is hidden once the buffer contains a space (command already chosen)' {
            InModuleScope PowerGenAI -Parameters @{ Meta = $script:Meta } {
                param($Meta)
                (Get-GenAITuiAutocomplete -Buffer '/model gpt' -CommandMeta $Meta).Visible | Should -BeFalse
            }
        }
        It 'is hidden when no command matches the partial' {
            InModuleScope PowerGenAI -Parameters @{ Meta = $script:Meta } {
                param($Meta)
                (Get-GenAITuiAutocomplete -Buffer '/zzz' -CommandMeta $Meta).Visible | Should -BeFalse
            }
        }
        It 'is visible (with the full list) for a bare slash' {
            InModuleScope PowerGenAI -Parameters @{ Meta = $script:Meta } {
                param($Meta)
                $r = Get-GenAITuiAutocomplete -Buffer '/' -CommandMeta $Meta
                $r.Visible | Should -BeTrue
                $r.Candidates.Count | Should -BeGreaterThan 0
            }
        }
    }

    Context 'filtering' {
        It 'returns only commands whose name starts with the partial' {
            InModuleScope PowerGenAI -Parameters @{ Meta = $script:Meta } {
                param($Meta)
                $names = (Get-GenAITuiAutocomplete -Buffer '/mod' -CommandMeta $Meta).Candidates.Name
                $names | Should -Be @('model', 'models')
            }
        }
        It 'matches case-insensitively' {
            InModuleScope PowerGenAI -Parameters @{ Meta = $script:Meta } {
                param($Meta)
                $names = (Get-GenAITuiAutocomplete -Buffer '/MOD' -CommandMeta $Meta).Candidates.Name
                $names | Should -Be @('model', 'models')
            }
        }
        It 'sorts candidates by name' {
            InModuleScope PowerGenAI -Parameters @{ Meta = $script:Meta } {
                param($Meta)
                $names = (Get-GenAITuiAutocomplete -Buffer '/' -CommandMeta $Meta).Candidates.Name
                $sorted = $names | Sort-Object
                $names | Should -Be $sorted
            }
        }
        It 'carries the description and type through to each candidate' {
            InModuleScope PowerGenAI -Parameters @{ Meta = $script:Meta } {
                param($Meta)
                $c = (Get-GenAITuiAutocomplete -Buffer '/readme' -CommandMeta $Meta).Candidates[0]
                $c.Name | Should -Be 'readme'
                $c.Description | Should -Be 'Repo README prompt'
                $c.Type | Should -Be 'Prompt'
            }
        }
    }

    Context 'built-in pseudo-commands' {
        It 'includes help/exit/quit even when not in the registry' {
            InModuleScope PowerGenAI {
                $names = (Get-GenAITuiAutocomplete -Buffer '/' -CommandMeta @{}).Candidates.Name
                $names | Should -Contain 'help'
                $names | Should -Contain 'exit'
                $names | Should -Contain 'quit'
            }
        }
        It 'matches built-ins by prefix' {
            InModuleScope PowerGenAI {
                $names = (Get-GenAITuiAutocomplete -Buffer '/ex' -CommandMeta @{}).Candidates.Name
                $names | Should -Be @('exit')
            }
        }
        It 'lets registry metadata override a built-in of the same name' {
            InModuleScope PowerGenAI {
                $meta = @{ help = @{ Description = 'Custom help'; Type = 'Prompt' } }
                $c = (Get-GenAITuiAutocomplete -Buffer '/help' -CommandMeta $meta).Candidates |
                    Where-Object Name -eq 'help'
                $c.Description | Should -Be 'Custom help'
                $c.Type | Should -Be 'Prompt'
            }
        }
    }

    Context 'shape' {
        It 'resets Selected to 0' {
            InModuleScope PowerGenAI -Parameters @{ Meta = $script:Meta } {
                param($Meta)
                (Get-GenAITuiAutocomplete -Buffer '/mod' -CommandMeta $Meta).Selected | Should -Be 0
            }
        }
        It 'returns an empty candidate array (count 0) when hidden' {
            InModuleScope PowerGenAI {
                $r = Get-GenAITuiAutocomplete -Buffer '' -CommandMeta @{}
                @($r.Candidates).Count | Should -Be 0
            }
        }
    }
}

Describe 'Autocomplete wiring through the TUI reducer' {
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
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
            }
            $script:ctx = @{
                History = @()
                CommandNames = @('model', 'models', 'compact')
                CommandMeta = @{
                    model   = @{ Description = 'Switch the active model'; Type = 'Action' }
                    models  = @{ Description = 'List models';            Type = 'Action' }
                    compact = @{ Description = 'Summarize history';       Type = 'Action' }
                }
            }
        }
    }

    It 'EditorKey typing a slash opens the dropdown' {
        InModuleScope PowerGenAI {
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='EditorKey'; Vk=191; Char='/' } -Context $script:ctx
            $r.State.Input.Buffer | Should -Be '/'
            $r.State.Autocomplete.Visible | Should -BeTrue
            $r.State.Autocomplete.Candidates.Count | Should -BeGreaterThan 0
        }
    }

    It 'EditorKey typing narrows the candidate list live' {
        InModuleScope PowerGenAI {
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='EditorKey'; Vk=191; Char='/' } -Context $script:ctx
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='EditorKey'; Vk=77; Char='m' } -Context $script:ctx
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='EditorKey'; Vk=79; Char='o' } -Context $script:ctx
            $r.State.Input.Buffer | Should -Be '/mo'
            $r.State.Autocomplete.Candidates.Name | Should -Be @('model', 'models')
        }
    }

    It 'CompletionMove moves the selection down and clamps at the end' {
        InModuleScope PowerGenAI {
            $script:st.Input.Buffer = '/'
            $script:st.Autocomplete = Get-GenAITuiAutocomplete -Buffer '/' -CommandMeta $script:ctx.CommandMeta
            $count = $script:st.Autocomplete.Candidates.Count
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='CompletionMove'; Dir=1 } -Context $script:ctx
            $r.State.Autocomplete.Selected | Should -Be 1
            1..($count + 5) | ForEach-Object { $r = Update-GenAITuiState -State $r.State -Action @{ Type='CompletionMove'; Dir=1 } -Context $script:ctx }
            $r.State.Autocomplete.Selected | Should -Be ($count - 1)
        }
    }

    It 'CompletionMove clamps at the top' {
        InModuleScope PowerGenAI {
            $script:st.Autocomplete = Get-GenAITuiAutocomplete -Buffer '/' -CommandMeta $script:ctx.CommandMeta
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='CompletionMove'; Dir=-1 } -Context $script:ctx
            $r.State.Autocomplete.Selected | Should -Be 0
        }
    }

    It 'CompletionAccept fills the buffer with the highlighted command and closes the popup' {
        InModuleScope PowerGenAI {
            $script:st.Input.Buffer = '/mo'
            $script:st.Input.Cursor = 3
            $script:st.Autocomplete = Get-GenAITuiAutocomplete -Buffer '/mo' -CommandMeta $script:ctx.CommandMeta
            # candidates: model, models — accept the second
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='CompletionMove'; Dir=1 } -Context $script:ctx
            $r = Update-GenAITuiState -State $r.State -Action @{ Type='CompletionAccept' } -Context $script:ctx
            $r.State.Input.Buffer | Should -Be '/models '
            $r.State.Input.Cursor | Should -Be 8
            $r.State.Autocomplete.Visible | Should -BeFalse
        }
    }

    It 'CompletionDismiss closes the popup without touching the buffer' {
        InModuleScope PowerGenAI {
            $script:st.Input.Buffer = '/mod'
            $script:st.Autocomplete = Get-GenAITuiAutocomplete -Buffer '/mod' -CommandMeta $script:ctx.CommandMeta
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='CompletionDismiss' } -Context $script:ctx
            $r.State.Autocomplete.Visible | Should -BeFalse
            $r.State.Input.Buffer | Should -Be '/mod'
        }
    }

    It 'submitting (EditorKey Enter) hides the popup' {
        InModuleScope PowerGenAI {
            $script:st.Input.Buffer = '/model'
            $script:st.Autocomplete = Get-GenAITuiAutocomplete -Buffer '/model' -CommandMeta $script:ctx.CommandMeta
            $r = Update-GenAITuiState -State $script:st -Action @{ Type='EditorKey'; Vk=13; Char="`r" } -Context $script:ctx
            ($r.Effects | Where-Object Type -eq 'SubmitLine').Text | Should -Be '/model'
            $r.State.Autocomplete.Visible | Should -BeFalse
        }
    }
}

Describe 'Autocomplete dropdown rendering in the frame' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:st = @{
                Lines = [System.Collections.Generic.List[hashtable]]::new()
                ScrollOffset = 0
                Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                Input = @{ Buffer = '/mo'; Cursor = 3; HistoryIndex = 0; Tabbed = $false }
                Width = 60; Height = 14
                NewWhileScrolled = 0
                Status = ''
                InputPrompt = '> '
                Autocomplete = @{ Visible = $false; Candidates = @(); Selected = 0 }
                Header = @{ Version = '2.0.0'; Model = 'm'; Turns = 0; Tokens = 0 }
            }
            $script:meta = @{
                model   = @{ Description = 'Switch the active model'; Type = 'Action' }
                models  = @{ Description = 'List models';            Type = 'Action' }
            }
        }
    }

    It 'keeps exactly Height rows when the popup is visible' {
        InModuleScope PowerGenAI {
            $script:st.Autocomplete = Get-GenAITuiAutocomplete -Buffer '/mo' -CommandMeta $script:meta
            $f = Get-GenAITuiFrame -State $script:st
            $f.Rows.Count | Should -Be 14
        }
    }

    It 'renders the candidate commands above the input row' {
        InModuleScope PowerGenAI {
            $script:st.Autocomplete = Get-GenAITuiAutocomplete -Buffer '/mo' -CommandMeta $script:meta
            $f = Get-GenAITuiFrame -State $script:st
            ($f.Rows -join "`n") | Should -Match '/model'
            ($f.Rows -join "`n") | Should -Match 'Switch the active model'
        }
    }

    It 'highlights the selected candidate with inverse video' {
        InModuleScope PowerGenAI {
            $script:st.Autocomplete = Get-GenAITuiAutocomplete -Buffer '/mo' -CommandMeta $script:meta
            $script:st.Autocomplete.Selected = 1
            $f = Get-GenAITuiFrame -State $script:st
            $esc = [char]27
            $selRow = $f.Rows | Where-Object { $_ -match [regex]::Escape("$esc[7m") -and $_ -match 'models' }
            $selRow | Should -Not -BeNullOrEmpty
        }
    }

    It 'leaves the input row and cursor untouched' {
        InModuleScope PowerGenAI {
            $plain = { param($s) $esc = [char]27; $s -replace "$esc\[[0-9;]*m", '' }
            $script:st.Autocomplete = @{ Visible = $false; Candidates = @(); Selected = 0 }
            $noPopup = Get-GenAITuiFrame -State $script:st
            $script:st.Autocomplete = Get-GenAITuiAutocomplete -Buffer '/mo' -CommandMeta $script:meta
            $withPopup = Get-GenAITuiFrame -State $script:st
            (& $plain $withPopup.Rows[-1]) | Should -Be (& $plain $noPopup.Rows[-1])
            $withPopup.CursorCol | Should -Be $noPopup.CursorCol
        }
    }

    It 'does not render a popup when Autocomplete is absent (back-compat)' {
        InModuleScope PowerGenAI {
            $script:st.Remove('Autocomplete')
            { Get-GenAITuiFrame -State $script:st } | Should -Not -Throw
            $f = Get-GenAITuiFrame -State $script:st
            $f.Rows.Count | Should -Be 14
        }
    }
}

Describe 'Get-GenAITuiAutocomplete deprecated filter' {
    It 'omits deprecated commands from the candidate list' {
        InModuleScope PowerGenAI {
            $meta = @{
                save  = @{ Description = 'Save'; Type = 'Action'; Deprecated = $true }
                model = @{ Description = 'Model'; Type = 'Action' }
            }
            $r = Get-GenAITuiAutocomplete -Buffer '/' -CommandMeta $meta
            $names = @($r.Candidates | ForEach-Object { $_.Name })
            $names | Should -Not -Contain 'save'
            $names | Should -Contain 'model'
        }
    }
}
