BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

# Helper to build an initial editor state, mirroring how the TUI input row seeds it.
function New-State {
    param([string]$Buffer = '', [int]$Cursor = 0, [int]$HistoryIndex = 0, [bool]$Tabbed = $false)
    @{ Buffer = $Buffer; Cursor = $Cursor; HistoryIndex = $HistoryIndex; Tabbed = $Tabbed }
}

Describe 'Step-GenAILineEditor' {

    Context 'printable input' {
        It 'inserts a character at the cursor and advances it' {
            InModuleScope PowerGenAI {
                $s = @{ Buffer = 'ac'; Cursor = 1; HistoryIndex = 0; Tabbed = $false }
                $r = Step-GenAILineEditor -State $s -Vk 0 -Char ([char]'b')
                $r.Buffer | Should -Be 'abc'
                $r.Cursor | Should -Be 2
                $r.Action | Should -Be 'Continue'
            }
        }
        It 'appends at end when cursor is at end' {
            InModuleScope PowerGenAI {
                $s = @{ Buffer = 'hi'; Cursor = 2; HistoryIndex = 0; Tabbed = $false }
                $r = Step-GenAILineEditor -State $s -Vk 0 -Char ([char]'!')
                $r.Buffer | Should -Be 'hi!'
                $r.Cursor | Should -Be 3
            }
        }
    }

    Context 'editing keys' {
        It 'Backspace removes the char before the cursor' {
            InModuleScope PowerGenAI {
                $s = @{ Buffer = 'abc'; Cursor = 2; HistoryIndex = 0; Tabbed = $false }
                $r = Step-GenAILineEditor -State $s -Vk 8 -Char ([char]0)
                $r.Buffer | Should -Be 'ac'
                $r.Cursor | Should -Be 1
            }
        }
        It 'Backspace at start of line is a no-op' {
            InModuleScope PowerGenAI {
                $s = @{ Buffer = 'abc'; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                $r = Step-GenAILineEditor -State $s -Vk 8 -Char ([char]0)
                $r.Buffer | Should -Be 'abc'
                $r.Cursor | Should -Be 0
            }
        }
        It 'Delete removes the char at the cursor' {
            InModuleScope PowerGenAI {
                $s = @{ Buffer = 'abc'; Cursor = 1; HistoryIndex = 0; Tabbed = $false }
                $r = Step-GenAILineEditor -State $s -Vk 46 -Char ([char]0)
                $r.Buffer | Should -Be 'ac'
                $r.Cursor | Should -Be 1
            }
        }
        It 'Delete at end of line is a no-op' {
            InModuleScope PowerGenAI {
                $s = @{ Buffer = 'abc'; Cursor = 3; HistoryIndex = 0; Tabbed = $false }
                $r = Step-GenAILineEditor -State $s -Vk 46 -Char ([char]0)
                $r.Buffer | Should -Be 'abc'
                $r.Cursor | Should -Be 3
            }
        }
    }

    Context 'cursor movement' {
        It 'Left moves the cursor back, clamped at 0' {
            InModuleScope PowerGenAI {
                $s = @{ Buffer = 'ab'; Cursor = 1; HistoryIndex = 0; Tabbed = $false }
                (Step-GenAILineEditor -State $s -Vk 37 -Char ([char]0)).Cursor | Should -Be 0
                $s0 = @{ Buffer = 'ab'; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                (Step-GenAILineEditor -State $s0 -Vk 37 -Char ([char]0)).Cursor | Should -Be 0
            }
        }
        It 'Right moves the cursor forward, clamped at length' {
            InModuleScope PowerGenAI {
                $s = @{ Buffer = 'ab'; Cursor = 1; HistoryIndex = 0; Tabbed = $false }
                (Step-GenAILineEditor -State $s -Vk 39 -Char ([char]0)).Cursor | Should -Be 2
                $sEnd = @{ Buffer = 'ab'; Cursor = 2; HistoryIndex = 0; Tabbed = $false }
                (Step-GenAILineEditor -State $sEnd -Vk 39 -Char ([char]0)).Cursor | Should -Be 2
            }
        }
        It 'Home and End jump to the bounds' {
            InModuleScope PowerGenAI {
                $s = @{ Buffer = 'abcd'; Cursor = 2; HistoryIndex = 0; Tabbed = $false }
                (Step-GenAILineEditor -State $s -Vk 36 -Char ([char]0)).Cursor | Should -Be 0
                (Step-GenAILineEditor -State $s -Vk 35 -Char ([char]0)).Cursor | Should -Be 4
            }
        }
    }

    Context 'submit and clear' {
        It 'Enter signals Submit' {
            InModuleScope PowerGenAI {
                $s = @{ Buffer = 'go'; Cursor = 2; HistoryIndex = 0; Tabbed = $false }
                (Step-GenAILineEditor -State $s -Vk 13 -Char ([char]0)).Action | Should -Be 'Submit'
            }
        }
        It 'Esc clears the line' {
            InModuleScope PowerGenAI {
                $s = @{ Buffer = 'oops'; Cursor = 4; HistoryIndex = 0; Tabbed = $false }
                $r = Step-GenAILineEditor -State $s -Vk 27 -Char ([char]0)
                $r.Buffer | Should -Be ''
                $r.Cursor | Should -Be 0
            }
        }
    }

    Context 'history recall' {
        It 'Up recalls the previous command' {
            InModuleScope PowerGenAI {
                $h = @('/models', '/help')
                $s = @{ Buffer = ''; Cursor = 0; HistoryIndex = 2; Tabbed = $false }   # index == count = "new line"
                $r = Step-GenAILineEditor -State $s -Vk 38 -Char ([char]0) -History $h
                $r.Buffer | Should -Be '/help'
                $r.HistoryIndex | Should -Be 1
                $r.Cursor | Should -Be 5
            }
        }
        It 'Up repeatedly walks back and clamps at the oldest' {
            InModuleScope PowerGenAI {
                $h = @('/models', '/help')
                $s = @{ Buffer = '/help'; Cursor = 5; HistoryIndex = 1; Tabbed = $false }
                $r = Step-GenAILineEditor -State $s -Vk 38 -Char ([char]0) -History $h
                $r.Buffer | Should -Be '/models'
                $r.HistoryIndex | Should -Be 0
                $r2 = Step-GenAILineEditor -State $r -Vk 38 -Char ([char]0) -History $h
                $r2.HistoryIndex | Should -Be 0
                $r2.Buffer | Should -Be '/models'
            }
        }
        It 'Down past the newest history returns to a blank new line' {
            InModuleScope PowerGenAI {
                $h = @('/models', '/help')
                $s = @{ Buffer = '/help'; Cursor = 5; HistoryIndex = 1; Tabbed = $false }
                $r = Step-GenAILineEditor -State $s -Vk 40 -Char ([char]0) -History $h
                $r.HistoryIndex | Should -Be 2
                $r.Buffer | Should -Be ''
                $r.Cursor | Should -Be 0
            }
        }
        It 'Up with empty history is a no-op' {
            InModuleScope PowerGenAI {
                $s = @{ Buffer = ''; Cursor = 0; HistoryIndex = 0; Tabbed = $false }
                $r = Step-GenAILineEditor -State $s -Vk 38 -Char ([char]0) -History @()
                $r.Buffer | Should -Be ''
                $r.HistoryIndex | Should -Be 0
            }
        }
    }

    Context 'tab completion' {
        It 'completes a unique prefix and appends a space' {
            InModuleScope PowerGenAI {
                $s = @{ Buffer = '/mod'; Cursor = 4; HistoryIndex = 0; Tabbed = $false }
                $r = Step-GenAILineEditor -State $s -Vk 9 -Char ([char]0) -CommandNames @('models', 'ping')
                $r.Buffer | Should -Be '/models '
                $r.Action | Should -Be 'Continue'
            }
        }
        It 'fills the common prefix when several match' {
            InModuleScope PowerGenAI {
                $s = @{ Buffer = '/re'; Cursor = 3; HistoryIndex = 0; Tabbed = $false }
                $r = Step-GenAILineEditor -State $s -Vk 9 -Char ([char]0) -CommandNames @('review', 'research', 'reload')
                $r.Buffer | Should -Be '/re'   # common prefix is 're', no growth beyond partial
                $r.Tabbed | Should -BeTrue     # first ambiguous Tab arms the list
            }
        }
        It 'lists matches on the second consecutive ambiguous Tab' {
            InModuleScope PowerGenAI {
                $s = @{ Buffer = '/re'; Cursor = 3; HistoryIndex = 0; Tabbed = $true }
                $r = Step-GenAILineEditor -State $s -Vk 9 -Char ([char]0) -CommandNames @('review', 'research', 'reload')
                $r.Action | Should -Be 'ListMatches'
                ($r.Matches -join ',') | Should -Match 'review'
            }
        }
        It 'does nothing on Tab when the buffer is not a slash-command token' {
            InModuleScope PowerGenAI {
                $s = @{ Buffer = 'hello'; Cursor = 5; HistoryIndex = 0; Tabbed = $false }
                $r = Step-GenAILineEditor -State $s -Vk 9 -Char ([char]0) -CommandNames @('models')
                $r.Buffer | Should -Be 'hello'
                $r.Action | Should -Be 'Continue'
            }
        }
    }
}

Describe 'Step-GenAILineEditor vim integration' {
    # Defined in BeforeAll (run phase) so -Parameters @{ mk = $mk } captures it; a Describe-body
    # assignment is only visible during Pester 5 discovery, not when the It blocks run.
    BeforeAll {
        $mk = { @{ Buffer='abc'; Cursor=1; HistoryIndex=0; Tabbed=$false; VimMode='Insert'
                   PendingOp=''; Pending=''; Count=0; VisualAnchor=-1; Register=''; UndoBuffer=$null; UndoCursor=0 } }
    }

    It 'Esc enters Normal mode (cursor left) when vim is enabled' {
        InModuleScope PowerGenAI -Parameters @{ mk = $mk } { param($mk)
            $r = Step-GenAILineEditor -State (& $mk) -Vk 27 -Char ([char]27) -VimEnabled
            $r.VimMode | Should -Be 'Normal'
            $r.Cursor | Should -Be 0
            $r.Buffer | Should -Be 'abc'
        }
    }
    It 'Esc still clears the line when vim is disabled (unchanged)' {
        InModuleScope PowerGenAI -Parameters @{ mk = $mk } { param($mk)
            $r = Step-GenAILineEditor -State (& $mk) -Vk 27 -Char ([char]27)
            $r.Buffer | Should -Be ''
        }
    }
    It 'delegates printable keys to the vim reducer in Normal mode' {
        InModuleScope PowerGenAI -Parameters @{ mk = $mk } { param($mk)
            $s = & $mk; $s.VimMode = 'Normal'; $s.Cursor = 0
            $r = Step-GenAILineEditor -State $s -Vk 88 -Char 'x' -VimEnabled    # x deletes
            $r.Buffer | Should -Be 'bc'
        }
    }
    It 'inserts normally in Insert mode with vim enabled' {
        InModuleScope PowerGenAI -Parameters @{ mk = $mk } { param($mk)
            $r = Step-GenAILineEditor -State (& $mk) -Vk 90 -Char 'Z' -VimEnabled
            $r.Buffer | Should -Be 'aZbc'
            $r.VimMode | Should -Be 'Insert'
        }
    }
}
