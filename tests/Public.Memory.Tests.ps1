BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Set-GenAIMemory (/memory)' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $script:genAISessionWorkingDir = 'C:\w'
            Save-GenAIMemory -Root $R -Scope global -Memory @{
                Name = 'human-fact'; Description = 'written by me'; Type = 'user'
                Triggers = @('pref'); Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'body one'
            } | Out-Null
            Save-GenAIMemory -Root $R -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'ai-fact'; Description = 'proposed by the model'; Type = 'project'
                Triggers = @('build'); Source = 'distilled'; Created = 'c'; Updated = 'u'; Body = 'body two'
            } | Out-Null
        }
    }
    It 'registers the memory slash command' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('memory') | Should -BeTrue
            $script:GenAISlashCommands['memory'].Type | Should -Be 'Action'
        }
    }
    It 'lists both memories and shows their source (provenance is visible)' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Set-GenAIMemory -CommandInput '' -Root $R
            $joined = $out -join "`n"
            $joined | Should -Match 'human-fact'
            $joined | Should -Match 'ai-fact'
            $joined | Should -Match 'distilled'
            # 'human' must appear as the rendered SOURCE column, not merely as a substring of the
            # 'human-fact' name - the row's own trailing column is Source, so require it as the
            # last token on the human-fact row (would fail if the source column were dropped).
            $humanFactRow = $out | Where-Object { $_ -match 'human-fact' } | Select-Object -First 1
            $humanFactRow | Should -Match '\bhuman\s*$'
        }
    }
    It 'shows one memory body by name' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Set-GenAIMemory -CommandInput 'show human-fact' -Root $R
            ($out -join "`n") | Should -Match 'body one'
        }
    }
    It 'searches names, descriptions, triggers, and bodies' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Set-GenAIMemory -CommandInput 'search body two' -Root $R
            $joined = $out -join "`n"
            $joined | Should -Match 'ai-fact'
            $joined | Should -Not -Match 'human-fact'
        }
    }
    It 'removes on a y confirm and refreshes the cache' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAIMemory -CommandInput 'rm human-fact' -Root $R
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w' | Where-Object { $_.Name -eq 'human-fact' }).Count | Should -Be 0
            $script:GenAIMemoryIndex | Should -Not -Match 'human-fact'
        }
    }
    It 'keeps the memory when the confirm is declined' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            Mock Read-GenAIPrompt { 'n' }
            Set-GenAIMemory -CommandInput 'rm human-fact' -Root $R
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w' | Where-Object { $_.Name -eq 'human-fact' }).Count | Should -Be 1
        }
    }
    It 'promotes a workspace memory to global, preserving its content and refreshing the cache' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            Set-GenAIMemory -CommandInput 'promote ai-fact' -Root $R
            $m = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w' | Where-Object { $_.Name -eq 'ai-fact' })
            $m.Count     | Should -Be 1
            $m[0].Scope  | Should -Be 'global'
            $m[0].Body   | Should -Be 'body two'
            $m[0].Source | Should -Be 'distilled'
            $cached = @($script:GenAIMemory | Where-Object { $_.Name -eq 'ai-fact' })
            $cached.Count    | Should -Be 1
            $cached[0].Scope | Should -Be 'global'
        }
    }
    It 'demotes a global memory to workspace, preserving its content and refreshing the cache' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            Set-GenAIMemory -CommandInput 'demote human-fact' -Root $R
            $m = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w' | Where-Object { $_.Name -eq 'human-fact' })
            $m.Count     | Should -Be 1
            $m[0].Scope  | Should -Be 'workspace'
            $m[0].Body   | Should -Be 'body one'
            $m[0].Source | Should -Be 'human'
            $cached = @($script:GenAIMemory | Where-Object { $_.Name -eq 'human-fact' })
            $cached.Count    | Should -Be 1
            $cached[0].Scope | Should -Be 'workspace'
        }
    }
    It 'rm deletes the exact scope named in the confirm prompt when the same name exists in both scopes' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemory -Root $R -Scope global -Memory @{
                Name = 'dup'; Description = ''; Type = 'user'; Triggers = @()
                Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'global body'
            } | Out-Null
            Save-GenAIMemory -Root $R -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'dup'; Description = ''; Type = 'project'; Triggers = @()
                Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'workspace body'
            } | Out-Null
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Mock Read-GenAIPrompt { 'y' }
            Set-GenAIMemory -CommandInput 'rm dup' -Root $R
            ($out -join "`n") | Should -Match 'global scope'
            $remaining = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w' | Where-Object { $_.Name -eq 'dup' })
            $remaining.Count    | Should -Be 1
            $remaining[0].Scope | Should -Be 'workspace'
            $remaining[0].Body  | Should -Be 'workspace body'
        }
    }
    It 'promote does not report success and leaves both copies when the source delete fails' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Mock Remove-Item { } -ParameterFilter { $LiteralPath -like '*ai-fact*' }
            Set-GenAIMemory -CommandInput 'promote ai-fact' -Root $R
            $joined = $out -join "`n"
            $joined | Should -Not -Match "Moved 'ai-fact'"
            $joined | Should -Match 'both scopes'
            $copies = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w' | Where-Object { $_.Name -eq 'ai-fact' })
            $copies.Count | Should -Be 2
        }
    }
    It 'reports a helpful message for an unknown name' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Set-GenAIMemory -CommandInput 'show nope' -Root $R
            ($out -join "`n") | Should -Match 'No memory'
        }
    }
}
