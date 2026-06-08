BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'GenAI input-history persistence' {
    BeforeEach {
        $script:tmpHist = Join-Path ([System.IO.Path]::GetTempPath()) ('pgaihist_' + [guid]::NewGuid().ToString('N') + '\history.txt')
    }
    AfterEach {
        $d = Split-Path -Parent $script:tmpHist
        if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force }
    }

    Context 'Get-GenAIHistoryPath' {
        It 'returns a history.txt path under a PowerGenAI folder' {
            InModuleScope PowerGenAI {
                $p = Get-GenAIHistoryPath
                $p | Should -Match 'PowerGenAI'
                $p | Should -Match 'history\.txt$'
            }
        }
    }

    Context 'Import-GenAIInputHistory' {
        It 'returns empty for a missing file' {
            InModuleScope PowerGenAI -Parameters @{ P = $script:tmpHist } {
                param($P)
                @(Import-GenAIInputHistory -Path $P).Count | Should -Be 0
            }
        }
        It 'returns the last Max non-empty lines, oldest first' {
            InModuleScope PowerGenAI -Parameters @{ P = $script:tmpHist } {
                param($P)
                New-Item -ItemType Directory -Path (Split-Path -Parent $P) -Force | Out-Null
                Set-Content -LiteralPath $P -Value @('a', '', 'b', 'c', 'd') -Encoding UTF8
                $r = @(Import-GenAIInputHistory -Path $P -Max 2)
                $r.Count | Should -Be 2
                $r[0] | Should -Be 'c'
                $r[1] | Should -Be 'd'
            }
        }
    }

    Context 'Save-GenAIInputHistory' {
        It 'creates the directory and writes the last Max entries' {
            InModuleScope PowerGenAI -Parameters @{ P = $script:tmpHist } {
                param($P)
                Save-GenAIInputHistory -Path $P -History @('one', 'two', 'three') -Max 2
                Test-Path -LiteralPath $P | Should -BeTrue
                $r = @(Get-Content -LiteralPath $P)
                $r.Count | Should -Be 2
                $r[-1] | Should -Be 'three'
            }
        }
    }

    Context 'round-trip' {
        It 'Save then Import preserves the capped list in order' {
            InModuleScope PowerGenAI -Parameters @{ P = $script:tmpHist } {
                param($P)
                Save-GenAIInputHistory -Path $P -History @('/help', '/models', 'hello') -Max 500
                $r = @(Import-GenAIInputHistory -Path $P -Max 500)
                ($r -join ',') | Should -Be '/help,/models,hello'
            }
        }
    }
}
