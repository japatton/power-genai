BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Update-GenAIRecallBlock' {
    BeforeEach {
        InModuleScope PowerGenAI {
            $script:GenAIMemory = @(
                @{ Name = 'pester-pin'; Type = 'project'; Description = 'suite needs five'; Triggers = @('pester'); Body = 'pin to Pester 5'; Source = 'human' }
            )
            $script:GenAIRecalledBlock = ''
            $script:GenAIRecalledNames = @()
            $script:genAIRecallForced = @()
        }
    }
    It 'sets the block and the names when a fact matches' {
        InModuleScope PowerGenAI {
            Update-GenAIRecallBlock -UserText 'why does pester fail' -AssistantText ''
            $script:GenAIRecalledBlock | Should -Match 'pin to Pester 5'
            @($script:GenAIRecalledNames) | Should -Contain 'pester-pin'
        }
    }
    It 'clears the block when nothing matches' {
        InModuleScope PowerGenAI {
            Update-GenAIRecallBlock -UserText 'kubernetes helm' -AssistantText ''
            $script:GenAIRecalledBlock | Should -Be ''
            @($script:GenAIRecalledNames).Count | Should -Be 0
        }
    }
    It 'consumes a forced recall once and then clears it' {
        InModuleScope PowerGenAI {
            $script:genAIRecallForced = @('pester-pin')
            Update-GenAIRecallBlock -UserText 'nothing relevant' -AssistantText ''
            @($script:GenAIRecalledNames) | Should -Contain 'pester-pin'
            @($script:genAIRecallForced).Count | Should -Be 0
            Update-GenAIRecallBlock -UserText 'nothing relevant' -AssistantText ''
            @($script:GenAIRecalledNames).Count | Should -Be 0
        }
    }
    It 'does not throw when the memory cache is empty' {
        InModuleScope PowerGenAI {
            $script:GenAIMemory = @()
            { Update-GenAIRecallBlock -UserText 'anything' } | Should -Not -Throw
            $script:GenAIRecalledBlock | Should -Be ''
        }
    }
    It 'never truncates a scored fact on the composed path: three in-budget bodies render whole' {
        # The cap seam. Select budgets BODY characters; Format caps the whole RENDERED block (header +
        # a heading per fact + bodies). Passing both the same 6000 double-counted the structure, so
        # three bodies Select called in-budget rendered as 5997 chars WITH a "[... truncated for
        # length]" marker - silently losing the tail of the last fact, contradicting Select's own
        # whole-fact-dropping contract. Assert on the composed path, which is the only place the two
        # caps meet.
        InModuleScope PowerGenAI {
            $filler = 'alpha bravo charlie delta echo foxtrot golf hotel india juliet '
            $bodies = @{}
            $script:GenAIMemory = @('aaa-fact', 'bbb-fact', 'ccc-fact' | ForEach-Object {
                $b = "zebrafish $_-sentinel " + ($filler * 40)
                $bodies[$_] = $b.Substring(0, 1900)
                @{ Name = $_; Type = 'project'; Description = "desc $_"; Triggers = @('zebrafish')
                   Body = $bodies[$_]; Source = 'human' }
            })
            Update-GenAIRecallBlock -UserText 'a zebrafish question' -AssistantText ''
            @($script:GenAIRecalledNames).Count | Should -Be 3
            $blk = [string]$script:GenAIRecalledBlock
            $blk | Should -Not -Match 'truncated for length'
            $blk.Length | Should -BeLessOrEqual 6000
            foreach ($n in @('aaa-fact', 'bbb-fact', 'ccc-fact')) {
                $blk.Contains($bodies[$n]) | Should -BeTrue   # whole body, not a prefix of it
            }
        }
    }
    It 'still truncates with a marker on the composed path when a forced fact cannot fit at all' {
        # The counterpart the reservation must NOT break: /recall of an oversized fact bypasses
        # Select's size check on purpose, so Format truncating it with a visible marker is the
        # designed outcome - an explicit /recall must never come back empty.
        InModuleScope PowerGenAI {
            $script:GenAIMemory = @(
                @{ Name = 'huge-fact'; Type = 'project'; Description = 'd'; Triggers = @()
                   Body = ('bigword ' * 1500).Trim(); Source = 'human' }
            )
            $script:genAIRecallForced = @('huge-fact')
            Update-GenAIRecallBlock -UserText 'totally unrelated' -AssistantText ''
            @($script:GenAIRecalledNames) | Should -Contain 'huge-fact'
            [string]$script:GenAIRecalledBlock | Should -Match 'truncated for length'
            ([string]$script:GenAIRecalledBlock).Length | Should -BeLessOrEqual 6000
        }
    }
}

Describe 'Get-GenAISystemPrompt with recall' {
    It 'places the recalled block after the index and before the role' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'PROJECTCTX'
            $script:GenAIMemoryIndex = 'MEMIDX'
            $script:GenAIRecalledBlock = 'RECALLBLOCK'
            $script:genAIActiveRole = @{ Name = 'r'; System = 'ROLESYS' }
            $s = Get-GenAISystemPrompt
            $s.IndexOf('PROJECTCTX') | Should -BeLessThan $s.IndexOf('MEMIDX')
            $s.IndexOf('MEMIDX')     | Should -BeLessThan $s.IndexOf('RECALLBLOCK')
            $s.IndexOf('RECALLBLOCK')| Should -BeLessThan $s.IndexOf('ROLESYS')
        }
    }
    It 'omits the recall part when the block is empty' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'ONLYCTX'
            $script:GenAIMemoryIndex = ''
            $script:GenAIRecalledBlock = ''
            $script:genAIActiveRole = $null
            Get-GenAISystemPrompt | Should -Be 'ONLYCTX'
        }
    }
    It 'tolerates the recall variable being unset' {
        InModuleScope PowerGenAI {
            $script:genAIProjectContext = 'CTX'
            $script:GenAIMemoryIndex = ''
            $script:genAIActiveRole = $null
            Remove-Variable -Name GenAIRecalledBlock -Scope Script -ErrorAction SilentlyContinue
            { Get-GenAISystemPrompt } | Should -Not -Throw
            Get-GenAISystemPrompt | Should -Be 'CTX'
        }
    }
}
