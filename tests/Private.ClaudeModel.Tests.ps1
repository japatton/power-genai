BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:origClaudeModelEnv = $env:POWERGENAI_CLAUDE_MODEL
}
AfterAll {
    if ($null -eq $script:origClaudeModelEnv) {
        Remove-Item Env:\POWERGENAI_CLAUDE_MODEL -ErrorAction SilentlyContinue
    } else {
        $env:POWERGENAI_CLAUDE_MODEL = $script:origClaudeModelEnv
    }
}

Describe 'Resolve-GenAIClaudeModel' {
    BeforeEach { Remove-Item Env:\POWERGENAI_CLAUDE_MODEL -ErrorAction SilentlyContinue }
    AfterEach  { Remove-Item Env:\POWERGENAI_CLAUDE_MODEL -ErrorAction SilentlyContinue }

    It 'returns the first claude-family candidate' {
        InModuleScope PowerGenAI {
            Resolve-GenAIClaudeModel -Candidate @('opus', 'sonnet') | Should -Be 'opus'
        }
    }

    It 'skips a non-claude candidate and takes the next claude-family one' {
        InModuleScope PowerGenAI {
            Resolve-GenAIClaudeModel -Candidate @('gemini-3.1-pro-preview', 'haiku') | Should -Be 'haiku'
        }
    }

    It 'skips empty/null candidates' {
        InModuleScope PowerGenAI {
            Resolve-GenAIClaudeModel -Candidate @($null, '', 'claude-opus-4-8') | Should -Be 'claude-opus-4-8'
        }
    }

    It 'falls back to $env:POWERGENAI_CLAUDE_MODEL when no candidate is claude-family' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_CLAUDE_MODEL = 'opus'
            Resolve-GenAIClaudeModel -Candidate @('gemini-3.1-pro-preview') | Should -Be 'opus'
        }
    }

    It 'lets an in-session claude-family candidate win over the env override' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_CLAUDE_MODEL = 'opus'
            Resolve-GenAIClaudeModel -Candidate @('haiku') | Should -Be 'haiku'
        }
    }

    It 'ignores a non-claude env override and uses the sonnet default' {
        InModuleScope PowerGenAI {
            $env:POWERGENAI_CLAUDE_MODEL = 'gemini-3.1-pro-preview'
            Resolve-GenAIClaudeModel -Candidate @('gemini-3.1-pro-preview') | Should -Be 'sonnet'
        }
    }

    It 'defaults to sonnet when there are no candidates and no env override' {
        InModuleScope PowerGenAI {
            Resolve-GenAIClaudeModel -Candidate @() | Should -Be 'sonnet'
        }
    }
}

Describe 'Test-GenAIClaudeModel' {
    It 'is true for the claude-family aliases' {
        InModuleScope PowerGenAI {
            foreach ($m in @('sonnet', 'opus', 'haiku', 'fable')) { Test-GenAIClaudeModel -Id $m | Should -BeTrue }
        }
    }
    It 'is true for an explicit claude-* id' {
        InModuleScope PowerGenAI { Test-GenAIClaudeModel -Id 'claude-opus-4-8' | Should -BeTrue }
    }
    It 'is false for a non-claude gateway id' {
        InModuleScope PowerGenAI { Test-GenAIClaudeModel -Id 'gemini-3.1-pro-preview' | Should -BeFalse }
    }
    It 'is false for null or blank' {
        InModuleScope PowerGenAI {
            Test-GenAIClaudeModel -Id ''   | Should -BeFalse
            Test-GenAIClaudeModel -Id $null | Should -BeFalse
        }
    }
}
