#requires -Version 7.0
Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force
Import-PowerGenAIForTest

Describe 'Get-GenAIProfile' {

    BeforeEach {
        $script:savedProfile = [Environment]::GetEnvironmentVariable('POWERGENAI_PROFILE')
        $script:savedAudit   = [Environment]::GetEnvironmentVariable('POWERGENAI_NO_AUDIT')
        [Environment]::SetEnvironmentVariable('POWERGENAI_PROFILE', $null)
        [Environment]::SetEnvironmentVariable('POWERGENAI_NO_AUDIT', $null)
    }
    AfterEach {
        [Environment]::SetEnvironmentVariable('POWERGENAI_PROFILE', $script:savedProfile)
        [Environment]::SetEnvironmentVariable('POWERGENAI_NO_AUDIT', $script:savedAudit)
    }

    It 'defaults to il5 when nothing is set — the shipped posture is unchanged' {
        InModuleScope PowerGenAI {
            $p = Get-GenAIProfile
            $p.Name | Should -Be 'il5'
            $p.ExpectScriptAnalyzer      | Should -BeFalse
            $p.AllowUnsandboxedOnWindows | Should -BeFalse
            $p.AuditRequired             | Should -BeTrue
            $p.EnforceDeployBoundary     | Should -BeTrue
        }
    }

    It 'resolves an UNRECOGNISED value to il5, not to open' {
        InModuleScope PowerGenAI {
            # Fail-safe direction: a typo, a stale value, or someone guessing a profile name must
            # never silently grant relaxations.
            foreach ($v in 'OPEN-ISH', 'dev', 'none', 'true', '1', '') {
                (Get-GenAIProfile -Name $v).Name | Should -Be 'il5' -Because "'$v' is not a known profile"
            }
        }
    }

    It 'accepts open case-insensitively and with surrounding whitespace' {
        InModuleScope PowerGenAI {
            foreach ($v in 'open', 'OPEN', ' Open ') {
                (Get-GenAIProfile -Name $v).Name | Should -Be 'open'
            }
        }
    }

    It 'reads the environment variable when no override is passed' {
        $env:POWERGENAI_PROFILE = 'open'
        InModuleScope PowerGenAI { (Get-GenAIProfile).Name | Should -Be 'open' }
    }

    It 'relaxes ONLY the accreditation artifacts' {
        InModuleScope PowerGenAI {
            $o = Get-GenAIProfile -Name 'open'
            $o.ExpectScriptAnalyzer      | Should -BeTrue
            $o.AllowUnsandboxedOnWindows | Should -BeTrue
            $o.AuditRequired             | Should -BeFalse
            $o.EnforceDeployBoundary     | Should -BeFalse
        }
    }

    It 'keeps every operator-protecting invariant identical in BOTH profiles' {
        InModuleScope PowerGenAI {
            # These protect the person at the keyboard, not the accreditation, so no profile may
            # relax them. If a future change flips one of these, this test is the argument it has to
            # win first.
            foreach ($name in 'il5', 'open') {
                $p = Get-GenAIProfile -Name $name
                $p.RequireWriteConfirm     | Should -BeTrue -Because "$name must still confirm before writing"
                $p.NeverExecuteModelOutput | Should -BeTrue -Because "$name must never pipe model output into /run"
                $p.RequireStaticPreflight  | Should -BeTrue -Because "$name must still validate before the gauntlet executes"
                $p.ProtectHumanMemory      | Should -BeTrue -Because "$name must never overwrite a human-authored fact"
            }
        }
    }
}

