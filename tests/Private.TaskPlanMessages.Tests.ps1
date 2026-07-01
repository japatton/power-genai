BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Build-GenAITaskPlanMessages' {
    It 'returns a system + user message and embeds the goal and repo tree' {
        InModuleScope PowerGenAI {
            $m = Build-GenAITaskPlanMessages -Goal 'add a /foo command' -RepoTree "Public/A.ps1`nPublic/B.ps1" -JsonMode $true
            @($m).Count | Should -Be 2
            $m[0].role | Should -Be 'system'
            $m[1].role | Should -Be 'user'
            $m[1].content | Should -Match 'add a /foo command'
            $m[1].content | Should -Match 'Public/A\.ps1'
        }
    }
    It 'asks for a JSON steps object in JSON mode' {
        InModuleScope PowerGenAI {
            $m = Build-GenAITaskPlanMessages -Goal 'g' -JsonMode $true
            $m[0].content | Should -Match '"steps"'
        }
    }
    It 'asks for a numbered list when not in JSON mode' {
        InModuleScope PowerGenAI {
            $m = Build-GenAITaskPlanMessages -Goal 'g' -JsonMode $false
            $m[0].content | Should -Match 'numbered list'
            $m[0].content | Should -Not -Match '"steps"'
        }
    }
    It 'incorporates feedback when supplied' {
        InModuleScope PowerGenAI {
            $m = Build-GenAITaskPlanMessages -Goal 'g' -JsonMode $true -Feedback 'fewer steps'
            $m[1].content | Should -Match 'fewer steps'
        }
    }
}
