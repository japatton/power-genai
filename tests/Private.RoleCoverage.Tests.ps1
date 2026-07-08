BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Role coverage' {
    It 'the default theme defines every role any colorizer can emit' {
        InModuleScope PowerGenAI {
            $emitted = @('text','heading','code','fence','bold','glyph-ok','glyph-warn','glyph-err',
                'table-border','table-header','header-title','header-meta','separator','status','input',
                'user-echo','notice-info','notice-warn','notice-error','notice-dim','emphasis','link')
            $def = Resolve-GenAITheme -Name 'default'
            foreach ($role in $emitted) { $def.Roles.ContainsKey($role) | Should -BeTrue -Because "default must map '$role'" }
        }
    }
}
