BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Add-GenAITuiPanelBackground' {
    It 'returns the row unchanged when BgCode is empty' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $row = "$e[96mhi$e[0m"
            Add-GenAITuiPanelBackground -Row $row -BgCode '' | Should -BeExactly $row
        }
    }
    It 'opens the background, re-asserts it after each reset, and closes' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $row = "$e[96mAB$e[0m$e[90mCD$e[0m"
            $out = Add-GenAITuiPanelBackground -Row $row -BgCode '48;2;14;59;59'
            $out | Should -BeExactly "$e[48;2;14;59;59m$e[96mAB$e[0m$e[48;2;14;59;59m$e[90mCD$e[0m$e[48;2;14;59;59m$e[0m"
        }
    }
    It 'leaves the foreground sequences and visible text intact' {
        InModuleScope PowerGenAI {
            $e = [char]27
            $row = "$e[96mPowerGenAI$e[0m"
            $out = Add-GenAITuiPanelBackground -Row $row -BgCode '40'
            $out | Should -Match ([regex]::Escape("$e[96mPowerGenAI"))
            ($out -replace "$e\[[0-9;]*m", '') | Should -Be 'PowerGenAI'
        }
    }
}
