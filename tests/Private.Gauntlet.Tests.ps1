#requires -Version 7.0
Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force
Import-PowerGenAIForTest

Describe 'Test-GenAIGauntletAssertion' {

    BeforeAll {
        function New-Result {
            param($ExitCode = 0, $Stdout = '', $Stderr = '', $Info = '', $TimedOut = $false)
            [pscustomobject]@{ ExitCode = $ExitCode; Stdout = $Stdout; Stderr = $Stderr; Info = $Info; TimedOut = $TimedOut }
        }
    }

    Context 'stream and exit-code assertions' {

        It 'accepts a matching exit code and rejects a mismatch' {
            InModuleScope PowerGenAI {
                $r = [pscustomobject]@{ ExitCode = 4; Stdout = ''; Stderr = ''; Info = ''; TimedOut = $false }
                Test-GenAIGauntletAssertion -Assertion @{ type = 'exitCode'; value = 4 } -Result $r | Should -BeNullOrEmpty
                $f = Test-GenAIGauntletAssertion -Assertion @{ type = 'exitCode'; value = 0 } -Result $r
                $f | Should -Match 'exit code 4, expected 0'
            }
        }

        It 'matches each stream independently' {
            InModuleScope PowerGenAI {
                $r = [pscustomobject]@{ ExitCode = 0; Stdout = 'OUT'; Stderr = 'ERR'; Info = 'INFO'; TimedOut = $false }
                Test-GenAIGauntletAssertion -Assertion @{ type = 'stdoutMatch'; pattern = 'OUT' }  -Result $r | Should -BeNullOrEmpty
                Test-GenAIGauntletAssertion -Assertion @{ type = 'stderrMatch'; pattern = 'ERR' }  -Result $r | Should -BeNullOrEmpty
                Test-GenAIGauntletAssertion -Assertion @{ type = 'infoMatch';   pattern = 'INFO' } -Result $r | Should -BeNullOrEmpty
                # a pattern present in one stream must NOT satisfy an assertion about another
                Test-GenAIGauntletAssertion -Assertion @{ type = 'stdoutMatch'; pattern = 'ERR' } -Result $r | Should -Not -BeNullOrEmpty
            }
        }

        It 'reports an empty stream distinctly from a non-matching one' {
            InModuleScope PowerGenAI {
                $r = [pscustomobject]@{ ExitCode = 0; Stdout = ''; Stderr = ''; Info = ''; TimedOut = $false }
                Test-GenAIGauntletAssertion -Assertion @{ type = 'stdoutMatch'; pattern = 'X' } -Result $r |
                    Should -Match 'was empty'
            }
        }

        It 'stdoutNotMatch fails when the pattern IS present' {
            InModuleScope PowerGenAI {
                $r = [pscustomobject]@{ ExitCode = 0; Stdout = 'id,name'; Stderr = ''; Info = ''; TimedOut = $false }
                Test-GenAIGauntletAssertion -Assertion @{ type = 'stdoutNotMatch'; pattern = '\S' } -Result $r |
                    Should -Match 'must not'
                $empty = [pscustomobject]@{ ExitCode = 0; Stdout = ''; Stderr = ''; Info = ''; TimedOut = $false }
                Test-GenAIGauntletAssertion -Assertion @{ type = 'stdoutNotMatch'; pattern = '\S' } -Result $empty |
                    Should -BeNullOrEmpty
            }
        }

        It 'enforces ordering with orderBefore' {
            InModuleScope PowerGenAI {
                $good = [pscustomobject]@{ ExitCode = 0; Stdout = "FIRST`nSECOND"; Stderr = ''; Info = ''; TimedOut = $false }
                $bad  = [pscustomobject]@{ ExitCode = 0; Stdout = "SECOND`nFIRST"; Stderr = ''; Info = ''; TimedOut = $false }
                $a = @{ type = 'orderBefore'; first = 'FIRST'; second = 'SECOND' }
                Test-GenAIGauntletAssertion -Assertion $a -Result $good | Should -BeNullOrEmpty
                Test-GenAIGauntletAssertion -Assertion $a -Result $bad  | Should -Match 'appeared after'
            }
        }

        It 'reports a timeout once instead of failing every assertion separately' {
            InModuleScope PowerGenAI {
                $r = [pscustomobject]@{ ExitCode = $null; Stdout = ''; Stderr = ''; Info = ''; TimedOut = $true }
                Test-GenAIGauntletAssertion -Assertion @{ type = 'exitCode'; value = 0 } -Result $r |
                    Should -Match 'timed out'
            }
        }

        It 'treats an unknown assertion type as a finding rather than passing silently' {
            InModuleScope PowerGenAI {
                $r = [pscustomobject]@{ ExitCode = 0; Stdout = ''; Stderr = ''; Info = ''; TimedOut = $false }
                Test-GenAIGauntletAssertion -Assertion @{ type = 'nonsense' } -Result $r | Should -Match "unknown assertion type"
                Test-GenAIGauntletAssertion -Assertion @{ pattern = 'x' }     -Result $r | Should -Match "no 'type'"
            }
        }

        It 'survives a null stream, which Get-Content -Raw yields for an empty file' {
            InModuleScope PowerGenAI {
                # AutomationNull/null must not throw "cannot call a method on a null-valued expression";
                # this exact trap cost two debugging rounds in the dev harness and one in the spike.
                $r = [pscustomobject]@{ ExitCode = 0; Stdout = $null; Stderr = $null; Info = $null; TimedOut = $false }
                { Test-GenAIGauntletAssertion -Assertion @{ type = 'stdoutMatch'; pattern = 'x' } -Result $r } |
                    Should -Not -Throw
            }
        }
    }

    Context 'file and CSV assertions' {

        BeforeEach {
            $script:work = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0, 8))
            New-Item -ItemType Directory -Path $script:work -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $script:work 'out.csv') -Encoding UTF8 -Value @'
