BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIEditorState' {
    It 'returns a fresh Insert-mode state with all fields' {
        InModuleScope PowerGenAI {
            $s = Get-GenAIEditorState -HistoryIndex 7
            $s.Buffer | Should -Be ''
            $s.Cursor | Should -Be 0
            $s.HistoryIndex | Should -Be 7
            $s.Tabbed | Should -BeFalse
            $s.VimMode | Should -Be 'Insert'
            $s.PendingOp | Should -Be ''
            $s.Pending | Should -Be ''
            $s.Count | Should -Be 0
            $s.VisualAnchor | Should -Be -1
            $s.Register | Should -Be ''
            $s.UndoCursor | Should -Be 0
        }
    }
}

Describe 'Get-GenAIEditorNext' {
    It 'copies state fields and drops Action/Matches' {
        InModuleScope PowerGenAI {
            $from = @{ Buffer = 'hi'; Cursor = 2; HistoryIndex = 1; Tabbed = $false; VimMode = 'Normal'
                       PendingOp = ''; Pending = ''; Count = 0; VisualAnchor = -1; Register = ''
                       UndoBuffer = $null; UndoCursor = 0; Action = 'Continue'; Matches = @('x') }
            $n = Get-GenAIEditorNext -From $from
            $n.Buffer | Should -Be 'hi'
            $n.VimMode | Should -Be 'Normal'
            $n.ContainsKey('Action') | Should -BeFalse
            $n.ContainsKey('Matches') | Should -BeFalse
        }
    }
}

Describe 'Test-GenAITruthy' {
    It 'treats 1/true/yes/on as true (case-insensitive)' {
        InModuleScope PowerGenAI {
            foreach ($v in '1','true','TRUE','yes','On') { Test-GenAITruthy -Value $v | Should -BeTrue }
        }
    }
    It 'treats everything else as false' {
        InModuleScope PowerGenAI {
            foreach ($v in '0','false','','no','maybe',$null) { Test-GenAITruthy -Value $v | Should -BeFalse }
        }
    }
}
