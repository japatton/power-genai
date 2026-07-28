BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Initialize-GenAIMemoryRepo' {
    BeforeEach { $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) }

    It 'creates a usable repo at the memory root and reports true' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Initialize-GenAIMemoryRepo -Root $R | Should -BeTrue
            Test-Path -LiteralPath (Join-Path (Get-GenAIMemoryPath -Scope root -Root $R) '.git\HEAD') | Should -BeTrue
        }
    }
    It 'writes a .gitignore excluding the recall-stats sidecar' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Initialize-GenAIMemoryRepo -Root $R | Out-Null
            $gi = Join-Path (Get-GenAIMemoryPath -Scope root -Root $R) '.gitignore'
            (Get-Content -LiteralPath $gi -Raw) | Should -Match '\.recall-stats\.json'
        }
    }
    It 'is idempotent and does not rewrite an existing .gitignore' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Initialize-GenAIMemoryRepo -Root $R | Out-Null
            $gi = Join-Path (Get-GenAIMemoryPath -Scope root -Root $R) '.gitignore'
            Set-Content -LiteralPath $gi -Value ".recall-stats.json`nmy-own-rule" -Encoding UTF8
            Initialize-GenAIMemoryRepo -Root $R | Should -BeTrue
            (Get-Content -LiteralPath $gi -Raw) | Should -Match 'my-own-rule'
        }
    }
    It 'returns false and does not throw when the repo is unsupported' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Test-GenAIGitRepo { @{ Supported = $false; Reason = 'unsupported object format' } }
            { Initialize-GenAIMemoryRepo -Root $R } | Should -Not -Throw
            Initialize-GenAIMemoryRepo -Root $R | Should -BeFalse
        }
    }
    It 'returns false and does not throw when init fails' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Initialize-GenAIGitRepo { throw 'disk on fire' }
            { Initialize-GenAIMemoryRepo -Root $R } | Should -Not -Throw
            Initialize-GenAIMemoryRepo -Root $R | Should -BeFalse
        }
    }
}
