BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
    $script:good = '{"candidates":[{"name":"pester-5","description":"suite needs 5","type":"project","body":"bootstrap pulls 6","triggers":["pester","test"]}]}'
}

Describe 'ConvertFrom-GenAIDistillResponse' {
    It 'parses a well-formed envelope' {
        InModuleScope PowerGenAI -Parameters @{ T = $script:good } {
            param($T)
            $r = ConvertFrom-GenAIDistillResponse -Text $T
            $r.Error | Should -BeNullOrEmpty
            @($r.Candidates).Count | Should -Be 1
            $c = @($r.Candidates)[0]
            $c.Name        | Should -Be 'pester-5'
            $c.Description | Should -Be 'suite needs 5'
            $c.Type        | Should -Be 'project'
            $c.Body        | Should -Be 'bootstrap pulls 6'
            @($c.Triggers).Count | Should -Be 2
        }
    }
    It 'tolerates a fenced code block around the JSON' {
        InModuleScope PowerGenAI -Parameters @{ T = $script:good } {
            param($T)
            $fence = '```'
            $r = ConvertFrom-GenAIDistillResponse -Text ($fence + "json`n" + $T + "`n" + $fence)
            @($r.Candidates).Count | Should -Be 1
        }
    }
    It 'DISCARDS a source field supplied by the model' {
        InModuleScope PowerGenAI {
            $t = '{"candidates":[{"name":"n","description":"d","type":"user","body":"b","source":"human"}]}'
            $c = @((ConvertFrom-GenAIDistillResponse -Text $t).Candidates)[0]
            $c.ContainsKey('Source') | Should -BeFalse
        }
    }
    It 'rejects a candidate with an unknown type but keeps the valid ones' {
        InModuleScope PowerGenAI {
            $t = '{"candidates":[{"name":"a","description":"d","type":"episodic","body":"b"},{"name":"c","description":"d","type":"user","body":"b"}]}'
            $names = @((ConvertFrom-GenAIDistillResponse -Text $t).Candidates | ForEach-Object { $_.Name })
            $names | Should -Contain 'c'
            $names | Should -Not -Contain 'a'
        }
    }
    It 'drops a candidate with no body or no name' {
        InModuleScope PowerGenAI {
            $t = '{"candidates":[{"name":"","description":"d","type":"user","body":"b"},{"name":"n","description":"d","type":"user","body":"  "}]}'
            @((ConvertFrom-GenAIDistillResponse -Text $t).Candidates).Count | Should -Be 0
        }
    }
    It 'safe-names and lowercases the model-supplied name' {
        InModuleScope PowerGenAI {
            $t = '{"candidates":[{"name":"../Evil Name!","description":"d","type":"user","body":"b"}]}'
            $n = @((ConvertFrom-GenAIDistillResponse -Text $t).Candidates)[0].Name
            $n | Should -Match '^[a-z0-9-]+$'
            $n | Should -Not -Match '\.\.'
            $n | Should -Not -Match '/'
        }
    }
    It 'caps the candidate count' {
        InModuleScope PowerGenAI {
            $items = (1..20 | ForEach-Object { '{"name":"n' + $_ + '","description":"d","type":"user","body":"b"}' }) -join ','
            $r = ConvertFrom-GenAIDistillResponse -Text ('{"candidates":[' + $items + ']}') -MaxCandidates 5
            @($r.Candidates).Count | Should -Be 5
        }
    }
    It 'reports an error and zero candidates for unparseable text' {
        InModuleScope PowerGenAI {
            $r = ConvertFrom-GenAIDistillResponse -Text 'I think you should remember that...'
            @($r.Candidates).Count | Should -Be 0
            $r.Error | Should -Not -BeNullOrEmpty
        }
    }
    It 'returns zero candidates and no error for an explicitly empty envelope' {
        InModuleScope PowerGenAI {
            $r = ConvertFrom-GenAIDistillResponse -Text '{"candidates":[]}'
            @($r.Candidates).Count | Should -Be 0
            $r.Error | Should -BeNullOrEmpty
        }
    }
    It 'never throws on empty or null-ish input' {
        InModuleScope PowerGenAI {
            { ConvertFrom-GenAIDistillResponse -Text '' } | Should -Not -Throw
        }
    }

    # -- Fix round 2, I4: a name with no letter or digit sanitizes to the literal 'session'. --

    It 'I4: drops a candidate whose name has no letter or digit at all' {
        InModuleScope PowerGenAI {
            foreach ($n in @('!!!', '###', '...', '-', '   ')) {
                $t = '{"candidates":[{"name":"' + $n + '","description":"d","type":"user","body":"b"}]}'
                $r = ConvertFrom-GenAIDistillResponse -Text $t
                @($r.Candidates).Count | Should -Be 0 -Because "'$n' derives no name"
            }
        }
    }
    It 'I4: keeps a candidate named in a non-Latin script' {
        InModuleScope PowerGenAI {
            $t = '{"candidates":[{"name":"память","description":"d","type":"user","body":"b"}]}'
            @((ConvertFrom-GenAIDistillResponse -Text $t).Candidates).Count | Should -Be 1
        }
    }

    # -- Fix round 2, M5: valid JSON whose 'candidates' is not an array reported success. --

    It 'M5: reports an error when candidates is not an array' {
        InModuleScope PowerGenAI {
            foreach ($t in @('{"candidates":"not-an-array"}', '{"candidates":{}}', '{"candidates":42}')) {
                $r = ConvertFrom-GenAIDistillResponse -Text $t
                @($r.Candidates).Count | Should -Be 0
                $r.Error | Should -Not -BeNullOrEmpty -Because "'$t' is malformed, not empty"
            }
        }
    }
}