"id","name","city"
"1","alpha",""
"2","Beta","paris"
'@
        }

        It 'checks presence and absence' {
            InModuleScope PowerGenAI -Parameters @{ W = $script:work } {
                param($W)
                Test-GenAIGauntletAssertion -Assertion @{ type = 'fileExists'; path = 'out.csv' } -Result ([pscustomobject]@{}) -WorkDir $W | Should -BeNullOrEmpty
                Test-GenAIGauntletAssertion -Assertion @{ type = 'fileAbsent'; path = 'nope.csv' } -Result ([pscustomobject]@{}) -WorkDir $W | Should -BeNullOrEmpty
                Test-GenAIGauntletAssertion -Assertion @{ type = 'fileExists'; path = 'nope.csv' } -Result ([pscustomobject]@{}) -WorkDir $W | Should -Match 'was not written'
                Test-GenAIGauntletAssertion -Assertion @{ type = 'fileAbsent'; path = 'out.csv' }  -Result ([pscustomobject]@{}) -WorkDir $W | Should -Match 'must not'
            }
        }

        It 'compares the CSV header exactly, including order' {
            InModuleScope PowerGenAI -Parameters @{ W = $script:work } {
                param($W)
                $ok = @{ type = 'csvColumns'; path = 'out.csv'; columns = @('id','name','city') }
                Test-GenAIGauntletAssertion -Assertion $ok -Result ([pscustomobject]@{}) -WorkDir $W | Should -BeNullOrEmpty
                # same set, wrong order, must fail - column order is a real requirement in these specs
                $reordered = @{ type = 'csvColumns'; path = 'out.csv'; columns = @('name','id','city') }
                Test-GenAIGauntletAssertion -Assertion $reordered -Result ([pscustomobject]@{}) -WorkDir $W | Should -Match 'columns are'
            }
        }

        It 'compares cells CASE-SENSITIVELY' {
            InModuleScope PowerGenAI -Parameters @{ W = $script:work } {
                param($W)
                $exact = @{ type = 'csvCell'; path = 'out.csv'; row = 2; column = 'name'; value = 'Beta' }
                Test-GenAIGauntletAssertion -Assertion $exact -Result ([pscustomobject]@{}) -WorkDir $W | Should -BeNullOrEmpty
                # 'beta' must NOT satisfy 'Beta': several specs turn on case, and a case-insensitive
                # compare here would score a wrong answer as correct.
                $wrongCase = @{ type = 'csvCell'; path = 'out.csv'; row = 2; column = 'name'; value = 'beta' }
                Test-GenAIGauntletAssertion -Assertion $wrongCase -Result ([pscustomobject]@{}) -WorkDir $W | Should -Match "is 'Beta', expected 'beta'"
            }
        }

        It 'distinguishes an empty cell from a missing column and an out-of-range row' {
            InModuleScope PowerGenAI -Parameters @{ W = $script:work } {
                param($W)
                Test-GenAIGauntletAssertion -Assertion @{ type = 'csvCell'; path = 'out.csv'; row = 1; column = 'city'; value = '' } -Result ([pscustomobject]@{}) -WorkDir $W | Should -BeNullOrEmpty
                Test-GenAIGauntletAssertion -Assertion @{ type = 'csvCell'; path = 'out.csv'; row = 1; column = 'nope'; value = '' } -Result ([pscustomobject]@{}) -WorkDir $W | Should -Match 'no column'
                Test-GenAIGauntletAssertion -Assertion @{ type = 'csvCell'; path = 'out.csv'; row = 9; column = 'id';   value = '1' } -Result ([pscustomobject]@{}) -WorkDir $W | Should -Match 'row 9 was asked for'
            }
        }

        It 'refuses an absolute path instead of reading outside the fixture' {
            InModuleScope PowerGenAI -Parameters @{ W = $script:work } {
                param($W)
                $abs = if ($IsWindows) { 'C:\Windows\win.ini' } else { '/etc/hosts' }
                Test-GenAIGauntletAssertion -Assertion @{ type = 'fileExists'; path = $abs } -Result ([pscustomobject]@{}) -WorkDir $W |
                    Should -Match 'not a valid relative path'
            }
        }
    }
}

