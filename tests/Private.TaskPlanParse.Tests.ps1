BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'ConvertFrom-GenAITaskPlanResponse' {
    It 'parses a JSON steps object' {
        InModuleScope PowerGenAI {
            $t = '{"steps":[{"description":"first"},{"description":"second"}]}'
            $out = @(ConvertFrom-GenAITaskPlanResponse -Text $t)
            $out.Count | Should -Be 2
            $out[0] | Should -Be 'first'
            $out[1] | Should -Be 'second'
        }
    }
    It 'strips a surrounding fenced block before parsing JSON' {
        InModuleScope PowerGenAI {
            # single-quoted here-string: literal backticks, no PowerShell escaping. Closing '@ MUST be at column 0.
            $t = @'
```json
{"steps":[{"description":"only"}]}
```
'@
            $out = @(ConvertFrom-GenAITaskPlanResponse -Text $t)
            $out.Count | Should -Be 1
            $out[0] | Should -Be 'only'
        }
    }
    It 'falls back to a numbered list when the text is not JSON' {
        InModuleScope PowerGenAI {
            $t = "Here is the plan:`n1. do the first thing`n2) do the second`n- and a third"
            $out = @(ConvertFrom-GenAITaskPlanResponse -Text $t)
            $out.Count | Should -Be 3
            $out[0] | Should -Be 'do the first thing'
            $out[1] | Should -Be 'do the second'
            $out[2] | Should -Be 'and a third'
        }
    }
    It 'returns empty for junk with no steps' {
        InModuleScope PowerGenAI {
            @(ConvertFrom-GenAITaskPlanResponse -Text 'sorry, I cannot help').Count | Should -Be 0
        }
    }
}
