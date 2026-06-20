BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Set-GenAISession list/pin' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sroot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sroot }
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'alpha' -WorkingDir 'C:\a' -Model 'm' -Now '2026-06-01T00:00:00')
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'beta'  -WorkingDir 'C:\b' -Model 'm' -Now '2026-06-02T00:00:00')
            $script:genAIActiveSession = $null
        }
    }
    It 'registers the session command' {
        InModuleScope PowerGenAI { $script:GenAISlashCommands.Keys | Should -Contain 'session' }
    }
    It 'lists sessions' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAISession -CommandInput 'list'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'alpha' } -Times 1
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'beta' } -Times 1
        }
    }
    It 'pins a session' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAISession -CommandInput 'pin alpha'
            (Import-GenAISession -Name 'alpha').Pinned | Should -BeTrue
        }
    }
    It 'unpins a session' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAISession -CommandInput 'pin alpha'
            Set-GenAISession -CommandInput 'unpin alpha'
            (Import-GenAISession -Name 'alpha').Pinned | Should -BeFalse
        }
    }
    It 'warns on an unknown subcommand' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAISession -CommandInput 'frobnicate'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Unknown|usage|Usage' } -Times 1
        }
    }
}
Describe 'Set-GenAISession new/switch' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sroot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sroot }
            Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            $script:genAIActiveSession = $null
            $script:genAIChatHistory = @()
            $script:genAIActiveModel = 'm0'; $script:genAIActiveRole = $null; $script:genAIProvider = $null
            $script:genAISessionWorkingDir = $null
        }
    }
    It 'new creates and activates a session bound to the given path' {
        InModuleScope PowerGenAI {
            $p = (Get-Item $TestDrive).FullName
            Set-GenAISession -CommandInput "new demo `"$p`""
            $script:genAIActiveSession.Name | Should -Be 'demo'
            $script:genAISessionWorkingDir | Should -Be $p
            @($script:genAIChatHistory).Count | Should -Be 0
            (Import-GenAISession -Name 'demo') | Should -Not -BeNullOrEmpty
        }
    }
    It 'switch saves the current conversation and restores the target' {
        InModuleScope PowerGenAI {
            $p = (Get-Item $TestDrive).FullName
            Set-GenAISession -CommandInput "new one `"$p`""
            $script:genAIChatHistory = @(@{ role='user'; content='in one' }, @{ role='assistant'; content='ok' })
            Set-GenAISession -CommandInput "new two `"$p`""        # creating two saves one? no - new just creates+activates
            # explicitly switch back to one and confirm its history came back
            Set-GenAISession -CommandInput 'switch one'
            $script:genAIActiveSession.Name | Should -Be 'one'
            @($script:genAIChatHistory | Where-Object { $_.content -eq 'in one' }).Count | Should -Be 1
        }
    }
    It 'switch to a missing session warns and keeps the current one' {
        InModuleScope PowerGenAI {
            $p = (Get-Item $TestDrive).FullName
            Set-GenAISession -CommandInput "new keep `"$p`""
            Set-GenAISession -CommandInput 'switch ghost'
            $script:genAIActiveSession.Name | Should -Be 'keep'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'ghost|No session' } -Times 1
        }
    }
}

Describe 'Set-GenAISession rename/rm' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sroot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sroot }
            Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            $p = (Get-Item $TestDrive).FullName
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'aaa' -WorkingDir $p -Model 'm' -Now '2026-06-01T00:00:00')
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'bbb' -WorkingDir $p -Model 'm' -Now '2026-06-02T00:00:00')
            $script:genAIActiveSession = Import-GenAISession -Name 'aaa'
            $script:genAIChatHistory = @()
        }
    }
    It 'renames a session' {
        InModuleScope PowerGenAI {
            Set-GenAISession -CommandInput 'rename bbb ccc'
            Import-GenAISession -Name 'bbb' | Should -BeNullOrEmpty
            (Import-GenAISession -Name 'ccc').Name | Should -Be 'ccc'
        }
    }
    It 'renaming the ACTIVE session persists the LIVE conversation under the new name' {
        InModuleScope PowerGenAI {
            # aaa is the active session; put live turns not yet flushed to disk
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'live-turn' }, @{ role = 'assistant'; content = 'live-reply' })
            Set-GenAISession -CommandInput 'rename aaa zzz'
            $script:genAIActiveSession.Name | Should -Be 'zzz'
            Import-GenAISession -Name 'aaa' | Should -BeNullOrEmpty
            $restored = Import-GenAISession -Name 'zzz'
            $restored | Should -Not -BeNullOrEmpty
            @($restored.Messages | Where-Object { $_.content -eq 'live-turn' }).Count | Should -Be 1
        }
    }
    It 'removes a non-active session' {
        InModuleScope PowerGenAI {
            Set-GenAISession -CommandInput 'rm bbb'
            Import-GenAISession -Name 'bbb' | Should -BeNullOrEmpty
            @(Get-GenAISessionList).Count | Should -Be 1
        }
    }
    It 'removing the active session switches to the remaining one' {
        InModuleScope PowerGenAI {
            Set-GenAISession -CommandInput 'rm aaa'   # aaa is active
            Import-GenAISession -Name 'aaa' | Should -BeNullOrEmpty
            $script:genAIActiveSession.Name | Should -Be 'bbb'
        }
    }
    It 'refuses to remove the last session' {
        InModuleScope PowerGenAI {
            Set-GenAISession -CommandInput 'rm bbb'
            Set-GenAISession -CommandInput 'rm aaa'   # would be the last
            @(Get-GenAISessionList).Count | Should -Be 1
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'last|only|cannot' } -Times 1
        }
    }
}

