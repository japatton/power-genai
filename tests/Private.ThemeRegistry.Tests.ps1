# tests/Private.ThemeRegistry.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAIThemeRegistry' {
    BeforeAll {
        $script:Roles = @('text','heading','code','fence','bold','glyph-ok','glyph-warn','glyph-err',
            'table-border','table-header','header-title','header-meta','separator','status','input',
            'user-echo','notice-info','notice-warn','notice-error','notice-dim')
    }
    It 'contains the expected built-ins' {
        InModuleScope PowerGenAI {
            $r = Get-GenAIThemeRegistry
            'default','mono','high-contrast','nord','solarized-dark' | ForEach-Object { $r.ContainsKey($_) | Should -BeTrue }
        }
    }
    It 'the default theme defines every role with an RGB triple' {
        InModuleScope PowerGenAI -Parameters @{ Roles = $script:Roles } {
            param($Roles)
            $def = (Get-GenAIThemeRegistry)['default']
            foreach ($role in $Roles) {
                $def.Roles.ContainsKey($role) | Should -BeTrue -Because "default must define '$role'"
                @($def.Roles[$role]).Count | Should -Be 3
            }
        }
    }
    It 'maps default heading to Yellow RGB and code to Cyan RGB' {
        InModuleScope PowerGenAI {
            $def = (Get-GenAIThemeRegistry)['default']
            $def.Roles['heading'] | Should -Be @(255,255,0)
            $def.Roles['code']    | Should -Be @(0,255,255)
        }
    }
}
