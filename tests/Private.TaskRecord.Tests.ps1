BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'Get-GenAITaskPath' {
    It 'points at PowerGenAI\Tasks' {
        InModuleScope PowerGenAI { (Get-GenAITaskPath) | Should -Match 'PowerGenAI[\\/]Tasks$' }
    }
}
Describe 'ConvertTo-GenAITaskSafeName' {
    It 'sanitizes unsafe characters to dashes and collapses runs' {
        InModuleScope PowerGenAI { (ConvertTo-GenAITaskSafeName -Name 'a/b: c') | Should -Be 'a-b-c' }
    }
    It 'returns task for an empty name' {
        InModuleScope PowerGenAI { (ConvertTo-GenAITaskSafeName -Name '   ') | Should -Be 'task' }
    }
    It 'returns task for a name of only punctuation' {
        InModuleScope PowerGenAI {
            (ConvertTo-GenAITaskSafeName -Name '!!!') | Should -Be 'task'
            (ConvertTo-GenAITaskSafeName -Name '***') | Should -Be 'task'
            (ConvertTo-GenAITaskSafeName -Name '')    | Should -Be 'task'
        }
    }

    # Backward-compatibility proof: the Unicode class ([^\p{L}\p{N}_-]) is a strict superset of the
    # old ASCII class, so every all-ASCII task name sanitizes to its exact pre-Unicode value and
    # existing Tasks\<safe>\task.json (+ task-audit.jsonl) directories keep resolving. Expected
    # values come from the PRE-Unicode implementation; a mismatch means orphaned user data.
    Context 'backward compatibility with the pre-Unicode ASCII rule' {
        BeforeEach {
            $script:asciiTaskCases = @(
                @{ In = 'my-proj_1';                       Out = 'my-proj_1' }
                @{ In = 'power-genai';                      Out = 'power-genai' }
                @{ In = 'task';                             Out = 'task' }
                @{ In = 'a/b: c';                           Out = 'a-b-c' }
                @{ In = 'a.b.c';                            Out = 'a-b-c' }
                @{ In = 'C:\dev\power-genai';               Out = 'C-dev-power-genai' }
                @{ In = '/Users/jasonpatton/power-genai';    Out = 'Users-jasonpatton-power-genai' }
                @{ In = 'fix the build 2026';                Out = 'fix-the-build-2026' }
                @{ In = 'add a /foo command';                Out = 'add-a-foo-command' }
                @{ In = 'v1.2.3-rc1';                       Out = 'v1-2-3-rc1' }
                @{ In = '__init__';                         Out = '__init__' }
                @{ In = 'UPPER_lower-123';                  Out = 'UPPER_lower-123' }
                @{ In = '  hello   world  ';                Out = 'hello-world' }
                @{ In = '-leading-and-trailing-';           Out = 'leading-and-trailing' }
                @{ In = "a`tb`nc";                          Out = 'a-b-c' }
                @{ In = '100%';                             Out = '100' }
            )
        }
        It 'sanitizes every all-ASCII task name to its exact pre-Unicode value' {
            InModuleScope PowerGenAI -Parameters @{ Cases = $script:asciiTaskCases } {
                param($Cases)
                foreach ($c in $Cases) {
                    (ConvertTo-GenAITaskSafeName -Name $c.In) | Should -Be $c.Out `
                        -Because "the existing task directory for ASCII name '$($c.In)' must keep resolving"
                }
            }
        }
        It 'agrees with the -Legacy rule on every all-ASCII task name' {
            InModuleScope PowerGenAI -Parameters @{ Cases = $script:asciiTaskCases } {
                param($Cases)
                foreach ($c in $Cases) {
                    (ConvertTo-GenAITaskSafeName -Name $c.In) |
                        Should -Be (ConvertTo-GenAITaskSafeName -Name $c.In -Legacy) `
                        -Because "ASCII name '$($c.In)' must need no legacy fallback at all"
                }
            }
        }
    }

    Context 'Unicode letters and digits' {
        It 'preserves Cyrillic, CJK, and accented Latin task names' {
            InModuleScope PowerGenAI {
                $cyr = [string]::new([char[]]@(0x437, 0x430, 0x434, 0x430, 0x447, 0x430))    # zadacha
                $cjk = [string]::new([char[]]@(0x4EFB, 0x52A1))                              # renwu
                $accented = 'caf' + [string][char]0xE9 + '-task'
                ConvertTo-GenAITaskSafeName -Name $cyr      | Should -Be $cyr
                ConvertTo-GenAITaskSafeName -Name $cjk      | Should -Be $cjk
                ConvertTo-GenAITaskSafeName -Name $accented | Should -Be $accented
            }
        }
        It 'reproduces the old ASCII mangling under -Legacy' {
            InModuleScope PowerGenAI {
                ConvertTo-GenAITaskSafeName -Name ('caf' + [string][char]0xE9 + '-task') -Legacy | Should -Be 'caf-task'
                $cjk = [string]::new([char[]]@(0x4EFB, 0x52A1))
                ConvertTo-GenAITaskSafeName -Name $cjk -Legacy | Should -Be 'task'
            }
        }
    }
}
Describe 'New-GenAITaskRecord' {
    It 'builds a new task with the documented defaults' {
        InModuleScope PowerGenAI {
            $r = New-GenAITaskRecord -Name 'demo' -Goal 'add a /foo command' -WorkingDir 'C:\work' -VerifyCommand './build.ps1 -Task Test' -Model 'm' -Now '2026-06-30T10:00:00'
            $r.Name | Should -Be 'demo'
            $r.Goal | Should -Be 'add a /foo command'
            $r.WorkingDir | Should -Be 'C:\work'
            $r.VerifyCommand | Should -Be './build.ps1 -Task Test'
            $r.Status | Should -Be 'new'
            $r.Model | Should -Be 'm'
            @($r.Steps).Count | Should -Be 0
            $r.Created | Should -Be '2026-06-30T10:00:00'
            $r.LastUsed | Should -Be '2026-06-30T10:00:00'
        }
    }
    It 'defaults VerifyCommand to empty' {
        InModuleScope PowerGenAI {
            (New-GenAITaskRecord -Name 'd' -Goal 'g' -WorkingDir 'C:\w' -Now '2026-06-30T10:00:00').VerifyCommand | Should -Be ''
        }
    }
}
