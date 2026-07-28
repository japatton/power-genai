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
            # 'human-fact' name - the Source column follows Scope ('global' for this record), so
            # require 'human' as its own token right after 'global' (would fail if the source
            # column were dropped or reordered). Not anchored to end-of-line: Task 8 added
            # age/recall-count/stale-marker columns after Source.
            $humanFactRow = $out | Where-Object { $_ -match 'human-fact' } | Select-Object -First 1
            $humanFactRow | Should -Match '\bglobal\s+human\b'
        }
    }
    It 'renders a real age and recall count for a parseable, recalled fact (locks in the hashtable-conversion fix)' {
        # Deliberately its OWN root, not the shared BeforeEach fixture: the shared fixture's
        # Updated = 'u' is already unparseable, so it cannot distinguish a working conversion from
        # a broken one (both render '?'). Per the coordinator's instruction, add a fact rather than
        # changing what the other tests in this file depend on.
        $ownRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        InModuleScope PowerGenAI -Parameters @{ R = $ownRoot } {
            param($R)
            $script:genAISessionWorkingDir = 'C:\w'
            Save-GenAIMemory -Root $R -Scope global -Memory @{
                Name = 'e2e-fact'; Description = 'recalled and dated'; Type = 'user'
                Triggers = @('e2e'); Source = 'human'; Created = 'c'
                Updated = (Get-Date).AddDays(-10).ToString('s'); Body = 'e2e body'
            } | Out-Null
            # In-memory only, per Update-GenAIMemoryRecallStat's own contract - simulates this fact
            # having been recalled once this session, so /memory list's recall column has a real
            # count to render instead of 'never'. The key comes from the real builder against the
            # real record (never a hand-spelled literal - that is how a producer and a consumer drift
            # apart), and -Root scopes it to this test's own store.
            $rec = @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w' | Where-Object { $_.Name -eq 'e2e-fact' })[0]
            Update-GenAIMemoryRecallStat -Root $R -Key @(Get-GenAIMemoryStatKey -Memory $rec)

            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Set-GenAIMemory -CommandInput 'list' -Root $R
            $row = $out | Where-Object { $_ -match 'e2e-fact' } | Select-Object -First 1

            # Both assertions fail identically if Set-GenAIMemory's record-conversion regresses to
            # the brief's literal `foreach ($p in @($m.PSObject.Properties))` loop: that walks the
            # CLR Hashtable class's OWN members (Keys/Values/Count/IsReadOnly/...), never the
            # record's actual Name/Updated fields, so AgeText and RecallText both silently collapse
            # to '?' and 'never' for every real record - a defect class no other test in this suite
            # can see (the pure-function tests hand-build their own hashtable directly, bypassing
            # this conversion entirely; the shared /memory list fixture's Updated = 'u' is already
            # unparseable either way).
            $row | Should -Match '\d+d'
            $row | Should -Match '\bx1\b'
            # And the count carries HOW RECENTLY, rendered into the same column - the half of the
            # design's Goals the code used to omit. Asserted on the real rendered row, not just the
            # pure formatter, so a formatter that computes it and a renderer that drops it is caught.
            $row | Should -Match '\bx1\s+\d+d'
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
            # The name/scope/path now live in the PROMPT string (they must render live in the TUI,
            # where Write-Host output is captured and replayed only after the command returns), so
            # capture what Read-GenAIPrompt was asked, not what Write-Host buffered.
            $script:askedPrompt = ''
            Mock Read-GenAIPrompt { $script:askedPrompt = [string]$Prompt; 'y' }
            Set-GenAIMemory -CommandInput 'rm dup' -Root $R
            $script:askedPrompt | Should -Match 'global scope'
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
    It 'routes the distill subcommand to the distiller' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            Mock Invoke-GenAIMemoryDistill { 1 }
            Set-GenAIMemory -CommandInput 'distill' -Root $R
            Should -Invoke Invoke-GenAIMemoryDistill -ParameterFilter { $Trigger -eq 'distill' } -Times 1
        }
    }
}