Describe 'Source assertions' {

    # Some requirements are invisible in the output: "stream the file" and "use real parallelism"
    # both produce identical numbers on a small fixture when implemented wrongly. Only the source
    # shows whether the requirement was actually met.

    It 'sourceMatch fires when the required construct is absent, and passes when present' {
        InModuleScope PowerGenAI {
            $withParallel = [pscustomobject]@{ Source = '$x | ForEach-Object -Parallel { $_ }'; TimedOut = $false }
            $sequential   = [pscustomobject]@{ Source = 'foreach ($i in $x) { $i }';            TimedOut = $false }
            $a = @{ type = 'sourceMatch'; pattern = '-Parallel' }
            Test-GenAIGauntletAssertion -Assertion $a -Result $withParallel | Should -BeNullOrEmpty
            Test-GenAIGauntletAssertion -Assertion $a -Result $sequential   | Should -Match 'does not match'
        }
    }

    It 'sourceNotMatch fires when a forbidden construct is present' {
        InModuleScope PowerGenAI {
            $slurps  = [pscustomobject]@{ Source = 'Get-Content -LiteralPath $p -Raw'; TimedOut = $false }
            $streams = [pscustomobject]@{ Source = 'Get-Content -LiteralPath $p | ForEach-Object { $_ }'; TimedOut = $false }
            $a = @{ type = 'sourceNotMatch'; pattern = 'Get-Content[^\n]*-Raw' }
            Test-GenAIGauntletAssertion -Assertion $a -Result $slurps  | Should -Match 'but must not'
            Test-GenAIGauntletAssertion -Assertion $a -Result $streams | Should -BeNullOrEmpty
        }
    }

    It 'reports honestly when no source was captured instead of passing silently' {
        InModuleScope PowerGenAI {
            $none = [pscustomobject]@{ Source = ''; TimedOut = $false }
            Test-GenAIGauntletAssertion -Assertion @{ type = 'sourceMatch'; pattern = 'x' } -Result $none |
                Should -Match 'no generated source was captured'
        }
    }
}

