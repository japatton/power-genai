# tests/Private.SegmentRow.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Format-GenAISegmentRow' {
    BeforeAll {
        $script:cm = @{ Gray = 37; Cyan = 96; White = 97; DarkGray = 90 }
    }
    It 'emits the visible text padded to Width with per-segment colors' {
        InModuleScope PowerGenAI -Parameters @{ Cm = $script:cm } {
            param($Cm)
            $e = [char]27
            $segs = @(@{ Text = 'ab'; Color = 'Cyan' }, @{ Text = 'cd'; Color = 'Gray' })
            $s = Format-GenAISegmentRow -Segments $segs -Width 8 -ColorMap $Cm
            ($s -replace "$e\[[0-9;]*m", '') | Should -Be 'abcd    '   # padded to 8
            $s | Should -Match "$e\[96m"   # cyan present
        }
    }
    It 'truncates to Width' {
        InModuleScope PowerGenAI -Parameters @{ Cm = $script:cm } {
            param($Cm)
            $e = [char]27
            $segs = @(@{ Text = 'abcdefghij'; Color = 'Gray' })
            $s = Format-GenAISegmentRow -Segments $segs -Width 4 -ColorMap $Cm
            ($s -replace "$e\[[0-9;]*m", '') | Should -Be 'abcd'
        }
    }
    It 'applies inverse video over the selection range' {
        InModuleScope PowerGenAI -Parameters @{ Cm = $script:cm } {
            param($Cm)
            $e = [char]27
            $segs = @(@{ Text = 'abcd'; Color = 'Gray' })
            $s = Format-GenAISegmentRow -Segments $segs -Width 4 -ColorMap $Cm -SelStart 1 -SelEnd 3
            $s | Should -Match "$e\[7m"
        }
    }
}
