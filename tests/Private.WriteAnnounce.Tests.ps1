BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAIWriteAnnounce' {
    It 'announces an update to an existing file with its line count' {
        InModuleScope PowerGenAI {
            $s = Format-GenAIWriteAnnounce -Path 'Public/Thing.ps1' -Existed $true -Lines 42
            $s | Should -Be ('  ' + [char]0x25CF + ' Update(Public/Thing.ps1) ' + [char]0x00B7 + ' 42 lines')
        }
    }
    It 'announces a new file as Write' {
        InModuleScope PowerGenAI {
            Format-GenAIWriteAnnounce -Path 'a.txt' -Existed $false -Lines 3 |
                Should -Be ('  ' + [char]0x25CF + ' Write(a.txt) ' + [char]0x00B7 + ' 3 lines')
        }
    }
    It 'omits the line tail when the count is unknown' {
        InModuleScope PowerGenAI {
            Format-GenAIWriteAnnounce -Path 'b.txt' -Existed $true -Lines 0 |
                Should -Be ('  ' + [char]0x25CF + ' Update(b.txt)')
        }
    }
}
