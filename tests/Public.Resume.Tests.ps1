BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe '/resume command' {
    It 'registers the resume command' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('resume') | Should -BeTrue
            $script:GenAISlashCommands['resume'].Type | Should -Be 'Action'
        }
    }

    It 'lists the saved conversations with no argument' {
        $dir = Join-Path $TestDrive 'list'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $d 'alpha.json') -Value '{}' -Encoding UTF8
            Set-Content -LiteralPath (Join-Path $d 'bravo.json') -Value '{}' -Encoding UTF8
            Mock Get-GenAIConversationPath { Join-Path $d '_x.json' }
            Mock Write-Host {}

            Resume-GenAIConversation -CommandInput ''

            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Recent conversations:' }
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'alpha' }
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'bravo' }
        }
    }

    It 'reports no saved conversations when the directory is empty' {
        $dir = Join-Path $TestDrive 'empty'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            Mock Get-GenAIConversationPath { Join-Path $d '_x.json' }
            Mock Write-Host {}

            Resume-GenAIConversation -CommandInput ''

            Should -Invoke Write-Host -ParameterFilter { $Object -match 'No saved conversations' }
        }
    }

    It 'resumes the Nth conversation by invoking the load action' {
        $dir = Join-Path $TestDrive 'pick'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            # Create with deterministic ordering: 'first' newest, 'second' older.
            Set-Content -LiteralPath (Join-Path $d 'second.json') -Value '{}' -Encoding UTF8
            (Get-Item (Join-Path $d 'second.json')).LastWriteTime = (Get-Date).AddMinutes(-10)
            Set-Content -LiteralPath (Join-Path $d 'first.json') -Value '{}' -Encoding UTF8
            (Get-Item (Join-Path $d 'first.json')).LastWriteTime = (Get-Date)
            Mock Get-GenAIConversationPath { Join-Path $d '_x.json' }

            $savedLoad = $script:GenAISlashCommands['load']
            $script:resumeLoaded = $null
            $script:GenAISlashCommands['load'] = @{ Action = { param($n) $script:resumeLoaded = $n }; Description = 'x'; Type = 'Action' }
            try {
                Resume-GenAIConversation -CommandInput '2'
                $script:resumeLoaded | Should -Be 'second'
            } finally {
                $script:GenAISlashCommands['load'] = $savedLoad
                Remove-Variable -Name resumeLoaded -Scope Script -ErrorAction SilentlyContinue
            }
        }
    }

    It 'warns and does not load when the number is out of range' {
        $dir = Join-Path $TestDrive 'range'
        InModuleScope PowerGenAI -Parameters @{ d = $dir } {
            param($d)
            New-Item -ItemType Directory -Path $d -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $d 'only.json') -Value '{}' -Encoding UTF8
            Mock Get-GenAIConversationPath { Join-Path $d '_x.json' }
            Mock Write-Host {}

            $savedLoad = $script:GenAISlashCommands['load']
            $script:resumeLoaded = $null
            $script:GenAISlashCommands['load'] = @{ Action = { param($n) $script:resumeLoaded = $n }; Description = 'x'; Type = 'Action' }
            try {
                Resume-GenAIConversation -CommandInput '99'
                $script:resumeLoaded | Should -BeNullOrEmpty
                Should -Invoke Write-Host -ParameterFilter { $Object -match 'between 1 and' }
            } finally {
                $script:GenAISlashCommands['load'] = $savedLoad
                Remove-Variable -Name resumeLoaded -Scope Script -ErrorAction SilentlyContinue
            }
        }
    }
}
