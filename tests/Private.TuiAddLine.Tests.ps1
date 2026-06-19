BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Add-GenAITuiLine segments' {
    It 'stores Segments on the appended line when given' {
        InModuleScope PowerGenAI {
            $st = @{ Lines = [System.Collections.Generic.List[hashtable]]::new(); ScrollOffset = 0; Width = 40
                     Selection = @{ Active = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }; NewWhileScrolled = 0 }
            $segs = @(@{ Text = 'ab'; Color = 'Cyan' }, @{ Text = 'cd'; Color = 'Gray' })
            Add-GenAITuiLine -State $st -Text 'abcd' -Color 'Gray' -Segments $segs
            $st.Lines[0].Text | Should -Be 'abcd'
            @($st.Lines[0].Segments).Count | Should -Be 2
        }
    }
    It 'omits Segments when not provided (back-compat)' {
        InModuleScope PowerGenAI {
            $st = @{ Lines = [System.Collections.Generic.List[hashtable]]::new(); ScrollOffset = 0; Width = 40
                     Selection = @{ Active = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }; NewWhileScrolled = 0 }
            Add-GenAITuiLine -State $st -Text 'plain' -Color 'Gray'
            $st.Lines[0].ContainsKey('Segments') | Should -BeFalse
        }
    }
}
