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
    It 'default defines panel-bg as deep teal' {
        InModuleScope PowerGenAI {
            (Get-GenAIThemeRegistry)['default'].Roles['panel-bg'] | Should -Be @(14,59,59)
        }
    }
    It 'default defines emphasis and link roles as RGB triples' {
        InModuleScope PowerGenAI {
            $def = (Get-GenAIThemeRegistry)['default']
            $def.Roles.ContainsKey('emphasis') | Should -BeTrue
            $def.Roles.ContainsKey('link')     | Should -BeTrue
            @($def.Roles['emphasis']).Count | Should -Be 3
            @($def.Roles['link']).Count     | Should -Be 3
            # link must be distinct from code (0,255,255) so it reads as a different span
            ($def.Roles['link'] -join ',') | Should -Not -Be ($def.Roles['code'] -join ',')
        }
    }
    It 'mono and high-contrast define a neutral (black) panel-bg' {
        InModuleScope PowerGenAI {
            (Get-GenAIThemeRegistry)['mono'].Roles['panel-bg'] | Should -Be @(0,0,0)
            (Get-GenAIThemeRegistry)['high-contrast'].Roles['panel-bg'] | Should -Be @(0,0,0)
        }
    }
    It 'nord and solarized-dark inherit panel-bg from default' {
        InModuleScope PowerGenAI {
            (Resolve-GenAITheme -Name 'nord').Roles['panel-bg'] | Should -Be @(14,59,59)
            (Resolve-GenAITheme -Name 'solarized-dark').Roles['panel-bg'] | Should -Be @(14,59,59)
        }
    }
}
