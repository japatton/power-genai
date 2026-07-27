BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Invoke-GenAIMemoryDistill' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:dRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $script:dAudit = Join-Path $script:dRoot 'memory-audit.jsonl'
            $script:genAISessionWorkingDir = 'C:\w'
            $script:GenAIMemory = @()
            $script:GenAIMemoryIndex = ''
            $script:genAIChatHistory = @(@{ role = 'user'; content = 'the suite needs pester 5' })
            Mock Write-GenAIOutput { }
            Mock Write-Host { }
        }
    }

    It 'writes an accepted candidate with source distilled, never the model-supplied source' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"needs 5","type":"project","body":"bootstrap pulls 6","source":"human"}]}' }
            Mock Read-GenAIPrompt { 'y' }
            $n = Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit
            $n | Should -Be 1
            $m = @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w')
            $m.Count | Should -Be 1
            $m[0].Source | Should -Be 'distilled'
        }
    }
    It 'writes nothing when the user declines' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"needs 5","type":"project","body":"b"}]}' }
            Mock Read-GenAIPrompt { 'n' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w').Count | Should -Be 0
        }
    }
    It 'audits a decline' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"needs 5","type":"project","body":"b"}]}' }
            Mock Read-GenAIPrompt { 'n' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Out-Null
            $rec = @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json })
            @($rec | Where-Object { $_.decision -eq 'declined' }).Count | Should -Be 1
        }
    }
    It 'audits an error and writes nothing when the model reply is unparseable' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { 'I suggest you remember the build thing' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w').Count | Should -Be 0
            @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.decision -eq 'error' }).Count | Should -Be 1
        }
    }
    It 'audits an error and does not throw when the model call itself throws' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { throw 'gateway exploded' }
            Mock Read-GenAIPrompt { 'y' }
            { Invoke-GenAIMemoryDistill -Trigger 'close' -Root $script:dRoot -AuditPath $script:dAudit } | Should -Not -Throw
            @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.decision -eq 'error' }).Count | Should -Be 1
        }
    }
    It 'never presents a candidate that duplicates a human fact' {
        InModuleScope PowerGenAI {
            Save-GenAIMemory -Root $script:dRoot -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'pester-5'; Description = 'the suite needs pester five not six'; Type = 'project'
                Triggers = @('pester','bootstrap','discovery'); Source = 'human'
                Created = 'c'; Updated = 'u'; Body = 'bootstrap installs pester six and discovery breaks badly'
            } | Out-Null
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"the suite needs pester five not six","type":"project","body":"bootstrap installs pester six and discovery breaks badly","triggers":["pester","bootstrap","discovery"]}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            Should -Not -Invoke Read-GenAIPrompt
        }
    }
    It 'refreshes the cache so an accepted fact reaches the prompt immediately' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"cache-check","description":"desc","type":"project","body":"b"}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Out-Null
            $script:GenAIMemoryIndex | Should -Match 'cache-check'
        }
    }
    It 'uses the fast model, through the build choke point' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[]}' }
            Mock Get-GenAIFastModel { 'fast-model-x' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Out-Null
            Should -Invoke Invoke-GenAIBuildCall -ParameterFilter { $Model -eq 'fast-model-x' } -Times 1
        }
    }
    It 'says so and audits nothing when there are no candidates' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            Test-Path -LiteralPath $script:dAudit | Should -BeFalse
        }
    }

    # -- Fix round 1: the outer-catch backstop, and the six escape paths it closes. --

    It 'returns an int and does not throw when Read-GenAIPrompt throws' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"needs 5","type":"project","body":"b"}]}' }
            Mock Read-GenAIPrompt { throw 'console is redirected' }
            $script:n = $null
            { $script:n = Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit } | Should -Not -Throw
            $script:n | Should -BeOfType [int]
            $script:n | Should -Be 0
        }
    }
    It 'returns 1, not 0, when Import-GenAIMemoryStore throws after a successful write' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"needs 5","type":"project","body":"b"}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Mock Import-GenAIMemoryStore { throw 'cache reload failed' }
            $script:n = $null
            { $script:n = Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit } | Should -Not -Throw
            $script:n | Should -Be 1
        }
    }
    It 'returns an int and does not throw when Resolve-GenAIDistillTarget throws' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"needs 5","type":"project","body":"b"}]}' }
            Mock Resolve-GenAIDistillTarget { throw 'scoring exploded' }
            $script:n = $null
            { $script:n = Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit } | Should -Not -Throw
            $script:n | Should -Be 0
        }
    }
    It 'returns an int and does not throw when ConvertFrom-GenAIDistillResponse throws' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { 'anything at all' }
            Mock ConvertFrom-GenAIDistillResponse { throw 'parse exploded' }
            $script:n = $null
            { $script:n = Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit } | Should -Not -Throw
            $script:n | Should -Be 0
        }
    }
    It 'returns an int and does not throw when Get-GenAIFastModel throws' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIFastModel { throw 'model resolution exploded' }
            $script:n = $null
            { $script:n = Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit } | Should -Not -Throw
            $script:n | Should -Be 0
        }
    }
    It 'returns an int and does not throw when Write-GenAIOutput throws' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[]}' }
            Mock Write-GenAIOutput { throw 'render exploded' }
            $script:n = $null
            { $script:n = Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit } | Should -Not -Throw
            $script:n | Should -Be 0
        }
    }

    # -- Fix round 1: properties the design section claimed but no test pinned. --

    It 'never logs a candidate body in the audit record' {
        InModuleScope PowerGenAI {
            $script:distillPromptCount = 0
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"keep-me","description":"keep description line","type":"project","body":"KEEP-BODY-TEXT-UNIQUE-1"},{"name":"skip-me","description":"skip description line","type":"project","body":"SKIP-BODY-TEXT-UNIQUE-2"}]}' }
            Mock Read-GenAIPrompt {
                $script:distillPromptCount++
                if ($script:distillPromptCount -eq 1) { 'y' } else { 'n' }
            }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Out-Null
            $raw = Get-Content -LiteralPath $script:dAudit -Raw
            $raw | Should -Match 'keep description line'
            $raw | Should -Not -Match 'KEEP-BODY-TEXT-UNIQUE-1'
            $raw | Should -Not -Match 'SKIP-BODY-TEXT-UNIQUE-2'
        }
    }
    It 'an accepted update preserves the target Created and refreshes Updated' {
        InModuleScope PowerGenAI {
            Save-GenAIMemory -Root $script:dRoot -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'pester-5'; Description = 'the suite needs pester five not six'; Type = 'project'
                Triggers = @('pester','bootstrap','discovery'); Source = 'distilled'
                Created = '2020-01-01T00:00:00'; Updated = '2020-01-01T00:00:00'
                Body = 'bootstrap installs pester six and discovery breaks badly'
            } | Out-Null
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"the suite needs pester five not six","type":"project","body":"bootstrap installs pester six and discovery breaks badly, revised","triggers":["pester","bootstrap","discovery"]}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Out-Null
            $m = @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w' | Where-Object { $_.Name -eq 'pester-5' })
            $m.Count | Should -Be 1
            $m[0].Created | Should -Be '2020-01-01T00:00:00'
            $m[0].Updated | Should -Not -Be '2020-01-01T00:00:00'
        }
    }
    It 'shows the existing body under replaces: for an update' {
        InModuleScope PowerGenAI {
            Save-GenAIMemory -Root $script:dRoot -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'pester-5'; Description = 'the suite needs pester five not six'; Type = 'project'
                Triggers = @('pester','bootstrap','discovery'); Source = 'distilled'
                Created = 'c'; Updated = 'u'
                Body = 'OLD-BODY-MARKER bootstrap installs pester six and discovery breaks badly'
            } | Out-Null
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"the suite needs pester five not six","type":"project","body":"NEW-BODY-MARKER bootstrap installs pester six and discovery breaks badly","triggers":["pester","bootstrap","discovery"]}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Out-Null
            Should -Invoke Write-GenAIOutput -ParameterFilter { $Text -match 'replaces:' -and $Text -match 'OLD-BODY-MARKER' }
        }
    }
    It 'shows the candidate description before the user decides' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"desc-check","description":"UNIQUE-DESCRIPTION-MARKER","type":"project","body":"b"}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Out-Null
            Should -Invoke Write-GenAIOutput -ParameterFilter { $Text -match 'UNIQUE-DESCRIPTION-MARKER' }
        }
    }

    # -- Fix round 2, C1: the guard scores, but the write is by NAME. Below the score threshold the
    #    two disagreed and the write won, destroying a human fact with no prompt and no trace. --

    It 'C1: a low-scoring candidate that derives a human fact name is discarded, never presented' {
        InModuleScope PowerGenAI {
            # Deliberately scores 10 against the candidate below - UNDER the threshold of 12 - so the
            # scorer alone says 'new' and only the name check can save this fact.
            Save-GenAIMemory -Root $script:dRoot -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'coffee-preference'; Description = 'drinks tea'; Type = 'project'
                Triggers = @('coffee'); Source = 'human'
                Created = '2020-01-01T00:00:00'; Updated = '2020-01-01T00:00:00'
                Body = 'I only drink tea, never anything else'
            } | Out-Null
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"coffee preference","description":"likes espresso","type":"project","body":"prefers a double espresso in the morning"}]}' }
            Mock Read-GenAIPrompt { 'y' }

            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            Should -Not -Invoke Read-GenAIPrompt
            $m = @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w')
            $m.Count | Should -Be 1
            $m[0].Source | Should -Be 'human'
            $m[0].Body   | Should -Be 'I only drink tea, never anything else'
        }
    }
    It 'C1: a low-scoring candidate that derives a distilled fact name becomes a shown update' {
        InModuleScope PowerGenAI {
            Save-GenAIMemory -Root $script:dRoot -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'coffee-preference'; Description = 'drinks tea'; Type = 'project'
                Triggers = @('coffee'); Source = 'distilled'
                Created = '2020-01-01T00:00:00'; Updated = '2020-01-01T00:00:00'
                Body = 'OLD-BODY-MARKER I only drink tea'
            } | Out-Null
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"coffee preference","description":"likes espresso","type":"project","body":"prefers a double espresso in the morning"}]}' }
            Mock Read-GenAIPrompt { 'y' }

            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 1
            Should -Invoke Write-GenAIOutput -ParameterFilter { $Text -match 'replaces:' -and $Text -match 'OLD-BODY-MARKER' }
            $m = @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w')
            $m.Count | Should -Be 1
            $m[0].Created | Should -Be '2020-01-01T00:00:00'
            $rec = @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json })
            $rec[0].disposition | Should -Be 'update'
        }
    }

    # -- Fix round 3 (NB-2): the collision guard compared STORED names while Save-GenAIMemory writes
    #    to the SAFE name, so a hand-edited human fact whose frontmatter 'name:' is not already its
    #    own file slug was invisible to the guard and overwritten in place by the write. --

    It 'NB2: never overwrites a human fact whose frontmatter name differs from its file slug' {
        InModuleScope PowerGenAI {
            # Written by hand rather than through Save-GenAIMemory, because a slug/name mismatch is
            # precisely the shape Save-GenAIMemory cannot produce - and the store is documented as
            # hand-editable (/remember even tells users to go edit a file's triggers line).
            $dir = Get-GenAIMemoryPath -Scope workspace -WorkingDir 'C:\w' -Root $script:dRoot
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $file = Join-Path $dir 'coffee-preference.md'
            (ConvertTo-GenAIMemoryFile -Memory @{
                Name = 'Coffee Preference'; Description = 'drinks tea'; Type = 'project'
                Triggers = @('coffee'); Source = 'human'
                Created = '2020-01-01T00:00:00'; Updated = '2020-01-01T00:00:00'
                Body = 'I only drink tea, never anything else'
            }) | Set-Content -LiteralPath $file -Encoding UTF8
            $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($file))

            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'
            # The fixture really is in the store, and really does have the mismatched name.
            @($script:GenAIMemory).Count | Should -Be 1
            @($script:GenAIMemory)[0].Name | Should -Be 'Coffee Preference'

            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"coffee preference","description":"likes espresso","type":"project","body":"prefers a double espresso in the morning"}]}' }
            Mock Read-GenAIPrompt { 'y' }

            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            # Never even offered: the user is not invited to approve an edit of their own writing.
            Should -Not -Invoke Read-GenAIPrompt
            # Byte-for-byte survival, and no second file forked beside it.
            [Convert]::ToBase64String([IO.File]::ReadAllBytes($file)) | Should -Be $before
            @(Get-ChildItem -LiteralPath $dir -Filter '*.md').Count | Should -Be 1
            $m = @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w')
            $m.Count | Should -Be 1
            $m[0].Source | Should -Be 'human'
        }
    }
    It 'NB2: the distilled sibling writes to the inspected file, forking nothing beside it' {
        InModuleScope PowerGenAI {
            # The counterpart of the test above, and the case that used to be un-assertable: the
            # occupant's stored 'name:' is not its own file slug, so taking the TARGET's name as the
            # write coordinates resolved to 'Coffee-Preference.md' - a second file on a
            # case-sensitive filesystem. The write now lands on the file the guard inspected.
            $dir = Get-GenAIMemoryPath -Scope workspace -WorkingDir 'C:\w' -Root $script:dRoot
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $file = Join-Path $dir 'coffee-preference.md'
            (ConvertTo-GenAIMemoryFile -Memory @{
                Name = 'Coffee Preference'; Description = 'drinks tea'; Type = 'project'
                Triggers = @('coffee'); Source = 'distilled'
                Created = '2020-01-01T00:00:00'; Updated = '2020-01-01T00:00:00'
                Body = 'OLD-BODY-MARKER I only drink tea'
            }) | Set-Content -LiteralPath $file -Encoding UTF8
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'

            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"coffee preference","description":"likes espresso","type":"project","body":"prefers a double espresso in the morning"}]}' }
            Mock Read-GenAIPrompt { 'y' }

            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 1
            Should -Invoke Write-GenAIOutput -ParameterFilter { $Text -match 'replaces:' -and $Text -match 'OLD-BODY-MARKER' }
            @(Get-ChildItem -LiteralPath $dir -Filter '*.md').Count | Should -Be 1
            (Import-GenAIMemory -Path $file).Body | Should -Match 'double espresso'
        }
    }

    # -- Fix round 4: the guard compared sanitized names in memory while the WRITE resolves through
    #    Resolve-GenAISafeNamePath's legacy-ascii fallback, which is filesystem-dependent and
    #    therefore invisible to any pure comparison. Guard and write reasoned about different files. --

    It 'R4: never overwrites a human fact reachable only through the legacy ascii fallback' {
        InModuleScope PowerGenAI {
            # 'cafe-notes' with an accent sanitized to 'caf-notes' before the Unicode change, so this
            # file is what a candidate named 'cafe notes' (accented) STILL resolves to on disk.
            $dir = Get-GenAIMemoryPath -Scope workspace -WorkingDir 'C:\w' -Root $script:dRoot
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $file = Join-Path $dir 'caf-notes.md'
            (ConvertTo-GenAIMemoryFile -Memory @{
                Name = 'caf-notes'; Description = 'the cafe rules'; Type = 'project'
                Triggers = @('cafe'); Source = 'human'
                Created = '2020-01-01T00:00:00'; Updated = '2020-01-01T00:00:00'
                Body = 'HUMAN-BODY-MARKER the cafe closes at four'
            }) | Set-Content -LiteralPath $file -Encoding UTF8
            $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($file))
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'

            # The accented name is built INSIDE the mock body: a Pester mock scriptblock runs later
            # and cannot be relied on to see a test-local variable.
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"caf' + [char]0xE9 + ' notes","description":"likes espresso","type":"project","body":"prefers a double espresso in the morning"}]}' }
            Mock Read-GenAIPrompt { 'y' }

            # The write really does resolve onto the human file - that is the whole hole.
            (Resolve-GenAIMemoryFilePath -Name ('caf' + [char]0xE9 + '-notes') -Scope workspace -WorkingDir 'C:\w' -Root $script:dRoot) |
                Should -Be $file

            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            Should -Not -Invoke Read-GenAIPrompt
            [Convert]::ToBase64String([IO.File]::ReadAllBytes($file)) | Should -Be $before
            @(Get-ChildItem -LiteralPath $dir -Filter '*.md').Count | Should -Be 1
        }
    }
    It 'R4: the same legacy-fallback collision with a DISTILLED occupant becomes a shown update' {
        InModuleScope PowerGenAI {
            $dir = Get-GenAIMemoryPath -Scope workspace -WorkingDir 'C:\w' -Root $script:dRoot
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $file = Join-Path $dir 'caf-notes.md'
            (ConvertTo-GenAIMemoryFile -Memory @{
                Name = 'caf-notes'; Description = 'the cafe rules'; Type = 'project'
                Triggers = @('cafe'); Source = 'distilled'
                Created = '2020-01-01T00:00:00'; Updated = '2020-01-01T00:00:00'
                Body = 'OLD-BODY-MARKER the cafe closes at four'
            }) | Set-Content -LiteralPath $file -Encoding UTF8
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'

            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"caf' + [char]0xE9 + ' notes","description":"likes espresso","type":"project","body":"prefers a double espresso in the morning"}]}' }
            Mock Read-GenAIPrompt { 'y' }

            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 1
            # The user is shown what is being replaced - the whole point of promoting to 'update'.
            Should -Invoke Write-GenAIOutput -ParameterFilter { $Text -match 'replaces:' -and $Text -match 'OLD-BODY-MARKER' }
            # One file, the one inspected, updated in place with its Created preserved.
            @(Get-ChildItem -LiteralPath $dir -Filter '*.md').Count | Should -Be 1
            $m = Import-GenAIMemory -Path $file
            $m.Body    | Should -Match 'double espresso'
            $m.Created | Should -Be '2020-01-01T00:00:00'
            $m.Source  | Should -Be 'distilled'
        }
    }
    It 'R4: the occupant is looked up in the scope the candidate type resolves to' {
        InModuleScope PowerGenAI {
            # A 'user'-typed candidate lands in GLOBAL scope, so that is the only scope whose write
            # path can be occupied. Looking the occupant up in the wrong scope would miss it.
            (Resolve-GenAIMemoryScope -Type 'user') | Should -Be 'global'
            Save-GenAIMemory -Root $script:dRoot -Scope global -WorkingDir 'C:\w' -Memory @{
                Name = 'espresso-habit'; Description = 'drinks tea'; Type = 'user'
                Triggers = @('tea'); Source = 'human'
                Created = '2020-01-01T00:00:00'; Updated = '2020-01-01T00:00:00'
                Body = 'I only drink tea, never anything else'
            } | Out-Null
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"espresso habit","description":"likes espresso","type":"user","body":"prefers a double espresso in the morning"}]}' }
            Mock Read-GenAIPrompt { 'y' }

            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            Should -Not -Invoke Read-GenAIPrompt
            $m = @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w')
            $m.Count   | Should -Be 1
            $m[0].Body | Should -Be 'I only drink tea, never anything else'
        }
    }
    It 'R4: a non-ascii candidate still stores fine when no legacy file exists' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"caf' + [char]0xE9 + ' notes","description":"cafe hours","type":"project","body":"the cafe closes at four"}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 1
            $m = @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w')
            $m.Count   | Should -Be 1
            $m[0].Name | Should -Be ('caf' + [char]0xE9 + '-notes')
            [IO.Path]::GetFileName([string]$m[0].Path) | Should -Be ('caf' + [char]0xE9 + '-notes.md')
        }
    }

    # -- Fix round 2, C2: an accepted update wrote the CANDIDATE's name/scope, not the target's, so
    #    it duplicated instead of replacing and the audit claimed an update that never happened. --

    It 'C2 name variant: an update writes the target name, leaving exactly one file' {
        InModuleScope PowerGenAI {
            Save-GenAIMemory -Root $script:dRoot -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'pester-five-required'; Description = 'the suite needs pester five not six'; Type = 'project'
                Triggers = @('pester','bootstrap','discovery'); Source = 'distilled'
                Created = '2020-01-01T00:00:00'; Updated = '2020-01-01T00:00:00'
                Body = 'bootstrap installs pester six and discovery breaks badly'
            } | Out-Null
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-version-constraint","description":"the suite needs pester five not six","type":"project","body":"bootstrap installs pester six and discovery breaks badly, revised","triggers":["pester","bootstrap","discovery"]}]}' }
            Mock Read-GenAIPrompt { 'y' }

            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 1
            $m = @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w')
            $m.Count | Should -Be 1
            $m[0].Name    | Should -Be 'pester-five-required'
            $m[0].Created | Should -Be '2020-01-01T00:00:00'
            $m[0].Body    | Should -Match 'revised'
            $rec = @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json })
            $rec[0].disposition | Should -Be 'update'
            $rec[0].decision    | Should -Be 'accepted'
            $rec[0].name        | Should -Be 'pester-five-required'
        }
    }
    It 'C2 type variant: an update writes the target scope, leaving exactly one file' {
        InModuleScope PowerGenAI {
            Save-GenAIMemory -Root $script:dRoot -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'pester-5'; Description = 'the suite needs pester five not six'; Type = 'project'
                Triggers = @('pester','bootstrap','discovery'); Source = 'distilled'
                Created = '2020-01-01T00:00:00'; Updated = '2020-01-01T00:00:00'
                Body = 'bootstrap installs pester six and discovery breaks badly'
            } | Out-Null
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'
            # type 'user' resolves to GLOBAL scope - the target lives in workspace scope.
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"the suite needs pester five not six","type":"user","body":"bootstrap installs pester six and discovery breaks badly, revised","triggers":["pester","bootstrap","discovery"]}]}' }
            Mock Read-GenAIPrompt { 'y' }

            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 1
            $m = @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w')
            $m.Count | Should -Be 1
            $m[0].Scope   | Should -Be 'workspace'
            $m[0].Type    | Should -Be 'project'
            $m[0].Created | Should -Be '2020-01-01T00:00:00'
            $rec = @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json })
            $rec[0].disposition | Should -Be 'update'
            $rec[0].scope       | Should -Be 'workspace'
        }
    }

    # -- M1: the write-path occupant check inspects ONE file, so it cannot see a human fact whose
    #    stored 'name:' claims the write name from a DIFFERENTLY NAMED file. Measured before the fix:
    #    written=1 and the store ended up with two facts named coffee-preference, one human and one
    #    distilled - both in /memory list and both in the standing prompt index. --

    It 'M1: a human fact claiming the name from another file discards, leaving one file' {
        InModuleScope PowerGenAI {
            $dir = Get-GenAIMemoryPath -Scope workspace -WorkingDir 'C:\w' -Root $script:dRoot
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $file = Join-Path $dir 'notes-a.md'
            (ConvertTo-GenAIMemoryFile -Memory @{
                Name = 'coffee-preference'; Description = 'drinks tea'; Type = 'project'
                Triggers = @('tea'); Source = 'human'
                Created = '2020-01-01T00:00:00'; Updated = '2020-01-01T00:00:00'
                Body = 'I only drink tea, never anything else'
            }) | Set-Content -LiteralPath $file -Encoding UTF8
            $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($file))
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'

            # The preconditions that make this the M1 shape rather than one of the other two checks:
            # the write path is VACANT (so there is no occupant to inspect) and the score is under 12.
            Get-GenAIMemoryOccupant -Name 'coffee-preference' -Scope workspace -WorkingDir 'C:\w' -Root $script:dRoot |
                Should -BeNullOrEmpty
            $probe = @{ Name = 'coffee-preference'; Description = 'likes espresso'; Type = 'project'; Body = 'prefers a double espresso in the morning'; Triggers = @() }
            (Resolve-GenAIDistillTarget -Candidate $probe -Memories @($script:GenAIMemory)).Score |
                Should -BeLessThan 12

            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"coffee preference","description":"likes espresso","type":"project","body":"prefers a double espresso in the morning"}]}' }
            Mock Read-GenAIPrompt { 'y' }

            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            Should -Not -Invoke Read-GenAIPrompt
            # Exactly one file, byte-identical, and no second record claiming the same name.
            @(Get-ChildItem -LiteralPath $dir -Filter '*.md' | ForEach-Object { $_.Name }) | Should -Be @('notes-a.md')
            [Convert]::ToBase64String([IO.File]::ReadAllBytes($file)) | Should -Be $before
            $m = @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w')
            $m.Count | Should -Be 1
            @($m | Where-Object { $_.Name -eq 'coffee-preference' }).Count | Should -Be 1
            # Audited as the machine's refusal, naming the check that ruled.
            $d = @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json } |
                Where-Object { $_.decision -eq 'discarded' })
            $d.Count | Should -Be 1
            $d[0].detail | Should -Match 'stored-name'
        }
    }
    It 'M1: a DISTILLED fact claiming the name from another file is still offered as an update' {
        InModuleScope PowerGenAI {
            # The no-false-discard counterpart. A distilled claimant is skipped by the scan, so the
            # score/occupant checks decide - here the score match makes it an update of that fact.
            Save-GenAIMemory -Root $script:dRoot -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'pester-5'; Description = 'the suite needs pester five not six'; Type = 'project'
                Triggers = @('pester','bootstrap','discovery'); Source = 'distilled'
                Created = '2020-01-01T00:00:00'; Updated = '2020-01-01T00:00:00'
                Body = 'OLD-BODY-MARKER bootstrap installs pester six and discovery breaks badly'
            } | Out-Null
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"the suite needs pester five not six","type":"project","body":"bootstrap installs pester six and discovery breaks badly, revised","triggers":["pester","bootstrap","discovery"]}]}' }
            Mock Read-GenAIPrompt { 'y' }

            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 1
            Should -Invoke Write-GenAIOutput -ParameterFilter { $Text -match 'replaces:' -and $Text -match 'OLD-BODY-MARKER' }
            $m = @(Get-GenAIMemoryList -Root $script:dRoot -WorkingDir 'C:\w')
            $m.Count   | Should -Be 1
            $m[0].Body | Should -Match 'revised'
        }
    }

    # -- Spec amendment (2026-07-27): a candidate the machine refuses on the human's behalf is
    #    audited 'discarded'. Without it an empty run and an all-human-duplicates run were
    #    indistinguishable in the log, so the never-touch-a-human-fact invariant - the single most
    #    governance-relevant event this feature produces - could not be shown to have ever fired.
    #    Deliberately NOT reused as 'declined': "the machine refused" must stay distinguishable from
    #    "the human said no". --

    It 'D1: audits a SCORE-route discard as discarded, with the description and never the body' {
        InModuleScope PowerGenAI {
            Save-GenAIMemory -Root $script:dRoot -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'pester-5'; Description = 'the suite needs pester five not six'; Type = 'project'
                Triggers = @('pester','bootstrap','discovery'); Source = 'human'
                Created = 'c'; Updated = 'u'; Body = 'bootstrap installs pester six and discovery breaks badly'
            } | Out-Null
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"DISCARD-DESCRIPTION-MARKER","type":"project","body":"DISCARD-BODY-MARKER bootstrap installs pester six and discovery breaks badly","triggers":["pester","bootstrap","discovery"]}]}' }
            Mock Read-GenAIPrompt { 'y' }

            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            Should -Not -Invoke Read-GenAIPrompt
            $rec = @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json })
            $d = @($rec | Where-Object { $_.decision -eq 'discarded' })
            $d.Count | Should -Be 1
            $d[0].description | Should -Be 'DISCARD-DESCRIPTION-MARKER'
            $d[0].name        | Should -Be 'pester-5'
            $d[0].type        | Should -Be 'project'
            $d[0].scope       | Should -Be 'workspace'
            $d[0].trigger     | Should -Be 'distill'
            $d[0].disposition | Should -Be 'discard'
            # The privacy rule that already applies to declines applies here too.
            (Get-Content -LiteralPath $script:dAudit -Raw) | Should -Not -Match 'DISCARD-BODY-MARKER'
        }
    }
    It 'D1: audits a WRITE-PATH-COLLISION discard as discarded too' {
        InModuleScope PowerGenAI {
            # The other discard route: sub-threshold score, but the resolved write path is occupied by
            # a human fact - here one reachable only through the legacy ascii fallback.
            $dir = Get-GenAIMemoryPath -Scope workspace -WorkingDir 'C:\w' -Root $script:dRoot
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            (ConvertTo-GenAIMemoryFile -Memory @{
                Name = 'caf-notes'; Description = 'the cafe rules'; Type = 'project'
                Triggers = @('cafe'); Source = 'human'
                Created = 'c'; Updated = 'u'; Body = 'the cafe closes at four'
            }) | Set-Content -LiteralPath (Join-Path $dir 'caf-notes.md') -Encoding UTF8
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"caf' + [char]0xE9 + ' notes","description":"COLLISION-DESCRIPTION-MARKER","type":"project","body":"COLLISION-BODY-MARKER prefers a double espresso"}]}' }
            Mock Read-GenAIPrompt { 'y' }

            Invoke-GenAIMemoryDistill -Trigger 'close' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            $rec = @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json })
            $d = @($rec | Where-Object { $_.decision -eq 'discarded' })
            $d.Count | Should -Be 1
            $d[0].description | Should -Be 'COLLISION-DESCRIPTION-MARKER'
            $d[0].trigger     | Should -Be 'close'
            (Get-Content -LiteralPath $script:dAudit -Raw) | Should -Not -Match 'COLLISION-BODY-MARKER'
        }
    }
    It 'D1: a decline stays declined and distinct from a discard in the same run' {
        InModuleScope PowerGenAI {
            Save-GenAIMemory -Root $script:dRoot -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'pester-5'; Description = 'the suite needs pester five not six'; Type = 'project'
                Triggers = @('pester','bootstrap','discovery'); Source = 'human'
                Created = 'c'; Updated = 'u'; Body = 'bootstrap installs pester six and discovery breaks badly'
            } | Out-Null
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"machine refused this one","type":"project","body":"bootstrap installs pester six and discovery breaks badly","triggers":["pester","bootstrap","discovery"]},{"name":"unrelated-fact","description":"human refused this one","type":"project","body":"forgejo is the canonical git host"}]}' }
            Mock Read-GenAIPrompt { 'n' }

            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            # Exactly one prompt: the discarded candidate was never offered.
            Should -Invoke Read-GenAIPrompt -Times 1 -Exactly
            $rec = @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json })
            @($rec | Where-Object { $_.decision -eq 'discarded' }).Count | Should -Be 1
            @($rec | Where-Object { $_.decision -eq 'declined' }).Count  | Should -Be 1
            (@($rec | Where-Object { $_.decision -eq 'discarded' }))[0].description | Should -Be 'machine refused this one'
            (@($rec | Where-Object { $_.decision -eq 'declined' }))[0].description  | Should -Be 'human refused this one'
        }
    }
    It 'D1: says WHY it was discarded, naming the fact it duplicates and the route' {
        InModuleScope PowerGenAI {
            Save-GenAIMemory -Root $script:dRoot -Scope workspace -WorkingDir 'C:\w' -Memory @{
                Name = 'pester-5'; Description = 'the suite needs pester five not six'; Type = 'project'
                Triggers = @('pester','bootstrap','discovery'); Source = 'human'
                Created = 'c'; Updated = 'u'; Body = 'bootstrap installs pester six and discovery breaks badly'
            } | Out-Null
            Import-GenAIMemoryStore -Root $script:dRoot -WorkingDir 'C:\w'
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"pester-5","description":"d","type":"project","body":"bootstrap installs pester six and discovery breaks badly","triggers":["pester","bootstrap","discovery"]}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Out-Null
            $d = @(Get-Content -LiteralPath $script:dAudit | ForEach-Object { $_ | ConvertFrom-Json } |
                Where-Object { $_.decision -eq 'discarded' })
            $d[0].detail | Should -Match 'human'
            $d[0].detail | Should -Match 'score'
            $d[0].detail | Should -Match 'pester-5'
        }
    }
    It 'D1: a PARSER-rejected candidate is not audited as discarded - it never became a candidate' {
        InModuleScope PowerGenAI {
            # Invalid type, empty body, degenerate name: all dropped by ConvertFrom-GenAIDistillResponse
            # before any disposition exists. Logging these would count parse noise as governance events.
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"bad-type","description":"d","type":"nonsense","body":"b"},{"name":"empty-body","description":"d","type":"project","body":"   "},{"name":"!!!","description":"d","type":"project","body":"b"}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            Should -Not -Invoke Read-GenAIPrompt
            Test-Path -LiteralPath $script:dAudit | Should -BeFalse
        }
    }

    # -- Fix round 2, I3: a confirmed write that fails must not be silent. --

    It 'I3: warns visibly when saving a confirmed memory throws' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"save-fail","description":"d","type":"project","body":"b"}]}' }
            Mock Read-GenAIPrompt { 'y' }
            Mock Save-GenAIMemory { throw 'disk is full' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 0
            Should -Invoke Write-GenAIOutput -ParameterFilter { $Text -match 'disk is full' }
        }
    }
    It 'I3: warns visibly when the outer backstop catches' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"prompt-fail","description":"d","type":"project","body":"b"}]}' }
            Mock Read-GenAIPrompt { throw 'console is redirected' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Out-Null
            Should -Invoke Write-GenAIOutput -ParameterFilter { $Text -match 'console is redirected' }
        }
    }
    It 'I3: reports the model call failure to the user, not just the audit' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { throw 'gateway exploded' }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Out-Null
            Should -Invoke Write-GenAIOutput -ParameterFilter { $Text -match 'Distillation failed:' -and $Text -match 'gateway exploded' }
        }
    }

    # -- Fix round 2, M6: a write that landed before a later failure must still invalidate the cache. --

    It 'M6: refreshes the prompt index when the outer backstop fires after a write landed' {
        InModuleScope PowerGenAI {
            Mock Invoke-GenAIBuildCall { '{"candidates":[{"name":"landed-fact","description":"d","type":"project","body":"first body"},{"name":"second-fact","description":"d","type":"project","body":"second body"}]}' }
            $script:m6PromptCount = 0
            Mock Read-GenAIPrompt {
                $script:m6PromptCount++
                if ($script:m6PromptCount -eq 1) { return 'y' }
                throw 'console vanished mid-review'
            }
            Invoke-GenAIMemoryDistill -Trigger 'distill' -Root $script:dRoot -AuditPath $script:dAudit | Should -Be 1
            $script:GenAIMemoryIndex | Should -Match 'landed-fact'
        }
    }
}
