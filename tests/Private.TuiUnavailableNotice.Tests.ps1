BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Show-GenAITuiUnavailableNotice' {
    It 'prints guidance that names the console requirement and the -Prompt escape hatch' {
        InModuleScope PowerGenAI {
            $script:emitted = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $script:emitted.Add([string]$Object) }
            Show-GenAITuiUnavailableNotice
            $all = ($script:emitted -join "`n")
            $all | Should -Match '-Prompt'
            $all | Should -Match 'POWERGENAI_NOCOLOR'
        }
    }
    It 'returns nothing' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            (Show-GenAITuiUnavailableNotice) | Should -BeNullOrEmpty
        }
    }
}
