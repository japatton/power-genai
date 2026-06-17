BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    # Buffer: "the quick, brown fox"  (indices)
    #          0123456789...
    # Defined in BeforeAll (run phase) so -Parameters @{ b = $b } captures it; a Describe-body
    # assignment is only visible during Pester 5 discovery, not when the It blocks run.
    $b = 'the quick, brown fox'
}

Describe 'Get-GenAIVimMotion' {

    It 'w from 0 lands on the next word start' {
        InModuleScope PowerGenAI -Parameters @{ b = $b } { param($b)
            (Get-GenAIVimMotion -Buffer $b -Cursor 0 -Motion 'w' -Count 1).Move | Should -Be 4
        }
    }
    It 'w treats punctuation as its own word' {
        InModuleScope PowerGenAI -Parameters @{ b = $b } { param($b)
            # from 'quick' (4) -> the comma at 9
            (Get-GenAIVimMotion -Buffer $b -Cursor 4 -Motion 'w' -Count 1).Move | Should -Be 9
        }
    }
    It 'W skips punctuation (whitespace-delimited)' {
        InModuleScope PowerGenAI -Parameters @{ b = $b } { param($b)
            # From 'quick,' (col 4) a big-word W skips the trailing comma (which plain w would stop
            # on) and lands on 'brown' at col 11. (Plan asserted W from col 0 == 11, but a single
            # vim W from 'the' lands on 'quick,' at col 4; reaching 'brown' from col 0 needs 2W.
            # Starting on 'quick,' keeps the documented "W skips punctuation -> brown@11" intent.)
            (Get-GenAIVimMotion -Buffer $b -Cursor 4 -Motion 'W' -Count 1).Move | Should -Be 11
        }
    }
    It 'e lands on the end of the current/next word (inclusive op range)' {
        InModuleScope PowerGenAI -Parameters @{ b = $b } { param($b)
            $m = Get-GenAIVimMotion -Buffer $b -Cursor 0 -Motion 'e' -Count 1
            $m.Move | Should -Be 2          # 'the' ends at index 2
            $m.OpEnd | Should -Be 3         # inclusive -> exclusive end
        }
    }
    It 'b goes to the previous word start' {
        InModuleScope PowerGenAI -Parameters @{ b = $b } { param($b)
            (Get-GenAIVimMotion -Buffer $b -Cursor 4 -Motion 'b' -Count 1).Move | Should -Be 0
        }
    }
    It '$ moves to the last char and op range runs to len' {
        InModuleScope PowerGenAI -Parameters @{ b = $b } { param($b)
            $m = Get-GenAIVimMotion -Buffer $b -Cursor 0 -Motion '$' -Count 1
            $m.Move | Should -Be 19
            $m.OpEnd | Should -Be 20
        }
    }
    It '0 moves to column zero' {
        InModuleScope PowerGenAI -Parameters @{ b = $b } { param($b)
            (Get-GenAIVimMotion -Buffer $b -Cursor 7 -Motion '0' -Count 1).Move | Should -Be 0
        }
    }
    It 'h and l respect counts and clamp' {
        InModuleScope PowerGenAI -Parameters @{ b = $b } { param($b)
            (Get-GenAIVimMotion -Buffer $b -Cursor 5 -Motion 'h' -Count 3).Move | Should -Be 2
            (Get-GenAIVimMotion -Buffer $b -Cursor 0 -Motion 'l' -Count 100).Move | Should -Be 19
        }
    }
    It 'f finds the n-th occurrence forward; miss is a no-op' {
        InModuleScope PowerGenAI -Parameters @{ b = $b } { param($b)
            # First 'o' to the right of col 0 is in 'br(o)wn' at col 13 (plan said 12, but col 12
            # is 'r'); second 'o' is in 'f(o)x' at col 18.
            (Get-GenAIVimMotion -Buffer $b -Cursor 0 -Motion 'f' -Count 1 -Target 'o').Move | Should -Be 13
            (Get-GenAIVimMotion -Buffer $b -Cursor 0 -Motion 'f' -Count 2 -Target 'o').Move | Should -Be 18
            (Get-GenAIVimMotion -Buffer $b -Cursor 0 -Motion 'f' -Count 1 -Target 'z').Move | Should -Be 0
        }
    }
    It 't stops before the target; F/T search backward' {
        InModuleScope PowerGenAI -Parameters @{ b = $b } { param($b)
            (Get-GenAIVimMotion -Buffer $b -Cursor 0 -Motion 't' -Count 1 -Target 'q').Move | Should -Be 3
            (Get-GenAIVimMotion -Buffer $b -Cursor 19 -Motion 'F' -Count 1 -Target 'o').Move | Should -Be 18
            (Get-GenAIVimMotion -Buffer $b -Cursor 19 -Motion 'T' -Count 1 -Target 'o').Move | Should -Be 19
        }
    }
    It 'never throws on an empty buffer' {
        InModuleScope PowerGenAI {
            { Get-GenAIVimMotion -Buffer '' -Cursor 0 -Motion 'w' -Count 1 } | Should -Not -Throw
            (Get-GenAIVimMotion -Buffer '' -Cursor 0 -Motion '$' -Count 1).Move | Should -Be 0
        }
    }
}
