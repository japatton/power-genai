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

    # THE structural property that closed this whole bug class: the write and every guard compute the
    # path with ONE function, so they cannot disagree about which file is at stake. Asserted directly
    # and over every shape that has ever diverged - a plain name, a non-ASCII name, a name reachable
    # only through the legacy fallback, and the other scope - rather than left to be implied by the
    # behavioural tests.
    It 'returns exactly the path Save-GenAIMemory writes to (<label>)' -ForEach @(
        @{ label = 'ascii';        Name = 'ascii-fact';                 Scope = 'workspace'; Legacy = $null }
        @{ label = 'non-ascii';    Name = "caf$([char]0xE9)-notes";     Scope = 'workspace'; Legacy = $null }
        @{ label = 'legacy-file';  Name = "caf$([char]0xE9)-notes";     Scope = 'workspace'; Legacy = 'caf-notes.md' }
        @{ label = 'global scope'; Name = 'global-fact';                Scope = 'global';    Legacy = $null }
        @{ label = 'mixed case';   Name = 'Coffee Preference';          Scope = 'workspace'; Legacy = $null }
    ) {
        InModuleScope PowerGenAI -Parameters @{ N = $Name; S = $Scope; L = $Legacy } {
            param($N, $S, $L)
            if ($L) {
                $dir = Get-GenAIMemoryPath -Scope $S -WorkingDir 'C:\w' -Root $script:oRoot
                New-Item -ItemType Directory -Path $dir -Force | Out-Null
                Set-Content -LiteralPath (Join-Path $dir $L) -Value 'placeholder' -Encoding UTF8
            }
            # Resolved BEFORE the write, so the assertion covers the guard's ordering too: a guard
            # always resolves against a store that does not yet contain the file being written.
            $resolved = Resolve-GenAIMemoryFilePath -Name $N -Scope $S -WorkingDir 'C:\w' -Root $script:oRoot
            $written = Save-GenAIMemory -Root $script:oRoot -Scope $S -WorkingDir 'C:\w' -Memory @{
                Name = $N; Description = 'd'; Type = $(if ($S -eq 'global') { 'user' } else { 'project' })
                Triggers = @(); Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'b'
            }
            $written  | Should -Be $resolved
            # And again afterwards, so a second save of the same name cannot drift onto another file.
            (Resolve-GenAIMemoryFilePath -Name $N -Scope $S -WorkingDir 'C:\w' -Root $script:oRoot) | Should -Be $written
            Test-Path -LiteralPath $written -PathType Leaf | Should -BeTrue
        }
    }
    It 'Save-GenAIMemory computes its path ONLY through this function' {
        InModuleScope PowerGenAI {
            # The behavioural assertions above only diverge when the legacy fallback applies, so a
            # bypass that happens to compute the same path for ordinary names would slip past them.
            # This pins the STRUCTURE instead: the write must take its path from this function's
            # answer, whatever that answer is. Redirect it somewhere unrelated and the write must
            # follow - a Save-GenAIMemory that resolved its own path would land elsewhere.
            $script:oSpyPath = Join-Path $script:oRoot 'redirected/somewhere-else.md'
            Mock Resolve-GenAIMemoryFilePath { $script:oSpyPath }
            $written = Save-GenAIMemory -Root $script:oRoot -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'spy-fact'; Description = 'd'; Type = 'project'; Triggers = @()
                Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'b'
            }
            Should -Invoke Resolve-GenAIMemoryFilePath -Times 1 -Exactly -ParameterFilter {
                $Name -eq 'spy-fact' -and $Scope -eq 'workspace'
            }
            $written | Should -Be $script:oSpyPath
            Test-Path -LiteralPath $script:oSpyPath -PathType Leaf | Should -BeTrue
        }
    }
    It 'Get-GenAIMemoryOccupant reads the path ONLY through this function' {
        InModuleScope PowerGenAI {
            # The other half of the shared-value property: the guard must inspect whatever file this
            # function names, so guard and write cannot diverge even if this function changes.
            $script:oSpyPath = Join-Path $script:oRoot 'redirected/guard-target.md'
            New-Item -ItemType Directory -Path (Split-Path $script:oSpyPath -Parent) -Force | Out-Null
            (ConvertTo-GenAIMemoryFile -Memory @{
                Name = 'unrelated-name'; Description = 'd'; Type = 'project'; Triggers = @()
                Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'REDIRECTED-BODY'
            }) | Set-Content -LiteralPath $script:oSpyPath -Encoding UTF8
            Mock Resolve-GenAIMemoryFilePath { $script:oSpyPath }
            $o = Get-GenAIMemoryOccupant -Name 'anything-at-all' -Scope workspace -WorkingDir 'C:\w' -Root $script:oRoot
            $o.Body | Should -Be 'REDIRECTED-BODY'
            $o.Path | Should -Be $script:oSpyPath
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
