BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Save-GenAIMemory / Import-GenAIMemory' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    }

    It 'writes a global memory into the global dir as safe-name.md' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $p = Save-GenAIMemory -Root $R -Scope global -Memory @{
                Name = 'My Fact!'; Description = 'd'; Type = 'user'; Triggers = @('t')
                Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'b'
            }
            # ConvertTo-GenAISessionSafeName: 'My Fact!' -> 'My-Fact' (illegal chars -> '-', then trimmed)
            $p | Should -Be (Join-Path (Join-Path $R 'global') 'My-Fact.md')
            Test-Path -LiteralPath $p | Should -BeTrue
        }
    }
    It 'writes a workspace memory under the workspaces safe-dir' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $p = Save-GenAIMemory -Root $R -Scope workspace -WorkingDir 'C:\dev\proj' -Memory @{
                Name = 'f'; Type = 'project'; Source = 'human'; Triggers = @(); Body = 'b'
            }
            $safe = ConvertTo-GenAISessionSafeName -Name 'C:\dev\proj'
            $p | Should -Be (Join-Path (Join-Path (Join-Path $R 'workspaces') $safe) 'f.md')
            Test-Path -LiteralPath $p | Should -BeTrue
        }
    }
    It 'round-trips a saved memory through Import-GenAIMemory' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $p = Save-GenAIMemory -Root $R -Scope global -Memory @{
                Name = 'rt'; Description = 'desc'; Type = 'feedback'; Triggers = @('a', 'b')
                Source = 'distilled'; Created = 'c1'; Updated = 'u1'; Body = "two`nlines"
            }
            $m = Import-GenAIMemory -Path $p
            $m.Name   | Should -Be 'rt'
            $m.Type   | Should -Be 'feedback'
            $m.Source | Should -Be 'distilled'
            $m.Body   | Should -Be "two`nlines"
            $m.Path   | Should -Be $p
            ($m.Triggers -join ',') | Should -Be 'a,b'
        }
    }
    It 'overwrites the same name rather than duplicating it' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $base = @{ Name = 'dup'; Type = 'user'; Source = 'human'; Triggers = @() }
            Save-GenAIMemory -Root $R -Scope global -Memory ($base + @{ Body = 'first' })  | Out-Null
            Save-GenAIMemory -Root $R -Scope global -Memory ($base + @{ Body = 'second' }) | Out-Null
            $files = @(Get-ChildItem (Join-Path $R 'global') -Filter '*.md')
            $files.Count | Should -Be 1
            (Import-GenAIMemory -Path $files[0].FullName).Body | Should -Be 'second'
        }
    }
    It 'returns $null for a missing file and for an invalid one' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Import-GenAIMemory -Path (Join-Path $R 'nope.md') | Should -BeNullOrEmpty
            New-Item -ItemType Directory -Path $R -Force | Out-Null
            $bad = Join-Path $R 'bad.md'
            Set-Content -LiteralPath $bad -Value 'no frontmatter here' -Encoding UTF8
            Import-GenAIMemory -Path $bad | Should -BeNullOrEmpty
        }
    }
}

Describe 'Get-GenAIMemoryList / Remove-GenAIMemory' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    }

    It 'returns an empty array when the store does not exist' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $null -eq $l | Should -BeFalse
            $l.Count | Should -Be 0
        }
    }
    It 'merges global and the given workspace, tagging Scope, sorted by name' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemory -Root $R -Scope global -Memory @{ Name = 'zeta'; Type = 'user'; Source = 'human'; Triggers = @(); Body = 'g' } | Out-Null
            Save-GenAIMemory -Root $R -Scope workspace -WorkingDir 'C:\w' -Memory @{ Name = 'alpha'; Type = 'project'; Source = 'human'; Triggers = @(); Body = 'w' } | Out-Null
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l.Count | Should -Be 2
            $l[0].Name | Should -Be 'alpha'
            $l[0].Scope | Should -Be 'workspace'
            $l[1].Name | Should -Be 'zeta'
            $l[1].Scope | Should -Be 'global'
        }
    }
    It 'excludes memories belonging to a different workspace' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemory -Root $R -Scope workspace -WorkingDir 'C:\one' -Memory @{ Name = 'only-one'; Type = 'project'; Source = 'human'; Triggers = @(); Body = 'x' } | Out-Null
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\two').Count | Should -Be 0
        }
    }
    It 'skips a malformed file instead of failing the whole listing' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemory -Root $R -Scope global -Memory @{ Name = 'good'; Type = 'user'; Source = 'human'; Triggers = @(); Body = 'ok' } | Out-Null
            Set-Content -LiteralPath (Join-Path (Join-Path $R 'global') 'broken.md') -Value 'garbage' -Encoding UTF8
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l.Count | Should -Be 1
            $l[0].Name | Should -Be 'good'
        }
    }
    It 'removes by name from either scope and reports whether it deleted anything' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemory -Root $R -Scope global -Memory @{ Name = 'gone'; Type = 'user'; Source = 'human'; Triggers = @(); Body = 'x' } | Out-Null
            Remove-GenAIMemory -Root $R -Name 'gone' -WorkingDir 'C:\w' | Should -BeTrue
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w').Count | Should -Be 0
            Remove-GenAIMemory -Root $R -Name 'never-existed' -WorkingDir 'C:\w' | Should -BeFalse
        }
    }
}