Describe 'Get-GenAIGauntletPack' {

    It 'loads the shipped scripts pack and lints it clean' {
        InModuleScope PowerGenAI {
            $packs = @(Get-GenAIGauntletPack)
            $scripts = $packs | Where-Object Name -eq 'scripts'
            $scripts | Should -Not -BeNullOrEmpty
            $scripts.IsValid | Should -BeTrue -Because "the shipped pack must lint clean: $($scripts.Error)"
            $scripts.Specs.Count | Should -BeGreaterThan 0
            @($scripts.Specs[0].Cases).Count | Should -BeGreaterThan 0
        }
    }

    It 'every shipped case asserts something' {
        # A case with no assertions always passes and reports coverage it does not have.
        InModuleScope PowerGenAI {
            foreach ($p in @(Get-GenAIGauntletPack)) {
                foreach ($s in $p.Specs) {
                    foreach ($c in $s.Cases) {
                        @($c['assert']).Count | Should -BeGreaterThan 0 -Because "$($p.Name)/$($s.Id)/$($c['name'])"
                    }
                }
            }
        }
    }

    Context 'lint rejects malformed packs' {

        BeforeEach {
            $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0, 8))
            $script:pack = Join-Path $script:root 'demo'
            New-Item -ItemType Directory -Path (Join-Path $script:pack 'specs') -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $script:pack 'cases') -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $script:pack 'pack.psd1') -Encoding UTF8 `
                -Value "@{ name = 'demo'; description = 'x'; specs = @('s1') }"
            Set-Content -LiteralPath (Join-Path $script:pack 'specs\s1.md') -Encoding UTF8 -Value '# spec'
            # Defined here, not in the Context body: Pester 5 runs Context bodies during DISCOVERY,
            # so a function declared there is not in scope when the It blocks actually run.
            function script:Set-Case {
                param($Body)
                Set-Content -LiteralPath (Join-Path $script:pack 'cases\s1.psd1') -Encoding UTF8 -Value $Body
            }
        }

        It 'accepts a well-formed pack (the control)' {
            Set-Case "@{ cases = @( @{ name='c'; fixture=@{ 'a.txt'='x' }; parameters=@{}; assert=@( @{ type='exitCode'; value=0 } ) } ) }"
            InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
                param($R)
                $p = @(Get-GenAIGauntletPack -BuiltinPath $R -Path @()) | Where-Object Name -eq 'demo'
                $p.IsValid | Should -BeTrue -Because $p.Error
            }
        }

        It 'rejects an unknown assertion type' {
            Set-Case "@{ cases = @( @{ name='c'; fixture=@{}; parameters=@{}; assert=@( @{ type='teleport'; value=1 } ) } ) }"
            InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
                param($R)
                $p = @(Get-GenAIGauntletPack -BuiltinPath $R) | Where-Object Name -eq 'demo'
                $p.IsValid | Should -BeFalse
                $p.Error | Should -Match "unknown assertion type 'teleport'"
            }
        }

        It 'rejects an assertion missing a required key' {
            Set-Case "@{ cases = @( @{ name='c'; fixture=@{}; parameters=@{}; assert=@( @{ type='csvCell'; path='a.csv'; row=1 } ) } ) }"
            InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
                param($R)
                $p = @(Get-GenAIGauntletPack -BuiltinPath $R) | Where-Object Name -eq 'demo'
                $p.IsValid | Should -BeFalse
                $p.Error | Should -Match "missing 'column'"
            }
        }

        It 'rejects a case with no assertions' {
            Set-Case "@{ cases = @( @{ name='c'; fixture=@{}; parameters=@{}; assert=@() } ) }"
            InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
                param($R)
                $p = @(Get-GenAIGauntletPack -BuiltinPath $R) | Where-Object Name -eq 'demo'
                $p.IsValid | Should -BeFalse
                $p.Error | Should -Match 'no assertions'
            }
        }

        It 'rejects a fixture or assertion path that escapes the fixture directory' {
            Set-Case "@{ cases = @( @{ name='c'; fixture=@{ '..\\escape.txt'='x' }; parameters=@{}; assert=@( @{ type='exitCode'; value=0 } ) } ) }"
            InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
                param($R)
                $p = @(Get-GenAIGauntletPack -BuiltinPath $R) | Where-Object Name -eq 'demo'
                $p.IsValid | Should -BeFalse
                $p.Error | Should -Match 'must not traverse'
            }
            Set-Case "@{ cases = @( @{ name='c'; fixture=@{}; parameters=@{}; assert=@( @{ type='fileExists'; path='C:\\Windows\\win.ini' } ) } ) }"
            InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
                param($R)
                $p = @(Get-GenAIGauntletPack -BuiltinPath $R) | Where-Object Name -eq 'demo'
                $p.IsValid | Should -BeFalse
                $p.Error | Should -Match 'must be relative'
            }
        }

        It 'reports a spec whose files are missing rather than skipping it silently' {
            Set-Content -LiteralPath (Join-Path $script:pack 'pack.psd1') -Encoding UTF8 `
                -Value "@{ name = 'demo'; specs = @('s1','ghost') }"
            Set-Case "@{ cases = @( @{ name='c'; fixture=@{}; parameters=@{}; assert=@( @{ type='exitCode'; value=0 } ) } ) }"
            InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
                param($R)
                $p = @(Get-GenAIGauntletPack -BuiltinPath $R) | Where-Object Name -eq 'demo'
                $p.IsValid | Should -BeFalse
                $p.Error | Should -Match "spec 'ghost' has no"
            }
        }

        It 'does not execute code in a pack file' {
            # Import-PowerShellDataFile parses data and refuses expressions; this is what makes
            # "packs are data" an enforced property rather than a convention.
            Set-Case "@{ cases = @( @{ name='c'; fixture=@{}; parameters=@{}; assert=@( @{ type='exitCode'; value=(Get-Process) } ) } ) }"
            InModuleScope PowerGenAI -Parameters @{ R = $script:root } {
                param($R)
                $p = @(Get-GenAIGauntletPack -BuiltinPath $R) | Where-Object Name -eq 'demo'
                $p.IsValid | Should -BeFalse
                $p.Error | Should -Match 'not valid PowerShell data'
            }
        }
    }
}
