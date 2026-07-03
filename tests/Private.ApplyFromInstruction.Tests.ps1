BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Invoke-GenAIApplyFromInstruction' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:genAITuiState = $null
            Mock Write-Host { }
            Mock Get-GenAIApplyContext { @{ TreePaths = @('a.ps1'); Files = @() } }
            Mock Build-GenAIApplyMessages { @(@{ role = 'user'; content = 'x' }) }
            Mock Invoke-GenAIBuildCall { '{"files":[{"path":"a.ps1","content":"# hi"}]}' }
            Mock ConvertFrom-GenAIApplyResponse { @([pscustomobject]@{ Path = 'a.ps1'; Content = '# hi' }) }
            Mock Get-GenAIApplyCritique { '' }
            Mock Test-GenAIApplyPowerShell { @{ Ok = $true; Errors = @() } }
            Mock Get-GenAIGitDiffLine { @('+ # hi') }
            Mock Format-GenAIGitDiffLine { @([pscustomobject]@{ Text = '+ # hi'; Color = 'Green' }) }
            Mock Test-GenAIGitRepo { @{ IsRepo = $true } }
            Mock Write-GenAIApplyChangeSet { @('a.ps1') }
        }
    }
    It 'returns applied and writes on y' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'y' }
            $r = Invoke-GenAIApplyFromInstruction -Instruction 'do it' -WorkingDir $TestDrive -Model 'm'
            $r.Outcome | Should -Be 'applied'; $r.Written | Should -Contain 'a.ps1'
            Should -Invoke Write-GenAIApplyChangeSet -Times 1
        }
    }
    It 'returns skip on s and writes nothing' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 's' }
            (Invoke-GenAIApplyFromInstruction -Instruction 'x' -WorkingDir $TestDrive -Model 'm').Outcome | Should -Be 'skip'
            Should -Invoke Write-GenAIApplyChangeSet -Times 0
        }
    }
    It 'returns decline on N' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'n' }
            (Invoke-GenAIApplyFromInstruction -Instruction 'x' -WorkingDir $TestDrive -Model 'm').Outcome | Should -Be 'decline'
        }
    }
    It 'returns error when generation throws' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { throw 'boom' }
            Mock Read-GenAIPrompt { 'y' }
            (Invoke-GenAIApplyFromInstruction -Instruction 'x' -WorkingDir $TestDrive -Model 'm').Outcome | Should -Be 'error'
        }
    }
    It 'returns gatefail on a PS syntax error' {
        InModuleScope PowerGenAI {
            Mock Test-GenAIApplyPowerShell { @{ Ok = $false; Errors = @('bad') } }
            Mock Read-GenAIPrompt { 'y' }
            (Invoke-GenAIApplyFromInstruction -Instruction 'x' -WorkingDir $TestDrive -Model 'm').Outcome | Should -Be 'gatefail'
            Should -Invoke Write-GenAIApplyChangeSet -Times 0
        }
    }
    It 'returns nochanges when the model produces no files' {
        InModuleScope PowerGenAI {
            Mock ConvertFrom-GenAIApplyResponse { @() }
            Mock Read-GenAIPrompt { 'y' }
            (Invoke-GenAIApplyFromInstruction -Instruction 'x' -WorkingDir $TestDrive -Model 'm').Outcome | Should -Be 'nochanges'
        }
    }
}
