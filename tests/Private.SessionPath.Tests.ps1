# tests/Private.SessionPath.Tests.ps1
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAISessionPath' {
    It 'ends with PowerGenAI\Sessions' {
        InModuleScope PowerGenAI { (Get-GenAISessionPath) | Should -Match 'PowerGenAI[\\/]Sessions$' }
    }
}
Describe 'ConvertTo-GenAISessionSafeName' {
    It 'keeps a clean name' {
        InModuleScope PowerGenAI { ConvertTo-GenAISessionSafeName -Name 'my-proj_1' | Should -Be 'my-proj_1' }
    }
    It 'replaces illegal path characters' {
        InModuleScope PowerGenAI { ConvertTo-GenAISessionSafeName -Name 'a/b:c*d' | Should -Be 'a-b-c-d' }
    }
    It 'collapses runs and trims dashes' {
        InModuleScope PowerGenAI { ConvertTo-GenAISessionSafeName -Name '  hello   world  ' | Should -Be 'hello-world' }
    }
    It 'falls back to session for an empty result' {
        InModuleScope PowerGenAI { ConvertTo-GenAISessionSafeName -Name '***' | Should -Be 'session' }
    }
}
