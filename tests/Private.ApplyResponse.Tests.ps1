BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'ConvertFrom-GenAIApplyResponse' {
    It 'parses a plain JSON change-set' {
        InModuleScope PowerGenAI {
            $json = '{"files":[{"path":"a.txt","content":"hello"},{"path":"sub/b.ps1","content":"Write-Host 1"}]}'
            $cs = @(ConvertFrom-GenAIApplyResponse -Text $json)
            $cs.Count | Should -Be 2
            $cs[0].Path | Should -Be 'a.txt'
            $cs[0].Content | Should -Be 'hello'
            $cs[1].Path | Should -Be 'sub/b.ps1'
        }
    }
    It 'strips a ```json code fence' {
        InModuleScope PowerGenAI {
            $fenced = "``````json`n{""files"":[{""path"":""a.txt"",""content"":""x""}]}`n``````"
            (@(ConvertFrom-GenAIApplyResponse -Text $fenced)[0].Path) | Should -Be 'a.txt'
        }
    }
    It 'normalizes backslash paths to forward slashes' {
        InModuleScope PowerGenAI {
            $json = '{"files":[{"path":"sub\\c.txt","content":"x"}]}'
            (@(ConvertFrom-GenAIApplyResponse -Text $json)[0].Path) | Should -Be 'sub/c.txt'
        }
    }
    It 'throws on malformed JSON' {
        InModuleScope PowerGenAI { { ConvertFrom-GenAIApplyResponse -Text 'not json' } | Should -Throw '*JSON*' }
    }
    It 'rejects a parent-escaping path' {
        InModuleScope PowerGenAI {
            { ConvertFrom-GenAIApplyResponse -Text '{"files":[{"path":"../evil.txt","content":"x"}]}' } | Should -Throw '*Unsafe path*'
        }
    }
    It 'rejects an absolute path' {
        InModuleScope PowerGenAI {
            { ConvertFrom-GenAIApplyResponse -Text '{"files":[{"path":"C:/evil.txt","content":"x"}]}' } | Should -Throw '*Unsafe path*'
        }
    }
    It 'throws when files is missing or empty' {
        InModuleScope PowerGenAI {
            { ConvertFrom-GenAIApplyResponse -Text '{"nope":1}' } | Should -Throw
            { ConvertFrom-GenAIApplyResponse -Text '{"files":[]}' } | Should -Throw
        }
    }
}
