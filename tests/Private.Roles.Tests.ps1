BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Get-GenAIRole / Get-GenAIRoleList' {
    BeforeEach {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            $script:builtin = Join-Path $TD 'builtin'; $script:user = Join-Path $TD 'user'
            New-Item -ItemType Directory -Path $script:builtin, $script:user -Force | Out-Null
            Set-Content -Path (Join-Path $script:builtin 'alpha.md') -Value @"
---
description: built-in alpha
---
You are alpha.
"@
            Set-Content -Path (Join-Path $script:user 'beta.md') -Value 'You are beta, no frontmatter.'
            Set-Content -Path (Join-Path $script:user 'alpha.md') -Value @"
---
description: user override
---
You are user alpha.
"@
        }
    }
    It 'parses frontmatter description and body' {
        InModuleScope PowerGenAI {
            $r = Get-GenAIRole -Name 'beta' -BuiltinDir $script:builtin -UserDir $script:user
            $r.System | Should -Match 'You are beta'
            $r.Description | Should -Be ''
        }
    }
    It 'user dir wins on a name collision' {
        InModuleScope PowerGenAI {
            $r = Get-GenAIRole -Name 'alpha' -BuiltinDir $script:builtin -UserDir $script:user
            $r.System | Should -Match 'user alpha'
            $r.Description | Should -Be 'user override'
        }
    }
    It 'throws actionably for a missing role' {
        InModuleScope PowerGenAI {
            { Get-GenAIRole -Name 'ghost' -BuiltinDir $script:builtin -UserDir $script:user } | Should -Throw '*ghost*'
        }
    }
    It 'lists merged roles with user precedence' {
        InModuleScope PowerGenAI {
            $list = @(Get-GenAIRoleList -BuiltinDir $script:builtin -UserDir $script:user)
            $list.Count | Should -Be 2
            ($list | Where-Object { $_.Name -eq 'alpha' }).Source | Should -Be 'user'
        }
    }
    It 'tolerates an empty role file without crashing the list' {
        InModuleScope PowerGenAI {
            Set-Content -Path (Join-Path $script:user 'empty.md') -Value ''
            $r = Get-GenAIRole -Name 'empty' -BuiltinDir $script:builtin -UserDir $script:user
            $r.System | Should -Be ''
            { Get-GenAIRoleList -BuiltinDir $script:builtin -UserDir $script:user } | Should -Not -Throw
        }
    }
}

Describe 'Set-GenAIRole (/role)' {
    BeforeEach { InModuleScope PowerGenAI { $script:genAIActiveRole = $null } }
    AfterEach { InModuleScope PowerGenAI { $script:genAIActiveRole = $null } }
    It 'is registered as /role' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.ContainsKey('role') | Should -BeTrue }
    }
    It 'activates a role and clears it with none' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIRole { @{ Name = 'ops-analyst'; Description = 'd'; System = 'sys text' } }
            Mock Write-Host { }
            Set-GenAIRole -CommandInput 'ops-analyst'
            $script:genAIActiveRole.System | Should -Be 'sys text'
            Set-GenAIRole -CommandInput 'none'
            $null -eq $script:genAIActiveRole | Should -BeTrue
        }
    }
    It 'the built-in roles parse' {
        InModuleScope PowerGenAI {
            foreach ($n in @('ops-analyst', 'ps-engineer')) {
                $r = Get-GenAIRole -Name $n
                $r.System.Length | Should -BeGreaterThan 50
                $r.Description.Length | Should -BeGreaterThan 5
            }
        }
    }
}

Describe 'save/load round-trips the active role' {
    It 'persists the role name and restores it' {
        InModuleScope PowerGenAI -Parameters @{ TD = $TestDrive } {
            param($TD)
            Mock Get-GenAIConversationPath { $TD }
            Mock Write-Host { }
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'q' }, @{ role = 'assistant'; content = 'a' })
            $script:genAIActiveRole = @{ Name = 'ops-analyst'; System = 'sys' }
            Save-GenAIConversation -CommandInput 'roletest'
            $script:genAIActiveRole = $null
            $script:genAIChatHistory = @()
            Mock Get-GenAIRole { @{ Name = 'ops-analyst'; Description = 'd'; System = 'sys' } }
            Import-GenAIConversation -CommandInput 'roletest'
            $script:genAIChatHistory.Count | Should -Be 2
            $script:genAIActiveRole.Name | Should -Be 'ops-analyst'
        }
    }
}
