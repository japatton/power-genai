BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIMemoryPath' {
    It 'defaults to Memory under the app-data root' {
        InModuleScope PowerGenAI {
            Get-GenAIMemoryPath | Should -Be (Join-Path (Get-GenAIAppDataRoot) 'Memory')
        }
    }
    It 'returns the global scope dir' {
        InModuleScope PowerGenAI -Parameters @{ R = $TestDrive } {
            param($R)
            Get-GenAIMemoryPath -Scope global -Root $R | Should -Be (Join-Path $R 'global')
        }
    }
    It 'names the workspace dir from the working dir safe-name' {
        InModuleScope PowerGenAI -Parameters @{ R = $TestDrive } {
            param($R)
            $p = Get-GenAIMemoryPath -Scope workspace -WorkingDir 'C:\dev\power-genai' -Root $R
            $expected = Join-Path (Join-Path $R 'workspaces') (ConvertTo-GenAISessionSafeName -Name 'C:\dev\power-genai')
            $p | Should -Be $expected
        }
    }
    It 'never collides a workspace with the global dir' {
        InModuleScope PowerGenAI -Parameters @{ R = $TestDrive } {
            param($R)
            $g = Get-GenAIMemoryPath -Scope global -Root $R
            $w = Get-GenAIMemoryPath -Scope workspace -WorkingDir 'global' -Root $R
            $w | Should -Not -Be $g
        }
    }
    It 'falls back to the current location when WorkingDir is omitted' {
        InModuleScope PowerGenAI -Parameters @{ R = $TestDrive } {
            param($R)
            # This is the branch the module-load call rides on (no session working dir exists yet at
            # import), and the reason Get-GenAIMemoryPath is not pure. Pin it explicitly.
            $here = Join-Path $R 'cwd-probe'
            New-Item -ItemType Directory -Path $here -Force | Out-Null
            Push-Location -LiteralPath $here
            try {
                $p = Get-GenAIMemoryPath -Scope workspace -Root $R
                $expected = Join-Path (Join-Path $R 'workspaces') (ConvertTo-GenAISessionSafeName -Name (Get-Location).Path)
                $p | Should -Be $expected
                # An explicit -WorkingDir must NOT be the cwd answer, proving the fallback is real.
                Get-GenAIMemoryPath -Scope workspace -WorkingDir 'somewhere-else' -Root $R | Should -Not -Be $p
            } finally { Pop-Location }
        }
    }
    It 'treats an all-whitespace WorkingDir as omitted' {
        InModuleScope PowerGenAI -Parameters @{ R = $TestDrive } {
            param($R)
            Push-Location -LiteralPath $R
            try {
                Get-GenAIMemoryPath -Scope workspace -WorkingDir '   ' -Root $R |
                    Should -Be (Get-GenAIMemoryPath -Scope workspace -Root $R)
            } finally { Pop-Location }
        }
    }
    It 'creates nothing on disk' {
        InModuleScope PowerGenAI -Parameters @{ R = $TestDrive } {
            param($R)
            $p = Get-GenAIMemoryPath -Scope global -Root (Join-Path $R 'mem')
            Test-Path -LiteralPath $p | Should -BeFalse
        }
    }
}

Describe 'Resolve-GenAIMemoryScope' {
    It 'sends user and feedback facts to global' {
        InModuleScope PowerGenAI {
            Resolve-GenAIMemoryScope -Type 'user'     | Should -Be 'global'
            Resolve-GenAIMemoryScope -Type 'feedback' | Should -Be 'global'
        }
    }
    It 'sends project and reference facts to the workspace' {
        InModuleScope PowerGenAI {
            Resolve-GenAIMemoryScope -Type 'project'   | Should -Be 'workspace'
            Resolve-GenAIMemoryScope -Type 'reference' | Should -Be 'workspace'
        }
    }
    It 'lets an explicit override win over the type rule' {
        InModuleScope PowerGenAI {
            Resolve-GenAIMemoryScope -Type 'user'    -Override 'workspace' | Should -Be 'workspace'
            Resolve-GenAIMemoryScope -Type 'project' -Override 'global'    | Should -Be 'global'
        }
    }
    It 'ignores a meaningless override and is case-insensitive on type' {
        InModuleScope PowerGenAI {
            Resolve-GenAIMemoryScope -Type 'user' -Override 'nonsense' | Should -Be 'global'
            Resolve-GenAIMemoryScope -Type 'USER' | Should -Be 'global'
        }
    }
    It 'defaults an unknown type to the workspace' {
        InModuleScope PowerGenAI { Resolve-GenAIMemoryScope -Type 'wat' | Should -Be 'workspace' }
    }
}
