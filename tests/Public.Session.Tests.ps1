BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    # A session with no provider of its own follows POWERGENAI_PROVIDER, so a developer who has it
    # set would see every "no provider means the gateway" test below fail. Each test that wants it
    # sets it and clears it again.
    $script:savedStartupProvider = $env:POWERGENAI_PROVIDER
    $env:POWERGENAI_PROVIDER = $null
}
AfterAll {
    $env:POWERGENAI_PROVIDER = $script:savedStartupProvider
}
Describe 'Set-GenAISession list/pin' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sroot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sroot }
            # Session activation re-keys the memory store (Switch-GenAISessionTo); redirect the
            # app-data root so no test reads or writes the REAL per-user memory store.
            Mock Get-GenAIAppDataRoot { Join-Path $script:sroot 'appdata' }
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
            # Session activation re-keys the memory store (Switch-GenAISessionTo); redirect the
            # app-data root so no test reads or writes the REAL per-user memory store.
            Mock Get-GenAIAppDataRoot { Join-Path $script:sroot 'appdata' }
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
    It 'picker-new collision loads the existing session instead of overwriting (A1)' {
        InModuleScope PowerGenAI {
            $p = (Get-Item $TestDrive).FullName
            # Seed an existing session 'proj' that already holds a conversation.
            $rec = New-GenAISessionRecord -Name 'proj' -WorkingDir $p -Model 'm' -Now '2026-06-01T00:00:00'
            $rec.Messages = @(@{ role = 'user'; content = 'keep-me' }, @{ role = 'assistant'; content = 'reply' })
            Save-GenAISession -Session $rec
            $script:genAIActiveSession = $null
            $script:genAIChatHistory = @()
            # Drive the SAME create-or-resume path the picker "new" branch uses, with the SAME name.
            New-GenAISessionOrResume -Name 'proj' -Path $p -Model 'm'
            # The on-disk conversation must survive (NOT be clobbered with an empty record) ...
            @((Import-GenAISession -Name 'proj').Messages | Where-Object { $_.content -eq 'keep-me' }).Count | Should -Be 1
            # ... the live history is the resumed one, and the notice says we resumed.
            @($script:genAIChatHistory | Where-Object { $_.content -eq 'keep-me' }).Count | Should -Be 1
            $script:genAIActiveSession.Name | Should -Be 'proj'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'already exists.*resuming' } -Times 1
        }
    }
    It 'create-or-resume creates a fresh session when the name is new (A1)' {
        InModuleScope PowerGenAI {
            $p = (Get-Item $TestDrive).FullName
            $script:genAIActiveSession = $null
            New-GenAISessionOrResume -Name 'brand-new' -Path $p -Model 'm'
            $script:genAIActiveSession.Name | Should -Be 'brand-new'
            (Import-GenAISession -Name 'brand-new') | Should -Not -BeNullOrEmpty
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'already exists.*resuming' } -Times 0
        }
    }
    It 'switch confirmation includes the applied model and provider (A4a)' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIRole { @{ Name = $Name; System = "sys $Name" } }
            Mock Resolve-GenAIProvider { @{ Name = $Name; Kind = 'http' } }
            $p = (Get-Item $TestDrive).FullName
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'withrp' -WorkingDir $p -Model 'gpt-x' -Role 'ops-analyst' -Provider 'ollama' -Now '2026-06-01T00:00:00')
            Set-GenAISession -CommandInput 'switch withrp'
            Should -Invoke Write-Host -ParameterFilter {
                $Object -match 'Switched to session' -and $Object -match 'model gpt-x' -and $Object -match 'provider ollama' -and $Object -match 'role ops-analyst'
            } -Times 1
        }
    }
    It 'switch confirmation omits role when the session stored none (A4a)' {
        InModuleScope PowerGenAI {
            Mock Resolve-GenAIProvider { @{ Name = $Name; Kind = 'http' } }
            $p = (Get-Item $TestDrive).FullName
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'norole' -WorkingDir $p -Model 'gpt-x' -Provider 'ollama' -Now '2026-06-01T00:00:00')
            Set-GenAISession -CommandInput 'switch norole'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Switched to session' -and $Object -notmatch 'role ' } -Times 1
        }
    }
    It 'switch to a session whose WorkingDir is missing warns but still switches (A6a)' {
        InModuleScope PowerGenAI {
            Mock Resolve-GenAIProvider { @{ Name = $Name; Kind = 'http' } }
            $missing = Join-Path $TestDrive 'no-such-dir-xyz'
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'gone' -WorkingDir $missing -Model 'm' -Now '2026-06-01T00:00:00')
            Set-GenAISession -CommandInput 'switch gone'
            $script:genAIActiveSession.Name | Should -Be 'gone'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Working dir' -and $Object -match 'missing' } -Times 1
        }
    }
    It 'switch confirmation uses a clean single separator with no ). seam (A-deferred cosmetic)' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIRole { @{ Name = $Name; System = "sys $Name" } }
            Mock Resolve-GenAIProvider { @{ Name = $Name; Kind = 'http' } }
            $p = (Get-Item $TestDrive).FullName
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'seam' -WorkingDir $p -Model 'gpt-x' -Provider 'ollama' -Now '2026-06-01T00:00:00')
            Set-GenAISession -CommandInput 'switch seam'
            # The old '(dir). - model' seam is gone: one clean ' - ' separator, no period after the ).
            Should -Invoke Write-Host -ParameterFilter { $Object -match '\) - model gpt-x' -and $Object -notmatch '\)\. ' } -Times 1
        }
    }
    It 'switch confirmation renders an empty provider as stark (A-deferred cosmetic)' {
        InModuleScope PowerGenAI {
            $p = (Get-Item $TestDrive).FullName
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'noprovsw' -WorkingDir $p -Model 'gpt-x' -Now '2026-06-01T00:00:00')
            Set-GenAISession -CommandInput 'switch noprovsw'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Switched to session' -and $Object -match 'provider stark' } -Times 1
        }
    }
    It 'switch confirmation names the start-up provider for a session with none of its own' {
        InModuleScope PowerGenAI {
            Mock Resolve-GenAIProvider { @{ Name = $Name; Kind = 'http' } }
            $p = (Get-Item $TestDrive).FullName
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'noprovenv' -WorkingDir $p -Model 'gpt-x' -Now '2026-06-01T00:00:00')
            try {
                $env:POWERGENAI_PROVIDER = 'ollama'
                Set-GenAISession -CommandInput 'switch noprovenv'
            } finally { $env:POWERGENAI_PROVIDER = $null }
            # What it says must be what it did: the notice and the live provider agree.
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Switched to session' -and $Object -match 'provider ollama' } -Times 1
            $script:genAIProvider.Name | Should -Be 'ollama'
        }
    }
}

