BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

# The two units that close the stored-vs-derived name hole: ONE place computes a memory's file path
# (so a guard and a write cannot disagree about which file is at stake), and ONE place reads whoever
# already occupies it.
Describe 'Resolve-GenAIMemoryFilePath' {
    BeforeEach {
        InModuleScope PowerGenAI { $script:oRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) }
    }

    It 'returns exactly the path Save-GenAIMemory writes to' {
        InModuleScope PowerGenAI {
            $written = Save-GenAIMemory -Root $script:oRoot -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'ascii-fact'; Description = 'd'; Type = 'project'; Triggers = @()
                Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'b'
            }
            $resolved = Resolve-GenAIMemoryFilePath -Name 'ascii-fact' -Scope workspace -WorkingDir 'C:\w' -Root $script:oRoot
            $resolved | Should -Be $written
        }
    }
    It 'resolves the LEGACY ascii spelling when only that file exists on disk' {
        InModuleScope PowerGenAI {
            $dir = Get-GenAIMemoryPath -Scope workspace -WorkingDir 'C:\w' -Root $script:oRoot
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $legacy = Join-Path $dir 'caf-notes.md'
            Set-Content -LiteralPath $legacy -Value 'placeholder' -Encoding UTF8
            # 'cafe-notes' with an accent sanitized to 'caf-notes' before the Unicode change.
            (Resolve-GenAIMemoryFilePath -Name "caf$([char]0xE9)-notes" -Scope workspace -WorkingDir 'C:\w' -Root $script:oRoot) |
                Should -Be $legacy
        }
    }
    It 'resolves the modern unicode spelling when no legacy file exists' {
        InModuleScope PowerGenAI {
            $name = "caf$([char]0xE9)-notes"
            $p = Resolve-GenAIMemoryFilePath -Name $name -Scope workspace -WorkingDir 'C:\w' -Root $script:oRoot
            [IO.Path]::GetFileName($p) | Should -Be ($name + '.md')
        }
    }
    It 'is scope-qualified: global and workspace resolve to different files' {
        InModuleScope PowerGenAI {
            $g = Resolve-GenAIMemoryFilePath -Name 'same-name' -Scope global -WorkingDir 'C:\w' -Root $script:oRoot
            $w = Resolve-GenAIMemoryFilePath -Name 'same-name' -Scope workspace -WorkingDir 'C:\w' -Root $script:oRoot
            $g | Should -Not -Be $w
        }
    }
}

Describe 'Get-GenAIMemoryOccupant' {
    BeforeEach {
        InModuleScope PowerGenAI { $script:oRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) }
    }

    It 'returns null when nothing occupies the write path' {
        InModuleScope PowerGenAI {
            Get-GenAIMemoryOccupant -Name 'nobody-home' -Scope workspace -WorkingDir 'C:\w' -Root $script:oRoot |
                Should -BeNullOrEmpty
        }
    }
    It 'returns the parsed record, tagged with the scope and its path' {
        InModuleScope PowerGenAI {
            $p = Save-GenAIMemory -Root $script:oRoot -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'occupied'; Description = 'd'; Type = 'project'; Triggers = @()
                Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'the body'
            }
            $o = Get-GenAIMemoryOccupant -Name 'occupied' -Scope workspace -WorkingDir 'C:\w' -Root $script:oRoot
            $o.Name   | Should -Be 'occupied'
            $o.Body   | Should -Be 'the body'
            $o.Source | Should -Be 'human'
            $o.Scope  | Should -Be 'workspace'
            $o.Path   | Should -Be $p
        }
    }
    It 'finds the occupant reachable ONLY through the legacy ascii fallback' {
        InModuleScope PowerGenAI {
            $dir = Get-GenAIMemoryPath -Scope workspace -WorkingDir 'C:\w' -Root $script:oRoot
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            (ConvertTo-GenAIMemoryFile -Memory @{
                Name = 'caf-notes'; Description = 'd'; Type = 'project'; Triggers = @()
                Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'legacy body'
            }) | Set-Content -LiteralPath (Join-Path $dir 'caf-notes.md') -Encoding UTF8

            $o = Get-GenAIMemoryOccupant -Name "caf$([char]0xE9)-notes" -Scope workspace -WorkingDir 'C:\w' -Root $script:oRoot
            $o | Should -Not -BeNullOrEmpty
            $o.Body   | Should -Be 'legacy body'
            $o.Source | Should -Be 'human'
        }
    }
    It 'reports a present-but-unparseable file as a human occupant, the safer default' {
        InModuleScope PowerGenAI {
            $dir = Get-GenAIMemoryPath -Scope workspace -WorkingDir 'C:\w' -Root $script:oRoot
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $dir 'garbled.md') -Value 'not frontmatter at all' -Encoding UTF8

            $o = Get-GenAIMemoryOccupant -Name 'garbled' -Scope workspace -WorkingDir 'C:\w' -Root $script:oRoot
            $o | Should -Not -BeNullOrEmpty
            $o.Source     | Should -Be 'human'
            $o.Unreadable | Should -BeTrue
        }
    }
    It 'is scope-qualified: a global fact does not occupy the workspace write path' {
        InModuleScope PowerGenAI {
            Save-GenAIMemory -Root $script:oRoot -Scope global -WorkingDir 'C:\w' -Memory @{
                Name = 'shared-name'; Description = 'd'; Type = 'user'; Triggers = @()
                Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'global body'
            } | Out-Null
            Get-GenAIMemoryOccupant -Name 'shared-name' -Scope workspace -WorkingDir 'C:\w' -Root $script:oRoot |
                Should -BeNullOrEmpty
        }
    }
}
