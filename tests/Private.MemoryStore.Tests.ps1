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