Describe 'memory index follows the active session' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:aroot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            # Redirect BOTH persistence roots into TestDrive: the memory store resolves under
            # Get-GenAIAppDataRoot, and Switch-GenAISessionTo saves the activated record.
            Mock Get-GenAIAppDataRoot { $script:aroot }
            Mock Get-GenAISessionPath { Join-Path $script:aroot 'Sessions' }
            Mock Import-GenAIProjectContext { @{ Context = $null; Loaded = @(); Truncated = $false } }
            Mock Write-Host { }
            $script:wsA = Join-Path $script:aroot 'projA'
            $script:wsB = Join-Path $script:aroot 'projB'
            $base = @{ Type = 'project'; Triggers = @(); Source = 'human'; Created = 'c'; Updated = 'u' }
            Save-GenAIMemory -Scope workspace -WorkingDir $script:wsA -Memory ($base + @{
                Name = 'fact-alpha'; Description = 'alpha belongs to workspace A'; Body = 'alpha body' }) | Out-Null
            Save-GenAIMemory -Scope workspace -WorkingDir $script:wsB -Memory ($base + @{
                Name = 'fact-bravo'; Description = 'bravo belongs to workspace B'; Body = 'bravo body' }) | Out-Null
            $script:genAISessionWorkingDir = $script:wsA
            $script:genAIActiveRole = $null
            $script:genAIProjectContext = $null
            Import-GenAIMemoryStore -WorkingDir $script:wsA
        }
    }
    It 'injects the new workspace facts and drops the old ones after a session switch' {
        InModuleScope PowerGenAI {
            # Precondition: the index the standing prompt injects holds workspace A's fact only.
            $script:GenAIMemoryIndex | Should -Match 'fact-alpha'
            $rec = New-GenAISessionRecord -Name 'projB' -WorkingDir $script:wsB -Model 'm' -Now '2026-06-01T00:00:00'
            Switch-GenAISessionTo -Session $rec
            $script:GenAIMemoryIndex | Should -Match 'fact-bravo'
            $script:GenAIMemoryIndex | Should -Not -Match 'fact-alpha'
            # The value actually injected into every outbound turn, not just the cache variable.
            $sys = Get-GenAISystemPrompt
            $sys | Should -Match 'fact-bravo'
            $sys | Should -Not -Match 'fact-alpha'
        }
    }
    It 'keeps the injected index and /memory list in agreement after a switch' {
        InModuleScope PowerGenAI {
            $rec = New-GenAISessionRecord -Name 'projB' -WorkingDir $script:wsB -Model 'm' -Now '2026-06-01T00:00:00'
            Switch-GenAISessionTo -Session $rec
            $listed = @(Get-GenAIMemoryList -WorkingDir $script:genAISessionWorkingDir)
            @($listed).Count | Should -Be 1
            $listed[0].Name  | Should -Be 'fact-bravo'
            $script:GenAIMemoryIndex | Should -Match ([regex]::Escape($listed[0].Name))
        }
    }
    It 'clears the previous workspace recall state on a switch' {
        # The cached index is re-keyed on switch for exactly this reason; the recall state is
        # workspace-scoped too. Recall recomputes each turn, so a stale block is not a prompt leak -
        # but /context reports the LAST turn's block as the standing cost (so it would attribute
        # workspace A's fact body to B), and a queued-but-unconsumed /recall would survive the switch
        # and force-inject B's same-named fact when the user asked for A's.
        InModuleScope PowerGenAI {
            Update-GenAIRecallBlock -UserText 'alpha belongs to workspace A' -AssistantText ''
            $script:GenAIRecalledBlock | Should -Match 'alpha body'   # precondition: A's body is loaded
            $script:genAIRecallForced = @('fact-alpha')

            $rec = New-GenAISessionRecord -Name 'projB' -WorkingDir $script:wsB -Model 'm' -Now '2026-06-01T00:00:00'
            Switch-GenAISessionTo -Session $rec

            $script:GenAIRecalledBlock | Should -Be ''
            @($script:GenAIRecalledNames).Count | Should -Be 0
            @($script:genAIRecallForced).Count  | Should -Be 0
            Get-GenAISystemPrompt | Should -Not -Match 'alpha body'
        }
    }
    It 'survives an unreadable memory store without aborting the switch' {
        InModuleScope PowerGenAI {
            Mock Get-GenAIMemoryList { throw 'store exploded' }
            $rec = New-GenAISessionRecord -Name 'projB' -WorkingDir $script:wsB -Model 'm' -Now '2026-06-01T00:00:00'
            Switch-GenAISessionTo -Session $rec
            $script:genAIActiveSession.Name     | Should -Be 'projB'
            $script:genAISessionWorkingDir      | Should -Be $script:wsB
        }
    }
}