Describe 'Profile effects on the gauntlet' {

    BeforeEach {
        $script:saved = @{}
        foreach ($n in 'POWERGENAI_PROFILE','POWERGENAI_ENABLE_GAUNTLET','POWERGENAI_GAUNTLET_DEV_UNSANDBOXED','POWERGENAI_NO_AUDIT') {
            $script:saved[$n] = [Environment]::GetEnvironmentVariable($n)
            [Environment]::SetEnvironmentVariable($n, $null)
        }
    }
    AfterEach { foreach ($n in $script:saved.Keys) { [Environment]::SetEnvironmentVariable($n, $script:saved[$n]) } }

    It 'the open profile does NOT remove the dev backend opt-in, only where it is allowed' {
        $env:POWERGENAI_PROFILE = 'open'
        $env:POWERGENAI_ENABLE_GAUNTLET = '1'
        InModuleScope PowerGenAI {
            # No POWERGENAI_GAUNTLET_DEV_UNSANDBOXED: must still refuse, on every platform.
            $b = Test-GenAIGauntletBackend -Backend 'dev-unsandboxed'
            $b.Qualified | Should -BeFalse
            $b.Reason | Should -Match 'POWERGENAI_GAUNTLET_DEV_UNSANDBOXED=1'
        }
    }

    It 'the il5 profile refuses the dev backend on Windows and names the profile in the reason' -Skip:(-not $IsWindows) {
        $env:POWERGENAI_ENABLE_GAUNTLET = '1'
        $env:POWERGENAI_GAUNTLET_DEV_UNSANDBOXED = '1'
        InModuleScope PowerGenAI {
            $b = Test-GenAIGauntletBackend -Backend 'dev-unsandboxed'
            $b.Qualified | Should -BeFalse
            $b.Reason | Should -Match 'il5 profile'
        }
    }

    It 'the open profile permits the dev backend on Windows once opted in' -Skip:(-not $IsWindows) {
        $env:POWERGENAI_PROFILE = 'open'
        $env:POWERGENAI_ENABLE_GAUNTLET = '1'
        $env:POWERGENAI_GAUNTLET_DEV_UNSANDBOXED = '1'
        InModuleScope PowerGenAI {
            $b = Test-GenAIGauntletBackend -Backend 'dev-unsandboxed'
            $b.Qualified | Should -BeTrue
            $b.Reason | Should -Match 'NO ISOLATION'
        }
    }

    It 'gates 1 and 2 are unaffected by the profile' {
        $env:POWERGENAI_PROFILE = 'open'
        InModuleScope PowerGenAI {
            (Test-GenAIGauntletBackend).Reason | Should -Match 'POWERGENAI_ENABLE_GAUNTLET is not set'
        }
    }

    It 'audit can be switched off under open, and CANNOT under il5' {
        $env:POWERGENAI_NO_AUDIT = '1'
        InModuleScope PowerGenAI {
            $il5 = Join-Path $TestDrive 'il5root'
            Add-GenAIGauntletAuditRecord -Root $il5 -Record @{ event = 'kept' }
            Test-Path -LiteralPath (Join-Path $il5 'Logs\gauntlet-audit.jsonl') | Should -BeTrue `
                -Because 'a control that an environment variable can switch off is not a control'
        }
        $env:POWERGENAI_PROFILE = 'open'
        InModuleScope PowerGenAI {
            $open = Join-Path $TestDrive 'openroot'
            Add-GenAIGauntletAuditRecord -Root $open -Record @{ event = 'skipped' }
            Test-Path -LiteralPath (Join-Path $open 'Logs\gauntlet-audit.jsonl') | Should -BeFalse
        }
    }

    It 'warns about a missing PSScriptAnalyzer under open, and stays silent under il5' {
        InModuleScope PowerGenAI {
            Mock Get-Module { $null } -ParameterFilter { $ListAvailable -and $Name -eq 'PSScriptAnalyzer' }
            $quiet = Test-GenAIGauntletScript -Source 'Get-ChildItem'
            ($quiet.Warnings -join ' ') | Should -Not -Match 'PSScriptAnalyzer'
        }
        $env:POWERGENAI_PROFILE = 'open'
        InModuleScope PowerGenAI {
            Mock Get-Module { $null } -ParameterFilter { $ListAvailable -and $Name -eq 'PSScriptAnalyzer' }
            $loud = Test-GenAIGauntletScript -Source 'Get-ChildItem'
            ($loud.Warnings -join ' ') | Should -Match 'PSScriptAnalyzer is not installed'
            $loud.Refused | Should -BeNullOrEmpty -Because 'a missing optional gate is a warning, not a refusal'
        }
    }
}
