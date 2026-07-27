BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'New-GenAIMemory (/remember)' {
    BeforeEach { $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) }
    It 'registers the remember slash command' {
        InModuleScope PowerGenAI {
            $script:GenAISlashCommands.ContainsKey('remember') | Should -BeTrue
            $script:GenAISlashCommands['remember'].Type | Should -Be 'Action'
        }
    }
    It 'writes a project fact to the workspace scope by default' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'The suite needs Pester 5 not 6' -Root $R
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l.Count | Should -Be 1
            $l[0].Scope  | Should -Be 'workspace'
            $l[0].Type   | Should -Be 'project'
            $l[0].Source | Should -Be 'human'
            $l[0].Body   | Should -Be 'The suite needs Pester 5 not 6'
        }
    }
    It 'sends a user-type fact to the global scope (type-driven default)' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput '--type user I prefer pros and cons lists' -Root $R
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l[0].Scope | Should -Be 'global'
            $l[0].Type  | Should -Be 'user'
            $l[0].Body  | Should -Be 'I prefer pros and cons lists'
        }
    }
    It 'honours an explicit --global override on a project fact' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput '--global Forgejo is the canonical git host' -Root $R
            (@(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w'))[0].Scope | Should -Be 'global'
        }
    }
    It 'derives a safe lowercased name and a description' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'Pester 5 is required. Six breaks discovery.' -Root $R
            $m = (@(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w'))[0]
            $m.Name        | Should -Match '^[a-z0-9-]+$'
            $m.Description | Should -Be 'Pester 5 is required.'
        }
    }
    It 'refuses empty input without writing anything' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput '   ' -Root $R
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w').Count | Should -Be 0
        }
    }
    It 'refreshes the cache so the new fact is in the standing prompt immediately' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'Cache invalidation works' -Root $R
            $script:GenAIMemoryIndex | Should -Match 'Cache invalidation works|cache-invalidation-works'
        }
    }
    It 'refuses a fact with no alphanumeric content in its opening words, so it cannot degenerate to session.md' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput '!!!' -Root $R
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w').Count | Should -Be 0
        }
    }
    It 'accepts a legitimate fact that begins with the word session' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'session timeouts must be 30 minutes for the gateway' -Root $R
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l.Count | Should -Be 1
            $l[0].Body | Should -Be 'session timeouts must be 30 minutes for the gateway'
        }
    }
    It 'refuses to overwrite a different fact that shares the derived six-word name' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'the build must always pass before merging anything' -Root $R
            $out.Clear()
            New-GenAIMemory -CommandInput 'the build must always pass before deploying to IL5' -Root $R
            ($out -join "`n") | Should -Match 'Refusing to overwrite'
            # The FIRST fact must survive intact, and no second file may appear.
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l.Count   | Should -Be 1
            $l[0].Body | Should -Be 'the build must always pass before merging anything'
        }
    }
    It 'names the existing file and a way forward when it refuses' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'always use the provider choke point for calls' -Root $R
            $expected = (@(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w'))[0].Path
            $out.Clear()
            New-GenAIMemory -CommandInput 'always use the provider choke point instead' -Root $R
            $joined = $out -join "`n"
            $joined | Should -Match ([regex]::Escape($expected))
            $joined | Should -Match '/memory rm'
        }
    }
    It 'still updates in place when the same fact is remembered again' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'Pester 5 is pinned for this suite' -Root $R
            $created = (@(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w'))[0].Created
            $out.Clear()
            New-GenAIMemory -CommandInput 'Pester 5 is pinned for this suite' -Root $R
            ($out -join "`n") | Should -Not -Match 'Refusing to overwrite'
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l.Count      | Should -Be 1
            $l[0].Created | Should -Be $created
        }
    }
    It 'allows the same derived name in the other scope (only the target scope collides)' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'never hardcode the model id anywhere' -Root $R
            New-GenAIMemory -CommandInput '--global never hardcode the model id ever' -Root $R
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l.Count | Should -Be 2
            (@($l | Where-Object { $_.Scope -eq 'workspace' })).Count | Should -Be 1
            (@($l | Where-Object { $_.Scope -eq 'global' })).Count    | Should -Be 1
        }
    }
    It 'errors on --type with no value instead of storing it as the fact' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput '--type' -Root $R
            ($out -join "`n") | Should -Match 'needs a value'
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w').Count | Should -Be 0
        }
    }
    It 'errors on --type with trailing whitespace only' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput '--type   ' -Root $R
            ($out -join "`n") | Should -Match 'needs a value'
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w').Count | Should -Be 0
        }
    }
    It 'rejects a non-alphanumeric type value rather than swallowing it as fact text' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput '--type 42 some fact text' -Root $R
            ($out -join "`n") | Should -Match "Unknown type"
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w').Count | Should -Be 0
        }
    }
    # Names are Unicode-aware now: the sanitizer keeps \p{L}\p{N}, so a fact written entirely in a
    # non-Latin script names itself in its own script instead of being refused. This replaces the
    # old assertion that /remember told such a user "names are ASCII-only" - that message, and the
    # rejection behind it, are gone.
    It 'accepts a CJK-only fact and writes a readable file named in its own script' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            $cjk = [string]::new([char[]]@(0x30C6, 0x30B9, 0x30C8))          # tesuto
            New-GenAIMemory -CommandInput $cjk -Root $R
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l.Count  | Should -Be 1
            $l[0].Name | Should -Be $cjk
            $l[0].Body | Should -Be $cjk
            $l[0].Source | Should -Be 'human'
            [System.IO.Path]::GetFileName([string]$l[0].Path) | Should -Be ($cjk + '.md')
        }
    }
    It 'accepts a Cyrillic-only fact' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            # 'proyekt sobran' - two Cyrillic words, so the derived name keeps both.
            $cyr = [string]::new([char[]]@(0x43F, 0x440, 0x43E, 0x435, 0x43A, 0x442, 0x20, 0x441, 0x43E, 0x431, 0x440, 0x430, 0x43D))
            New-GenAIMemory -CommandInput $cyr -Root $R
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l.Count   | Should -Be 1
            $l[0].Body | Should -Be $cyr
            $l[0].Name | Should -Be ($cyr -replace ' ', '-')
            Test-Path -LiteralPath ([string]$l[0].Path) -PathType Leaf | Should -BeTrue
        }
    }
    It 'still refuses a fact whose opening words have no letters or digits at all' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput '!!!' -Root $R
            $joined = $out -join "`n"
            $joined | Should -Match 'no letters or digits'
            $joined | Should -Not -Match 'real word'
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w').Count | Should -Be 0
        }
    }
    It 'still refuses a fact whose opening words are only punctuation and symbols' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput '*** ??? ---' -Root $R
            ($out -join "`n") | Should -Match "Can't name that memory"
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w').Count | Should -Be 0
        }
    }
    # Culture-invariant lowercasing: under a Turkish-locale host, culture-sensitive .ToLower() turns
    # 'I' into dotless 'i' (U+0131), not ASCII 'i' - so the identical fact would derive a different
    # file name depending on which machine remembered it (this tool runs on both Windows and macOS
    # boxes). New-GenAIMemory must use .ToLowerInvariant() so the name is locale-independent. This
    # actually flips CurrentCulture to tr-TR for the duration of the call and restores it in a
    # finally block, so it fails loudly if the culture-sensitive rule ever creeps back in.
    It 'lowercases the derived name with invariant culture, never the Turkish dotless i' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            $originalCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
            try {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('tr-TR')
                New-GenAIMemory -CommandInput 'I prefer pros and cons lists over prose' -Root $R
            } finally {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = $originalCulture
            }
            $m = (@(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w'))[0]
            $m.Name | Should -Match '^i-' -Because 'ToLowerInvariant must yield ascii i even under tr-TR'
            $m.Name | Should -Not -Match ([string][char]0x131) -Because 'must never contain the Turkish dotless i'
        }
    }
    # -- Fix round 4: guard 2 compared the derived name against each record's STORED name, while
    #    Save-GenAIMemory resolves the file through Resolve-GenAISafeNamePath's legacy-ascii fallback.
    #    A pre-Unicode file is reachable only through that fallback, so the guard saw no collision and
    #    the write silently replaced somebody's hand-written fact. --

    It 'R4: refuses to overwrite a fact reachable only through the legacy ascii fallback' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            $script:genAISessionWorkingDir = 'C:\w'

            # 'cafe-notes' with an accent sanitized to 'caf-notes' before the Unicode change.
            $dir = Get-GenAIMemoryPath -Scope workspace -WorkingDir 'C:\w' -Root $R
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $file = Join-Path $dir 'caf-notes.md'
            (ConvertTo-GenAIMemoryFile -Memory @{
                Name = 'caf-notes'; Description = 'the cafe rules'; Type = 'project'
                Triggers = @('cafe'); Source = 'human'
                Created = '2020-01-01T00:00:00'; Updated = '2020-01-01T00:00:00'
                Body = 'HUMAN-BODY-MARKER the cafe closes at four'
            }) | Set-Content -LiteralPath $file -Encoding UTF8
            $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($file))

            New-GenAIMemory -CommandInput ('caf' + [char]0xE9 + ' notes') -Root $R

            ($out -join "`n") | Should -Match 'Refusing to overwrite'
            [Convert]::ToBase64String([IO.File]::ReadAllBytes($file)) | Should -Be $before
            @(Get-ChildItem -LiteralPath $dir -Filter '*.md').Count | Should -Be 1
        }
    }
    It 'R4: a non-ascii fact still round-trips when no legacy file exists' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            $fact = 'caf' + [char]0xE9 + ' notes matter here'
            New-GenAIMemory -CommandInput $fact -Root $R
            $l = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w')
            $l.Count   | Should -Be 1
            $l[0].Body | Should -Be $fact
            $l[0].Name | Should -Be ('caf' + [char]0xE9 + '-notes-matter-here')
            [IO.Path]::GetFileName([string]$l[0].Path) | Should -Be ('caf' + [char]0xE9 + '-notes-matter-here.md')
        }
    }
    It 'R4: refuses when the target file exists but cannot be parsed' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            # An unreadable occupant must not be silently overwritten just because the store listing
            # skips it - "I cannot tell what is in this file" is treated as human-authored.
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            $script:genAISessionWorkingDir = 'C:\w'
            $dir = Get-GenAIMemoryPath -Scope workspace -WorkingDir 'C:\w' -Root $R
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $file = Join-Path $dir 'garbled-fact-file.md'
            Set-Content -LiteralPath $file -Value 'no frontmatter here at all' -Encoding UTF8
            $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($file))

            New-GenAIMemory -CommandInput 'garbled fact file' -Root $R

            ($out -join "`n") | Should -Match 'Refusing to overwrite'
            [Convert]::ToBase64String([IO.File]::ReadAllBytes($file)) | Should -Be $before
        }
    }
    It 'auto-derives triggers when writing a fact' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:genAISessionWorkingDir = 'C:\w'
            New-GenAIMemory -CommandInput 'The test suite needs Pester 5 not 6' -Root $R
            $m = (@(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w'))[0]
            @($m.Triggers).Count | Should -BeGreaterThan 0
            $m.Triggers | Should -Contain 'pester'
            $m.Triggers | Should -Not -Contain 'the'
        }
    }
}
