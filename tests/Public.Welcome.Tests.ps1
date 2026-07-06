BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe '/welcome command' {
    It 'is registered' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('welcome') | Should -BeTrue }
    }
    It 'renders the capability overview' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = $null            # force the plain-text (Write-Host) branch
            $script:shown = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $script:shown.Add([string]$Object) }
            Show-GenAIWelcome -CommandInput ''
            ($script:shown -join "`n") | Should -Match 'Welcome to PowerGenAI'
            ($script:shown -join "`n") | Should -Match '/help for the full list'
        }
    }
}
