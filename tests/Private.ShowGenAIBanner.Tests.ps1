BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Format-GenAIBanner' {
    It 'renders the original [~_~] mascot, info block, wordmark, version, and tagline (plain)' {
        InModuleScope PowerGenAI {
            $f = Format-GenAIBanner -Model 'gemini-x' -Path 'C:\proj' -Version '9.9.9' -Tagline 'Ready to go.' -UseAnsi $false
            $f.Contains('[~_~]') | Should -BeTrue
            $f.Contains('/| |\') | Should -BeTrue
            $f.Contains('/   \') | Should -BeTrue
            $f | Should -Match 'PowerGenAI'
            $f | Should -Match '9\.9\.9'
            $f | Should -Match 'gemini-x'
            $f | Should -Match 'C:\\proj'
            $f | Should -Match 'Ready to go\.'
        }
    }

    It 'emits no ANSI escape characters when -UseAnsi is false' {
        InModuleScope PowerGenAI {
            $esc = [char]27
            $f = Format-GenAIBanner -Model 'm' -Path 'p' -UseAnsi $false
            $f.Contains($esc) | Should -BeFalse
        }
    }

    It 'emits ANSI colour codes when -UseAnsi is true' {
        InModuleScope PowerGenAI {
            $esc = [char]27
            $f = Format-GenAIBanner -Model 'm' -Path 'p' -UseAnsi $true
            $f.Contains($esc) | Should -BeTrue
        }
    }

    It 'head-truncates a very long path so the block stays tidy' {
        InModuleScope PowerGenAI {
            $long = 'C:\' + ('verylongsegment\' * 12)
            $f = Format-GenAIBanner -Model 'm' -Path $long -UseAnsi $false
            $f | Should -Match '\.\.\.'
        }
    }
}

Describe 'Test-GenAIColorSupported' {
    It 'returns false when the POWERGENAI_NOCOLOR opt-out is set' {
        InModuleScope PowerGenAI {
            $saved = $env:POWERGENAI_NOCOLOR
            try {
                $env:POWERGENAI_NOCOLOR = '1'
                Test-GenAIColorSupported | Should -BeFalse
            } finally {
                if ($null -eq $saved) { Remove-Item Env:\POWERGENAI_NOCOLOR -ErrorAction SilentlyContinue }
                else { $env:POWERGENAI_NOCOLOR = $saved }
            }
        }
    }
}
