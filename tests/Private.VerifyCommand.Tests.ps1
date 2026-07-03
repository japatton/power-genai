BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Invoke-GenAIVerifyCommand (spawns real child pwsh)' {
    It 'reports Passed for a zero exit' {
        InModuleScope PowerGenAI {
            $r = Invoke-GenAIVerifyCommand -Command 'exit 0' -WorkingDir $TestDrive
            $r.Passed | Should -BeTrue; $r.ExitCode | Should -Be 0; $r.TimedOut | Should -BeFalse
        }
    }
    It 'reports not-Passed and the exit code for a nonzero exit' {
        InModuleScope PowerGenAI {
            $r = Invoke-GenAIVerifyCommand -Command 'exit 3' -WorkingDir $TestDrive
            $r.Passed | Should -BeFalse; $r.ExitCode | Should -Be 3; $r.TimedOut | Should -BeFalse
        }
    }
    It 'captures command output' {
        InModuleScope PowerGenAI {
            (Invoke-GenAIVerifyCommand -Command 'Write-Output MARKER_XYZ' -WorkingDir $TestDrive).Output | Should -Match 'MARKER_XYZ'
        }
    }
    It 'times out and kills a long-running command' {
        InModuleScope PowerGenAI {
            $r = Invoke-GenAIVerifyCommand -Command 'Start-Sleep -Seconds 30' -WorkingDir $TestDrive -TimeoutSec 1
            $r.TimedOut | Should -BeTrue; $r.Passed | Should -BeFalse
        }
    }
    It 'tolerates a garbage POWERGENAI_VERIFY_TIMEOUT_SEC (no throw; uses the default)' {
        InModuleScope PowerGenAI {
            $saved = $env:POWERGENAI_VERIFY_TIMEOUT_SEC
            try {
                $env:POWERGENAI_VERIFY_TIMEOUT_SEC = '99999999999'
                $r = Invoke-GenAIVerifyCommand -Command 'exit 0' -WorkingDir $TestDrive
                $r.Passed | Should -BeTrue
            } finally { $env:POWERGENAI_VERIFY_TIMEOUT_SEC = $saved }
        }
    }
}
