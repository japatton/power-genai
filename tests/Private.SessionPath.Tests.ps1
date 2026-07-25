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
    It 'falls back to session for a name of only punctuation or whitespace' {
        InModuleScope PowerGenAI {
            ConvertTo-GenAISessionSafeName -Name '!!!'  | Should -Be 'session'
            ConvertTo-GenAISessionSafeName -Name '   '  | Should -Be 'session'
            ConvertTo-GenAISessionSafeName -Name ''     | Should -Be 'session'
            ConvertTo-GenAISessionSafeName -Name '---'  | Should -Be 'session'
        }
    }

    # THE backward-compatibility proof. Existing session, task, checkpoint, and memory directories on
    # users' disks are overwhelmingly ASCII; the Unicode character class ([^\p{L}\p{N}_-]) is only
    # safe to adopt because it is a strict superset of [A-Za-z0-9_-], so every all-ASCII name still
    # sanitizes to the exact same string and keeps resolving to the exact same path. The expected
    # values below were produced by the PRE-Unicode implementation. Do not "fix" one by re-running
    # the current code - a mismatch here means real user data just got orphaned.
    Context 'backward compatibility with the pre-Unicode ASCII rule' {
        BeforeEach {
            $script:asciiCases = @(
                @{ In = 'my-proj_1';                            Out = 'my-proj_1' }
                @{ In = 'power-genai';                           Out = 'power-genai' }
                @{ In = 'default';                               Out = 'default' }
                @{ In = 'session';                               Out = 'session' }
                @{ In = 'task';                                  Out = 'task' }
                @{ In = '/Users/jasonpatton/power-genai';         Out = 'Users-jasonpatton-power-genai' }
                @{ In = 'C:\dev\power-genai';                    Out = 'C-dev-power-genai' }
                @{ In = 'C:\Users\jasonpatton\AppData\Roaming';  Out = 'C-Users-jasonpatton-AppData-Roaming' }
                @{ In = '~/dev/proj';                            Out = 'dev-proj' }
                @{ In = 'My Fact!';                              Out = 'My-Fact' }
                @{ In = 'fix the build 2026';                     Out = 'fix-the-build-2026' }
                @{ In = 'The suite needs Pester 5';               Out = 'The-suite-needs-Pester-5' }
                @{ In = 'the-build-must-always-pass-before';      Out = 'the-build-must-always-pass-before' }
                @{ In = 'a.b.c';                                 Out = 'a-b-c' }
                @{ In = 'a/b:c*d';                               Out = 'a-b-c-d' }
                @{ In = 'v1.2.3-rc1';                            Out = 'v1-2-3-rc1' }
                @{ In = '__init__';                              Out = '__init__' }
                @{ In = 'UPPER_lower-123';                       Out = 'UPPER_lower-123' }
                @{ In = '  hello   world  ';                     Out = 'hello-world' }
                @{ In = '-leading-and-trailing-';                Out = 'leading-and-trailing' }
                @{ In = "a`tb`nc";                               Out = 'a-b-c' }
                @{ In = '100%';                                  Out = '100' }
                @{ In = 'e=mc^2';                                Out = 'e-mc-2' }
            )
        }
        It 'sanitizes every all-ASCII name to its exact pre-Unicode value' {
            InModuleScope PowerGenAI -Parameters @{ Cases = $script:asciiCases } {
                param($Cases)
                foreach ($c in $Cases) {
                    (ConvertTo-GenAISessionSafeName -Name $c.In) | Should -Be $c.Out `
                        -Because "the existing directory for ASCII name '$($c.In)' must keep resolving"
                }
            }
        }
        It 'agrees with the -Legacy rule on every all-ASCII name' {
            InModuleScope PowerGenAI -Parameters @{ Cases = $script:asciiCases } {
                param($Cases)
                foreach ($c in $Cases) {
                    (ConvertTo-GenAISessionSafeName -Name $c.In) |
                        Should -Be (ConvertTo-GenAISessionSafeName -Name $c.In -Legacy) `
                        -Because "ASCII name '$($c.In)' must need no legacy fallback at all"
                }
            }
        }
        It 'agrees with the -Legacy rule for the degenerate fallback too' {
            InModuleScope PowerGenAI {
                ConvertTo-GenAISessionSafeName -Name '***' -Legacy | Should -Be 'session'
            }
        }
    }

    Context 'Unicode letters and digits' {
        It 'preserves a Cyrillic-only name' {
            InModuleScope PowerGenAI {
                $cyr = [string]::new([char[]]@(0x43F, 0x440, 0x43E, 0x435, 0x43A, 0x442))   # proyekt
                ConvertTo-GenAISessionSafeName -Name $cyr | Should -Be $cyr
            }
        }
        It 'preserves a CJK name and dashes only the punctuation around it' {
            InModuleScope PowerGenAI {
                $cjk = [string]::new([char[]]@(0x65E5, 0x672C, 0x8A9E))                      # nihongo
                ConvertTo-GenAISessionSafeName -Name $cjk | Should -Be $cjk
                ConvertTo-GenAISessionSafeName -Name ($cjk + '/notes') | Should -Be ($cjk + '-notes')
            }
        }
        It 'preserves an accented Latin name instead of dropping the accent' {
            InModuleScope PowerGenAI {
                $accented = 'caf' + [string][char]0xE9 + '-notes'
                ConvertTo-GenAISessionSafeName -Name $accented | Should -Be $accented
            }
        }
        It 'preserves a non-ASCII digit' {
            InModuleScope PowerGenAI {
                $arabicIndic = [string]::new([char[]]@(0x0661, 0x0662))                      # 1 2
                ConvertTo-GenAISessionSafeName -Name $arabicIndic | Should -Be $arabicIndic
            }
        }
        It 'still strips path separators and control characters from a Unicode name' {
            InModuleScope PowerGenAI {
                $cyr = [string]::new([char[]]@(0x43F, 0x440, 0x43E))
                $out = ConvertTo-GenAISessionSafeName -Name ("/" + $cyr + "\a:b" + [string][char]0x200E)
                $out | Should -Be ($cyr + '-a-b')
            }
        }
        It 'reproduces the old ASCII mangling under -Legacy' {
            InModuleScope PowerGenAI {
                $accented = 'caf' + [string][char]0xE9 + '-notes'
                ConvertTo-GenAISessionSafeName -Name $accented -Legacy | Should -Be 'caf-notes'
                $cyr = [string]::new([char[]]@(0x43F, 0x440, 0x43E, 0x435, 0x43A, 0x442))
                ConvertTo-GenAISessionSafeName -Name $cyr -Legacy | Should -Be 'session'
            }
        }
    }
}