Describe 'Set-GenAISession rename/rm' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sroot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sroot }
            # Session activation re-keys the memory store (Switch-GenAISessionTo); redirect the
            # app-data root so no test reads or writes the REAL per-user memory store.
            Mock Get-GenAIAppDataRoot { Join-Path $script:sroot 'appdata' }
            Mock Write-Host { }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            # /session rm now confirms via Read-GenAIPrompt (A2); default the answer to 'y' so the
            # pre-existing rm tests (which expect deletion) stay green. A2 tests override per-test.
            Mock Read-GenAIPrompt { 'y' }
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
    It 'rm asks for confirmation and deletes only on y (A2)' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAISession -CommandInput 'rm bbb'
            Should -Invoke Read-GenAIPrompt -ParameterFilter { $Prompt -match "Delete session 'bbb'" } -Times 1
            Import-GenAISession -Name 'bbb' | Should -BeNullOrEmpty
            @(Get-GenAISessionList).Count | Should -Be 1
        }
    }
    It 'rm declined leaves the session intact and prints a cancel notice (A2)' {
        InModuleScope PowerGenAI {
            Mock Read-GenAIPrompt { 'n' }
            Set-GenAISession -CommandInput 'rm bbb'
            Should -Invoke Read-GenAIPrompt -ParameterFilter { $Prompt -match "Delete session 'bbb'" } -Times 1
            (Import-GenAISession -Name 'bbb') | Should -Not -BeNullOrEmpty
            @(Get-GenAISessionList).Count | Should -Be 2
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'cancel' } -Times 1
        }
    }
}

