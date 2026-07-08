BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIInlineSegment (roles)' {
    It 'returns one base-role segment for plain text' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'hello world' -BaseRole 'text')
            $s.Count | Should -Be 1; $s[0].Text | Should -Be 'hello world'; $s[0].Color | Should -Be 'text'
        }
    }
    It 'inline code uses the code role and strips backticks' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'run `Get-Date` now' -BaseRole 'text')
            ($s | ForEach-Object Text) -join '' | Should -Be 'run Get-Date now'
            ($s | Where-Object Color -eq 'code').Text | Should -Be 'Get-Date'
        }
    }
    It 'bold uses the bold role' {
        InModuleScope PowerGenAI {
            ($(@(Get-GenAIInlineSegment -Line 'a **b** c' -BaseRole 'text') | Where-Object Color -eq 'bold').Text) | Should -Be 'b'
        }
    }
    It 'glyphs use glyph roles' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line ([char]0x2705 + ' ' + [char]0x26A0 + ' ' + [char]0x274C) -BaseRole 'text')
            ($s | Where-Object Color -eq 'glyph-ok').Count   | Should -BeGreaterThan 0
            ($s | Where-Object Color -eq 'glyph-warn').Count | Should -BeGreaterThan 0
            ($s | Where-Object Color -eq 'glyph-err').Count  | Should -BeGreaterThan 0
        }
    }
    It 'in a code block returns one base-role segment unparsed' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'x = `y`' -BaseRole 'code' -InCodeBlock)
            $s.Count | Should -Be 1; $s[0].Color | Should -Be 'code'
        }
    }
    It 'treats an unmatched backtick as literal base text (no code segment)' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'a `b' -BaseRole 'text')
            ($s | ForEach-Object Text) -join '' | Should -Be 'a `b'
            ($s | Where-Object Color -eq 'code').Count | Should -Be 0
        }
    }
    It 'single-star italics use the emphasis role and strip the markers' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'a *b* c' -BaseRole 'text')
            ($s | ForEach-Object Text) -join '' | Should -Be 'a b c'
            ($s | Where-Object Color -eq 'emphasis').Text | Should -Be 'b'
        }
    }
    It 'single-underscore italics use the emphasis role and strip the markers' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'a _b_ c' -BaseRole 'text')
            ($s | ForEach-Object Text) -join '' | Should -Be 'a b c'
            ($s | Where-Object Color -eq 'emphasis').Text | Should -Be 'b'
        }
    }
    It 'does not italicize when the content starts with whitespace' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'a * b* c' -BaseRole 'text')
            ($s | ForEach-Object Text) -join '' | Should -Be 'a * b* c'
            ($s | Where-Object Color -eq 'emphasis').Count | Should -Be 0
        }
    }
    It 'does not let italics eat bold (bold on the same line stays intact)' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line '**bold** and *ital*' -BaseRole 'text')
            ($s | Where-Object Color -eq 'bold').Text     | Should -Be 'bold'
            ($s | Where-Object Color -eq 'emphasis').Text | Should -Be 'ital'
        }
    }
    It 'keeps stars literal inside inline code (code wins over italics)' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'run `a *b* c` now' -BaseRole 'text')
            ($s | Where-Object Color -eq 'code').Text     | Should -Be 'a *b* c'
            ($s | Where-Object Color -eq 'emphasis').Count | Should -Be 0
        }
    }
    It 'emits a markdown link as a link segment plus a visible notice-dim url' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'see [docs](https://x.io) here' -BaseRole 'text')
            ($s | ForEach-Object Text) -join '' | Should -Be 'see docs (https://x.io) here'
            $link = $s | Where-Object Color -eq 'link'
            $link.Text | Should -Be 'docs'
            ($s | Where-Object Color -eq 'notice-dim').Text | Should -Be ' (https://x.io)'
        }
    }
    It 'colors a bare URL as a link segment without altering its text' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line 'go https://x.io now' -BaseRole 'text')
            ($s | ForEach-Object Text) -join '' | Should -Be 'go https://x.io now'
            ($s | Where-Object Color -eq 'link').Text | Should -Be 'https://x.io'
        }
    }
    It 'never fires underscore italics intra-word (env vars and snake_case stay verbatim)' {
        InModuleScope PowerGenAI {
            $s1 = @(Get-GenAIInlineSegment -Line 'set POWERGENAI_NO_WELCOME to skip' -BaseRole 'text')
            ($s1 | ForEach-Object Text) -join '' | Should -Be 'set POWERGENAI_NO_WELCOME to skip'
            ($s1 | Where-Object Color -eq 'emphasis').Count | Should -Be 0
            $s2 = @(Get-GenAIInlineSegment -Line 'open task_state_helper.ps1 next' -BaseRole 'text')
            ($s2 | ForEach-Object Text) -join '' | Should -Be 'open task_state_helper.ps1 next'
            ($s2 | Where-Object Color -eq 'emphasis').Count | Should -Be 0
        }
    }
    It 'parses a mixed line of bold, italics, code, a link, and a bare URL' {
        InModuleScope PowerGenAI {
            $s = @(Get-GenAIInlineSegment -Line '**b** and *i* and `c` and [t](u) and http://z' -BaseRole 'text')
            ($s | ForEach-Object Text) -join '' | Should -Be 'b and i and c and t (u) and http://z'
            ($s | Where-Object Color -eq 'bold').Text      | Should -Be 'b'
            ($s | Where-Object Color -eq 'emphasis').Text  | Should -Be 'i'
            ($s | Where-Object Color -eq 'code').Text      | Should -Be 'c'
            ($s | Where-Object Color -eq 'notice-dim').Text | Should -Be ' (u)'
            @($s | Where-Object Color -eq 'link').Count    | Should -Be 2
        }
    }
}
