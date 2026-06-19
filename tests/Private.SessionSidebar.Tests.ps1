# tests/Private.SessionSidebar.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAISessionSidebar' {
    It 'returns exactly Height rows each padded to Width' {
        InModuleScope PowerGenAI {
            $items = @(@{ Name = 'alpha'; Pinned = $false; Active = $true })
            $rows = @(Format-GenAISessionSidebar -Items $items -Selected 0 -Focused $false -Width 20 -Height 8)
            $rows.Count | Should -Be 8
            foreach ($r in $rows) { ([string]$r.Text).Length | Should -Be 20 }
        }
    }
    It 'renders a SESSIONS title row first' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAISessionSidebar -Items @() -Selected 0 -Focused $false -Width 20 -Height 6)
            $rows[0].Text | Should -Match 'SESSIONS'
            $rows[0].Color | Should -Be 'header-title'
        }
    }
    It 'marks the active session with a leading asterisk' {
        InModuleScope PowerGenAI {
            $items = @(@{ Name = 'a'; Pinned = $false; Active = $false }, @{ Name = 'b'; Pinned = $false; Active = $true })
            $rows = @(Format-GenAISessionSidebar -Items $items -Selected 0 -Focused $false -Width 20 -Height 8)
            ($rows | Where-Object { $_.Text -match '\* b' }).Count | Should -Be 1
            ($rows | Where-Object { $_.Text -match '\* a' }).Count | Should -Be 0
        }
    }
    It 'inserts one blank separator row at the pinned/recent boundary' {
        InModuleScope PowerGenAI {
            $items = @(@{ Name = 'p'; Pinned = $true; Active = $false }, @{ Name = 'r'; Pinned = $false; Active = $false })
            $rows = @(Format-GenAISessionSidebar -Items $items -Selected 0 -Focused $false -Width 20 -Height 8)
            ($rows | Where-Object { $_.Color -eq 'separator' }).Count | Should -Be 1
        }
    }
    It 'sets Inverse only on the selected row and only when focused' {
        InModuleScope PowerGenAI {
            $items = @(@{ Name = 'a'; Pinned = $false; Active = $false }, @{ Name = 'b'; Pinned = $false; Active = $false })
            $blur = @(Format-GenAISessionSidebar -Items $items -Selected 1 -Focused $false -Width 20 -Height 8)
            ($blur | Where-Object { $_.Inverse }).Count | Should -Be 0
            $foc = @(Format-GenAISessionSidebar -Items $items -Selected 1 -Focused $true -Width 20 -Height 8)
            ($foc | Where-Object { $_.Inverse }).Count | Should -Be 1
            ($foc | Where-Object { $_.Inverse })[0].Text | Should -Match 'b'
        }
    }
    It 'truncates a long name with an ellipsis to fit the width' {
        InModuleScope PowerGenAI {
            $items = @(@{ Name = 'a-very-long-session-name-here'; Pinned = $false; Active = $false })
            $rows = @(Format-GenAISessionSidebar -Items $items -Selected 0 -Focused $false -Width 12 -Height 6)
            ($rows | Where-Object { $_.Text -match ([char]0x2026) }).Count | Should -Be 1
        }
    }
    It 'shows a +N more row when items exceed the available rows' {
        InModuleScope PowerGenAI {
            $items = 1..10 | ForEach-Object { @{ Name = "s$_"; Pinned = $false; Active = $false } }
            $rows = @(Format-GenAISessionSidebar -Items $items -Selected 0 -Focused $false -Width 20 -Height 5)
            ($rows | Where-Object { $_.Text -match '\+\d+ more' }).Count | Should -Be 1
        }
    }
    It 'shows a no-sessions hint when the list is empty' {
        InModuleScope PowerGenAI {
            $rows = @(Format-GenAISessionSidebar -Items @() -Selected 0 -Focused $false -Width 20 -Height 6)
            ($rows | Where-Object { $_.Text -match 'no sessions' }).Count | Should -Be 1
        }
    }
}