Describe 'Switch-GenAISessionTo rehydrates role/provider' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sroot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sroot }
            # Session activation re-keys the memory store (Switch-GenAISessionTo); redirect the
            # app-data root so no test reads or writes the REAL per-user memory store.
            Mock Get-GenAIAppDataRoot { Join-Path $script:sroot 'appdata' }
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
    It 'the first session of a fresh install keeps the start-up provider' {
        # The bug this pins: Start-GenAIChat resolved POWERGENAI_PROVIDER, then activated a brand-new
        # 'default' session, and activation reset the provider to the gateway because the record had
        # none. The banner said ollama; the first message went to the gateway and failed for a key.
        InModuleScope PowerGenAI {
            $rec = New-GenAISessionRecord -Name 'default' -WorkingDir 'C:\x' -Model 'm1' -Now '2026-06-01T00:00:00'
            try {
                $env:POWERGENAI_PROVIDER = 'ollama'
                Switch-GenAISessionTo -Session $rec
            } finally { $env:POWERGENAI_PROVIDER = $null }
            $script:genAIProvider.Name | Should -Be 'ollama'
        }
    }
    It 'a provider the session chose wins over the start-up provider' {
        InModuleScope PowerGenAI {
            $rec = New-GenAISessionRecord -Name 'own' -WorkingDir 'C:\x' -Model 'm1' -Provider 'claude' -Now '2026-06-01T00:00:00'
            try {
                $env:POWERGENAI_PROVIDER = 'ollama'
                Switch-GenAISessionTo -Session $rec
            } finally { $env:POWERGENAI_PROVIDER = $null }
            $script:genAIProvider.Name | Should -Be 'claude'
        }
    }
    It 'falls back to the gateway, never the previous session, when the start-up provider will not load' {
        InModuleScope PowerGenAI {
            Mock Resolve-GenAIProvider { throw 'POWERGENAI_OPENWEBUI_URL is not set' }
            $rec = New-GenAISessionRecord -Name 'norp2' -WorkingDir 'C:\x' -Model 'm1' -Now '2026-06-01T00:00:00'
            try {
                $env:POWERGENAI_PROVIDER = 'openwebui'
                Switch-GenAISessionTo -Session $rec
            } finally { $env:POWERGENAI_PROVIDER = $null }
            # BeforeEach seeded 'stale-prov' as the live provider; it must not survive.
            $script:genAIProvider | Should -BeNullOrEmpty
        }
    }
    It 'says so when the stored provider will not load, naming the one still in use' {
        InModuleScope PowerGenAI {
            Mock Write-GenAIOutput { }
            Mock Resolve-GenAIProvider { throw 'POWERGENAI_OPENWEBUI_URL is not set' }
            $rec = New-GenAISessionRecord -Name 'badprov' -WorkingDir 'C:\x' -Model 'm1' -Role '' -Provider 'openwebui' -Now '2026-06-01T00:00:00'
            Switch-GenAISessionTo -Session $rec
            Should -Invoke Write-GenAIOutput -Times 1 -Exactly -ParameterFilter {
                $Text -match "provider 'openwebui'" -and $Text -match 'POWERGENAI_OPENWEBUI_URL is not set' -and $Text -match 'Still using stale-prov'
            }
        }
    }
    It 'drops the PREVIOUS project context when the new one cannot be loaded, and says so' {
        InModuleScope PowerGenAI {
            Mock Write-GenAIOutput { }
            Mock Import-GenAIProjectContext { throw 'access denied' }
            $script:genAIProjectContext = 'rules for the OTHER workspace'
            $rec = New-GenAISessionRecord -Name 'ctxfail' -WorkingDir 'C:\x' -Model 'm1' -Role '' -Provider '' -Now '2026-06-01T00:00:00'
            Switch-GenAISessionTo -Session $rec
            $script:genAIProjectContext | Should -BeNullOrEmpty -Because 'an empty context is wrong by omission; the previous workspace''s is wrong by substitution'
            Should -Invoke Write-GenAIOutput -Times 1 -Exactly -ParameterFilter { $Text -match 'POWERGENAI\.md' -and $Text -match 'access denied' }
        }
    }
    It 'empties the memory cache when the re-key fails, rather than keep the previous workspace''s facts' {
        InModuleScope PowerGenAI {
            Mock Write-GenAIOutput { }
            Mock Import-GenAIMemoryStore { throw 'store unreadable' }
            $script:GenAIMemory = @(@{ Name = 'other-workspace-fact' })
            $script:GenAIMemoryIndex = '- other-workspace-fact: a fact from the previous workspace'
            $rec = New-GenAISessionRecord -Name 'memfail' -WorkingDir 'C:\x' -Model 'm1' -Role '' -Provider '' -Now '2026-06-01T00:00:00'
            Switch-GenAISessionTo -Session $rec
            @($script:GenAIMemory).Count | Should -Be 0
            $script:GenAIMemoryIndex | Should -BeNullOrEmpty
            (Get-GenAISystemPrompt) | Should -Not -Match 'other-workspace-fact'
            Should -Invoke Write-GenAIOutput -Times 1 -Exactly -ParameterFilter { $Text -match 'memory' -and $Text -match 'store unreadable' }
        }
    }
    It 'loads the global context and stays quiet when the working dir is on a drive that is gone (<Pref>)' -ForEach @(
        @{ Pref = 'Stop' }, @{ Pref = 'Continue' }
    ) {
        # Join-Path used to error here ("Cannot find drive"), and whether that surfaced depended on
        # the caller's $ErrorActionPreference. An unreachable working dir means "no local file".
        InModuleScope PowerGenAI -Parameters @{ Pref = $Pref } {
            param($Pref)
            Mock Write-GenAIOutput { }
            Mock Import-GenAIProjectContext { @{ Context = "global rules; local=$LocalPath"; Loaded = @(); Truncated = $false } }
            $ErrorActionPreference = $Pref
            $rec = New-GenAISessionRecord -Name 'gone' -WorkingDir 'Q:\unplugged\proj' -Model 'm1' -Role '' -Provider '' -Now '2026-06-01T00:00:00'
            Switch-GenAISessionTo -Session $rec
            $script:genAIProjectContext | Should -Match '^global rules'
            $script:genAIProjectContext | Should -Match 'POWERGENAI\.md$'
            Should -Invoke Write-GenAIOutput -Times 0 -Exactly
        }
    }
    It 'a clean switch prints no warning' {
        InModuleScope PowerGenAI {
            Mock Write-GenAIOutput { }
            $rec = New-GenAISessionRecord -Name 'clean' -WorkingDir 'C:\x' -Model 'm1' -Role 'ops-analyst' -Provider 'ollama' -Now '2026-06-01T00:00:00'
            Switch-GenAISessionTo -Session $rec
            Should -Invoke Write-GenAIOutput -Times 0 -Exactly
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
            # Session activation re-keys the memory store (Switch-GenAISessionTo); redirect the
            # app-data root so no test reads or writes the REAL per-user memory store.
            Mock Get-GenAIAppDataRoot { Join-Path $script:sroot 'appdata' }
            Mock Import-GenAIProjectContext { @{ Context = '' } }   # Switch reloads POWERGENAI.md; stub it
            $script:genAIActiveSession = $null                       # no current session -> Save-GenAIActiveSession no-ops
            $script:genAIChatHistory = @()
            Mock Save-GenAISession { $script:__c++ }
            $script:__c = 0
            Set-GenAISession -CommandInput ('new proj ' + $TestDrive) 6>$null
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

Describe 'Set-GenAISession show' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sroot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sroot }
            # Session activation re-keys the memory store (Switch-GenAISessionTo); redirect the
            # app-data root so no test reads or writes the REAL per-user memory store.
            Mock Get-GenAIAppDataRoot { Join-Path $script:sroot 'appdata' }
            Mock Write-Host { }
            $p = (Get-Item $TestDrive).FullName
            $rec = New-GenAISessionRecord -Name 'alpha' -WorkingDir $p -Model 'gpt-x' -Role 'ops-analyst' -Provider 'ollama' -Now '2026-06-01T00:00:00'
            $rec.Messages = @(@{ role = 'user'; content = 'hi' }, @{ role = 'assistant'; content = 'yo' })
            $rec.Pinned = $true
            Save-GenAISession -Session $rec
            $script:genAIActiveSession = $null
        }
    }
    It 'show <name> prints Name/WorkingDir/Model/Provider/Role/Pinned/Created/LastUsed/message-count' {
        InModuleScope PowerGenAI {
            $p = (Get-Item $TestDrive).FullName
            Set-GenAISession -CommandInput 'show alpha'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'alpha' } -Times 1
            Should -Invoke Write-Host -ParameterFilter { [string]$Object -match [regex]::Escape($p) } -Times 1
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Model' -and $Object -match 'gpt-x' } -Times 1
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Provider' -and $Object -match 'ollama' } -Times 1
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Role' -and $Object -match 'ops-analyst' } -Times 1
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Pinned' } -Times 1
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Created' } -Times 1
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Last' -and $Object -match 'Used|used' } -Times 1
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Messages' -and $Object -match '\b2\b' } -Times 1
        }
    }
    It 'show renders Created/Last used as yyyy-MM-dd HH:mm with a relative age on Last used' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIRelativeTime { '5d ago' }
            Set-GenAISession -CommandInput 'show alpha'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Created:\s+2026-06-01 00:00$' } -Times 1
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Last used:\s+2026-06-01 00:00 \(5d ago\)$' } -Times 1
        }
    }
    It 'show names the start-up provider for a session with none of its own' {
        InModuleScope PowerGenAI {
            Mock Resolve-GenAIProvider { @{ Name = $Name; Kind = 'http' } }
            $p = (Get-Item $TestDrive).FullName
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'bare' -WorkingDir $p -Model 'gpt-x' -Now '2026-06-01T00:00:00')
            Set-GenAISession -CommandInput 'show bare'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Provider' -and $Object -match 'stark' } -Times 1
            try {
                $env:POWERGENAI_PROVIDER = 'ollama'
                Set-GenAISession -CommandInput 'show bare'
            } finally { $env:POWERGENAI_PROVIDER = $null }
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Provider' -and $Object -match 'ollama' } -Times 1
        }
    }
    It 'show renders an empty model as (default)' {
        InModuleScope PowerGenAI {
            $p = (Get-Item $TestDrive).FullName
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'nomodel' -WorkingDir $p -Model '' -Now '2026-06-01T00:00:00')
            Set-GenAISession -CommandInput 'show nomodel'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Model' -and $Object -match '\(default\)' } -Times 1
        }
    }
    It 'show renders an empty provider as stark (default)' {
        InModuleScope PowerGenAI {
            $p = (Get-Item $TestDrive).FullName
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'noprov' -WorkingDir $p -Model 'm' -Now '2026-06-01T00:00:00')
            Set-GenAISession -CommandInput 'show noprov'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Provider' -and $Object -match 'stark' } -Times 1
        }
    }
    It 'show marks a missing working dir with [missing]' {
        InModuleScope PowerGenAI {
            $missing = Join-Path $TestDrive 'no-such-dir-abc'
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'gonedir' -WorkingDir $missing -Model 'm' -Now '2026-06-01T00:00:00')
            Set-GenAISession -CommandInput 'show gonedir'
            Should -Invoke Write-Host -ParameterFilter { $Object -match '\[missing\]' } -Times 1
        }
    }
    It 'show omits the Role line when the session stored no role' {
        InModuleScope PowerGenAI {
            $p = (Get-Item $TestDrive).FullName
            # Name deliberately avoids the substring "role" so the -match filter targets only a Role line.
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'plain' -WorkingDir $p -Model 'm' -Now '2026-06-01T00:00:00')
            Set-GenAISession -CommandInput 'show plain'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Role' } -Times 0
        }
    }
    It 'bare show displays the ACTIVE session' {
        InModuleScope PowerGenAI {
            $script:genAIActiveSession = Import-GenAISession -Name 'alpha'
            Set-GenAISession -CommandInput 'show'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'alpha' } -Times 1
        }
    }
    It 'show on an unknown name warns in the standard not-found style' {
        InModuleScope PowerGenAI {
            Set-GenAISession -CommandInput 'show ghost'
            Should -Invoke Write-Host -ParameterFilter { $Object -match "No session named 'ghost'" } -Times 1
        }
    }
}

