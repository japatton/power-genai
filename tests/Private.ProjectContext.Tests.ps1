BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Import-GenAIProjectContext' {
    It 'returns null when neither file exists' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $r = Import-GenAIProjectContext -GlobalPath (Join-Path $TD 'none-g.md') -LocalPath (Join-Path $TD 'none-l.md')
            $null -eq $r.Context | Should -BeTrue
            @($r.Loaded).Count | Should -Be 0
        }
    }
    It 'loads global then local, blank-line joined' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $g = Join-Path $TD 'g.md'; $l = Join-Path $TD 'l.md'
            Set-Content -Path $g -Value 'GLOBAL RULES'
            Set-Content -Path $l -Value 'LOCAL RULES'
            $r = Import-GenAIProjectContext -GlobalPath $g -LocalPath $l
            $r.Context | Should -Be ("GLOBAL RULES`n`nLOCAL RULES")
            @($r.Loaded).Count | Should -Be 2
        }
    }
    It 'loads either alone' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $l = Join-Path $TD 'only-l.md'
            Set-Content -Path $l -Value 'LOCAL ONLY'
            $r = Import-GenAIProjectContext -GlobalPath (Join-Path $TD 'no.md') -LocalPath $l
            $r.Context | Should -Be 'LOCAL ONLY'
            @($r.Loaded) | Should -Be @($l)
        }
    }
    It 'caps at 16000 chars with the Truncated flag' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $g = Join-Path $TD 'big.md'
            Set-Content -Path $g -Value ('x' * 20000)
            $r = Import-GenAIProjectContext -GlobalPath $g -LocalPath (Join-Path $TD 'no.md')
            $r.Context.Length | Should -Be 16000
            $r.Truncated | Should -BeTrue
        }
    }
}