Describe 'Switch-GenAISessionTo rehydrates role/provider' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sroot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sroot }
            Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            # Stub the loaders so no real role files / providers are required.
            Mock Get-GenAIRole { @{ Name = $Name; Description = 'stub'; System = "system for $Name" } }
            Mock Resolve-GenAIProvider { @{ Name = $Name; Kind = 'http' } }
            $script:genAIChatHistory = @()
            $script:genAIActiveModel = 'm0'
            # Pre-seed live state with stale role/provider that must NOT leak through a switch.
            $script:genAIActiveRole = @{ Name = 'stale-role'; System = 'stale' }
            $script:genAIProvider = @{ Name = 'stale-prov'; Kind = 'http' }
            $script:genAIActiveSession = $null
        }
    }
    It 'restores the stored role and provider on switch' {
        InModuleScope PowerGenAI {
            $rec = New-GenAISessionRecord -Name 'withrp' -WorkingDir 'C:\x' -Model 'm1' -Role 'ops-analyst' -Provider 'ollama' -Now '2026-06-01T00:00:00'
            Switch-GenAISessionTo -Session $rec
            $script:genAIActiveRole.Name | Should -Be 'ops-analyst'
            $script:genAIActiveRole.System | Should -Be 'system for ops-analyst'
            $script:genAIProvider.Name | Should -Be 'ollama'
        }
    }
    It 'clears role and provider when the session stored none' {
        InModuleScope PowerGenAI {
            $rec = New-GenAISessionRecord -Name 'norp' -WorkingDir 'C:\x' -Model 'm1' -Role '' -Provider '' -Now '2026-06-01T00:00:00'
            Switch-GenAISessionTo -Session $rec
            $script:genAIActiveRole | Should -BeNullOrEmpty
            $script:genAIProvider | Should -BeNullOrEmpty
        }
    }
    It 'survives a missing role/provider without aborting the switch' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIRole { throw 'no such role' }
            Mock Resolve-GenAIProvider { throw 'no such provider' }
            $rec = New-GenAISessionRecord -Name 'badrp' -WorkingDir 'C:\x' -Model 'm9' -Role 'ghost' -Provider 'ghost' -Now '2026-06-01T00:00:00'
            Switch-GenAISessionTo -Session $rec
            $script:genAIActiveSession.Name | Should -Be 'badrp'
            $script:genAIActiveModel | Should -Be 'm9'
            $script:genAIActiveRole | Should -BeNullOrEmpty
        }
    }
}

Describe 'Set-GenAISession new single-save' {
    It 'saves the new record exactly once (no redundant pre-switch save)' {
        InModuleScope PowerGenAI {
            $script:sroot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sroot }
            Mock Import-GenAIProjectContext { @{ Context = '' } }   # Switch reloads POWERGENAI.md; stub it
            $script:genAIActiveSession = $null                       # no current session -> Save-GenAIActiveSession no-ops
            $script:genAIChatHistory = @()
            Mock Save-GenAISession { $script:__c++ }
            $script:__c = 0
            Set-GenAISession -CommandInput 'new proj C:\' 6>$null
            $script:__c | Should -Be 1
        }
    }
}
Describe 'Set-GenAISession panel subcommand' {
    It 'toggles SessionPanel.Visible and requests a repaint when the TUI is live' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = @{ SessionPanel = @{ Visible = $true; Focused = $false } }
            $script:genAITuiForceRepaint = $false
            Set-GenAISession -CommandInput 'panel' 6>$null
            $script:genAITuiState.SessionPanel.Visible | Should -BeFalse
            $script:genAITuiForceRepaint | Should -BeTrue
            Set-GenAISession -CommandInput 'panel' 6>$null
            $script:genAITuiState.SessionPanel.Visible | Should -BeTrue
        }
    }
    It 'reports TUI-only when no live TUI state is present' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = $null
            { Set-GenAISession -CommandInput 'panel' 6>$null } | Should -Not -Throw
        }
    }
    It 'clears panel focus when hiding the panel' {
        InModuleScope PowerGenAI {
            $script:genAITuiState = @{ SessionPanel = @{ Visible = $true; Focused = $true } }
            $script:genAITuiForceRepaint = $false
            Set-GenAISession -CommandInput 'panel' 6>$null   # hide
            $script:genAITuiState.SessionPanel.Visible | Should -BeFalse
            $script:genAITuiState.SessionPanel.Focused | Should -BeFalse
        }
    }
}