Describe 'Set-GenAISession list enrichment' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:sroot = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
            Mock Get-GenAISessionPath { $script:sroot }
            # Session activation re-keys the memory store (Switch-GenAISessionTo); redirect the
            # app-data root so no test reads or writes the REAL per-user memory store.
            Mock Get-GenAIAppDataRoot { Join-Path $script:sroot 'appdata' }
            Mock Write-Host { }
            Save-GenAISession -Session (New-GenAISessionRecord -Name 'alpha' -WorkingDir 'C:\a' -Model 'claude-3-opus' -Now (Get-Date).ToString('o'))
            $script:genAIActiveSession = $null
        }
    }
    It 'list rows include the model and a relative last-used' {
        InModuleScope PowerGenAI {
            Set-GenAISession -CommandInput 'list'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'alpha' -and $Object -match 'claude-3-opus' -and $Object -match 'just now|ago' } -Times 1
        }
    }
    It 'the list footer advertises show' {
        InModuleScope PowerGenAI {
            Set-GenAISession -CommandInput 'list'
            Should -Invoke Write-Host -ParameterFilter { $Object -match '/session list\|show\|new' } -Times 1
        }
    }
}

Describe 'Set-GenAISession verb surfaces advertise show' {
    It 'the unknown-subcommand usage line lists show and panel' {
        InModuleScope PowerGenAI {
            Mock Write-Host { }
            Set-GenAISession -CommandInput 'frobnicate'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'list\|show\|new' -and $Object -match 'panel' } -Times 1
        }
    }
    It 'the registration description lists show' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands['session'].Description | Should -Match 'list\|show\|new'
        }
    }
}