Describe 'Set-GenAIMemory rm confirm names its target in the prompt' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $script:genAISessionWorkingDir = 'C:\w'
            Save-GenAIMemory -Root $R -Scope global -Memory @{
                Name = 'doomed'; Description = 'about to go'; Type = 'user'
                Triggers = @(); Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'bye'
            } | Out-Null
        }
    }
    It 'puts the name, the scope, and the file path into the prompt itself' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            $script:askedPrompt = ''
            Mock Read-GenAIPrompt { $script:askedPrompt = [string]$Prompt; 'n' }
            Set-GenAIMemory -CommandInput 'rm doomed' -Root $R
            $expected = (@(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w'))[0].Path
            $script:askedPrompt | Should -Match 'doomed'
            $script:askedPrompt | Should -Match 'global scope'
            $script:askedPrompt | Should -Match ([regex]::Escape($expected))
            $script:askedPrompt | Should -Match '\(y/N\)'
        }
    }
    It 'deletes on yes and on Y but not on anything else' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Mock Write-Host { }
            foreach ($answer in @('', 'no', 'yep', 'yesss', 'd')) {
                Mock Read-GenAIPrompt { $answer }.GetNewClosure()
                Set-GenAIMemory -CommandInput 'rm doomed' -Root $R
                @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w').Count | Should -Be 1 -Because "answer '$answer' must not delete"
            }
            Mock Read-GenAIPrompt { 'YES' }
            Set-GenAIMemory -CommandInput 'rm doomed' -Root $R
            @(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w').Count | Should -Be 0
        }
    }
}

Describe 'Set-GenAIMemory undo confirm states its real scope' {
    # Final review, IMPORTANT 2. The gate named ONE commit subject while the revert could touch more
    # than the fact that subject names: every mutation syncs the whole store, so an uncommitted hand
    # edit is swept into the next 'remember:' commit and reverted along with it. No data is lost
    # (undo is itself a commit), but a destructive gate must describe what it does.
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        Remove-Item Env:\POWERGENAI_NO_MEMORY_GIT -ErrorAction SilentlyContinue
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $script:genAISessionWorkingDir = 'C:\w'
            Save-GenAIMemory -Root $R -Scope global -HistoryNote 'remember: keeper (global, human)' -Memory @{
                Name = 'keeper'; Description = 'stays'; Type = 'user'
                Triggers = @(); Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'ORIGINAL-KEEPER'
            } | Out-Null
        }
    }
    It 'lists the files a revert would touch, including one the subject does not name' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            $keeperPath = (@(Get-GenAIMemoryList -Root $R -WorkingDir 'C:\w' | Where-Object { $_.Name -eq 'keeper' }))[0].Path
            $orig = Get-Content -LiteralPath $keeperPath -Raw
            Set-Content -LiteralPath $keeperPath -Value ($orig -replace 'ORIGINAL-KEEPER', 'MY-IMPORTANT-HAND-EDIT') -NoNewline -Encoding UTF8

            Save-GenAIMemory -Root $R -Scope global -HistoryNote 'remember: unrelated (global, human)' -Memory @{
                Name = 'unrelated'; Description = 'new'; Type = 'user'
                Triggers = @(); Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW'
            } | Out-Null

            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Mock Read-GenAIPrompt { 'n' }
            Set-GenAIMemory -CommandInput 'undo' -Root $R
            $joined = $out -join "`n"

            $joined | Should -Match 'About to revert: remember: unrelated'
            $joined | Should -Match 'Reverts 2 file'
            $joined | Should -Match 'keeper\.md' -Because 'the user must see the hand edit is in scope before answering'
            $joined | Should -Match 'unrelated\.md'
        }
    }
    It 'says so plainly when the affected files cannot be determined, instead of implying none' {
        InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
            param($R)
            Save-GenAIMemory -Root $R -Scope global -HistoryNote 'remember: second (global, human)' -Memory @{
                Name = 'second'; Description = 'new'; Type = 'user'
                Triggers = @(); Source = 'human'; Created = 'c'; Updated = 'u'; Body = 'NEW'
            } | Out-Null
            Mock Expand-GenAIGitTree { throw 'corrupt tree' }
            $out = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { $out.Add([string]$Object) } -ParameterFilter { $null -ne $Object }
            Mock Read-GenAIPrompt { 'n' }
            Set-GenAIMemory -CommandInput 'undo' -Root $R
            ($out -join "`n") | Should -Match 'could not determine which files'
        }
    }
}
