BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Write-GenAIOutput' {
    Context 'classic / non-TUI (the test default)' {
        BeforeEach { InModuleScope PowerGenAI { $script:genAITuiActive = $false; $script:genAITuiState = $null } }
        It 'writes a single line via Write-Host with the given color' {
            InModuleScope PowerGenAI {
                Mock Write-Host { }
                Write-GenAIOutput -Text 'hello' -Color 'Cyan'
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq 'hello' -and $ForegroundColor -eq 'Cyan' }
            }
        }
        It 'defaults the color to Gray' {
            InModuleScope PowerGenAI {
                Mock Write-Host { }
                Write-GenAIOutput -Text 'x'
                Should -Invoke Write-Host -ParameterFilter { $ForegroundColor -eq 'Gray' }
            }
        }
        It 'splits a multi-line string into one Write-Host per line' {
            InModuleScope PowerGenAI {
                Mock Write-Host { }
                Write-GenAIOutput -Text "a`nb`nc" -Color 'Gray'
                Should -Invoke Write-Host -Times 3 -Exactly
            }
        }
        It 'still emits a blank line for empty text' {
            InModuleScope PowerGenAI {
                Mock Write-Host { }
                Write-GenAIOutput -Text ''
                Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -eq '' }
            }
        }
    }
    Context 'TUI active' {
        It 'appends each line to the live state and renders once' {
            InModuleScope PowerGenAI {
                $script:genAITuiActive = $true
                $script:genAITuiState = @{
                    Lines = [System.Collections.Generic.List[hashtable]]::new()
                    ScrollOffset = 0; NewWhileScrolled = 0; Width = 40; Height = 10
                    Selection = @{ Active = $false; Dragging = $false; Anchor = @{Line=0;Char=0}; Focus = @{Line=0;Char=0} }
                }
                $script:genAITuiPrevRows = @()
                Mock Get-GenAITuiFrame { @{ Rows = @('r'); CursorCol = 1 } }
                Mock Invoke-GenAITuiRender { @('r') }
                try {
                    Write-GenAIOutput -Text "line one`nline two" -Color 'Green'
                    $script:genAITuiState.Lines.Count | Should -Be 2
                    $script:genAITuiState.Lines[0].Text | Should -Be 'line one'
                    $script:genAITuiState.Lines[1].Color | Should -Be 'Green'
                    Should -Invoke Invoke-GenAITuiRender -Times 1 -Exactly
                } finally { $script:genAITuiActive = $false; $script:genAITuiState = $null }
            }
        }
    }
}
