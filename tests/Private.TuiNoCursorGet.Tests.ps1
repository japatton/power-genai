BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'TUI render/lifecycle path performs no cursor-position GET' {
    # Safe mode relies on the TUI never invalidating-then-querying the cursor. The render path positions
    # the cursor with absolute VT (ESC[r;cH, a SET) and tracks CursorCol internally; reading the cursor
    # ($Host.UI.RawUI.CursorPosition / [Console]::GetCursorPosition) or emitting a DSR query (ESC[6n)
    # would re-introduce the crash trigger. ([Console]::WindowWidth/Height are allowed - they read the
    # buffer size on a valid handle and are not the alt-screen-invalidation trigger.)
    It 'never reads CursorPosition or queries the cursor in the TUI source' {
        $dir = Join-Path $PSScriptRoot '..\Private'
        foreach ($name in 'Invoke-GenAITuiRender.ps1', 'Get-GenAITuiFrame.ps1', 'Invoke-GenAITuiLoop.ps1', 'Enter-GenAITui.ps1') {
            $src = Get-Content -LiteralPath (Join-Path $dir $name) -Raw
            $src | Should -Not -Match 'RawUI\.CursorPosition'
            $src | Should -Not -Match '\[Console\]::(GetCursorPosition|CursorTop|CursorLeft)'
            $src | Should -Not -Match '\[6n'   # DSR cursor-position report query
        }
    }
}
