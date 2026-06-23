BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAITuiVisualLines read-cache' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:S = @{
                Lines = [System.Collections.Generic.List[hashtable]]@(@{ Text = 'alpha'; Color = 'Gray' }, @{ Text = 'beta'; Color = 'Gray' })
                LinesVersion = 0
                VisCache = $null
            }
        }
    }

    It 'returns the cached rows on a second call with no buffer change' {
        InModuleScope PowerGenAI {
            $a = Get-GenAITuiVisualLines -State $script:S -Width 10
            $b = Get-GenAITuiVisualLines -State $script:S -Width 10
            [System.Object]::ReferenceEquals($a, $b) | Should -BeTrue
            $script:S.VisCache.Version | Should -Be 0
            $script:S.VisCache.Width | Should -Be 10
        }
    }

    It 'recomputes when the width changes' {
        InModuleScope PowerGenAI {
            $a = Get-GenAITuiVisualLines -State $script:S -Width 10
            $b = Get-GenAITuiVisualLines -State $script:S -Width 3
            [System.Object]::ReferenceEquals($a, $b) | Should -BeFalse
            $script:S.VisCache.Width | Should -Be 3
        }
    }

    It 'recomputes after LinesVersion bumps and equals a fresh wrap' {
        InModuleScope PowerGenAI {
            [void](Get-GenAITuiVisualLines -State $script:S -Width 10)
            $script:S.Lines.Add(@{ Text = 'gamma'; Color = 'Gray' })
            $script:S.LinesVersion = 1
            $cached = @(Get-GenAITuiVisualLines -State $script:S -Width 10)
            $fresh = @(ConvertTo-GenAITuiVisualLine -Lines $script:S.Lines -Width 10)
            ($cached | ConvertTo-Json -Depth 6) | Should -Be ($fresh | ConvertTo-Json -Depth 6)
        }
    }
}

Describe 'Add-GenAITuiLine bumps LinesVersion' {
    It 'increments LinesVersion on each append' {
        InModuleScope PowerGenAI {
            $s = @{ Lines = [System.Collections.Generic.List[hashtable]]::new(); LinesVersion = 0; VisCache = $null
                    ScrollOffset = 0; Width = 20; NewWhileScrolled = 0
                    Selection = @{ Active = $false; Dragging = $false; Anchor = @{ Line = 0; Char = 0 }; Focus = @{ Line = 0; Char = 0 } }
                    SessionPanel = @{ Visible = $false; Width = 0 } }
            Add-GenAITuiLine -State $s -Text 'x' -Color 'Gray'
            Add-GenAITuiLine -State $s -Text 'y' -Color 'Gray'
            $s.LinesVersion | Should -Be 2
        }
    }
}
