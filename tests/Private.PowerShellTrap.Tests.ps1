#requires -Version 7.0
Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force
Import-PowerGenAIForTest

# Every rule is tested BOTH ways: it fires on the construct that actually failed, and stays silent
# on the correct form of the same code. A one-sided suite would pass just as happily against a
# detector that never fires at all - which is exactly how a checker comes to be trusted while
# measuring nothing.

Describe 'Get-GenAIPowerShellTrap' {

    Context 'ref to a null-initialised variable' {
        It 'fires on $x = $null then [ref]$x' {
            InModuleScope PowerGenAI {
                $w = Get-GenAIPowerShellTrap -Source '$d = $null
[void][datetime]::TryParseExact("2026-01-05","yyyy-MM-dd",$null,[Globalization.DateTimeStyles]::None,[ref]$d)'
                ($w -join ' ') | Should -Match 'passed as \[ref\]'
            }
        }
        It 'stays silent when the variable is initialised to its target type' {
            InModuleScope PowerGenAI {
                $w = Get-GenAIPowerShellTrap -Source '[datetime]$d = [datetime]::MinValue
[void][datetime]::TryParseExact("2026-01-05","yyyy-MM-dd",$null,[Globalization.DateTimeStyles]::None,[ref]$d)'
                ($w -join ' ') | Should -Not -Match 'passed as \[ref\]'
            }
        }
    }

    Context 'descending range' {
        It 'fires on 0..($a.Length - 2)' {
            InModuleScope PowerGenAI {
                (Get-GenAIPowerShellTrap -Source '$a = $a[0..($a.Length - 2)]') -join ' ' | Should -Match 'counts DOWN'
            }
        }
        It 'fires on the .Count variant too' {
            InModuleScope PowerGenAI {
                (Get-GenAIPowerShellTrap -Source '$s = $s[0..($s.Count - 2)]') -join ' ' | Should -Match 'counts DOWN'
            }
        }
        It 'stays silent on an ordinary range' {
            InModuleScope PowerGenAI {
                (Get-GenAIPowerShellTrap -Source '$a = 0..10; $b = $x[0..($x.Length - 1)]') -join ' ' | Should -Not -Match 'counts DOWN'
            }
        }
    }

    Context 'Split-Path parameter sets' {
        It 'fires on -LiteralPath with -Leaf' {
            InModuleScope PowerGenAI {
                (Get-GenAIPowerShellTrap -Source '$n = Split-Path -LiteralPath $p -Leaf') -join ' ' | Should -Match 'different parameter sets'
            }
        }
        It 'fires on -LiteralPath with -Parent' {
            InModuleScope PowerGenAI {
                (Get-GenAIPowerShellTrap -Source '$n = Split-Path -LiteralPath $p -Parent') -join ' ' | Should -Match 'different parameter sets'
            }
        }
        It 'stays silent on -Path with -Leaf, which is legal' {
            InModuleScope PowerGenAI {
                (Get-GenAIPowerShellTrap -Source '$n = Split-Path -Path $p -Leaf') -join ' ' | Should -Not -Match 'different parameter sets'
            }
        }
        It 'stays silent on -LiteralPath alone' {
            InModuleScope PowerGenAI {
                (Get-GenAIPowerShellTrap -Source '$n = Split-Path -LiteralPath $p') -join ' ' | Should -Not -Match 'different parameter sets'
            }
        }
    }

    Context 'unknown type' {
        It 'fires on a type that does not exist' {
            InModuleScope PowerGenAI {
                (Get-GenAIPowerShellTrap -Source '$s = [System.Collections.Generic.LinkedHashSet[string]]::new()') -join ' ' | Should -Match 'does not resolve'
            }
        }
        It 'stays silent on real types, including generics' {
            InModuleScope PowerGenAI {
                $src = '$a = [System.Collections.Generic.HashSet[string]]::new()
$b = [System.Collections.Generic.List[string]]::new()
$c = [System.Collections.Generic.Dictionary[string,int]]::new()
$d = [datetime]::UtcNow
$e = [ordered]@{}'
                (Get-GenAIPowerShellTrap -Source $src) -join ' ' | Should -Not -Match 'does not resolve'
            }
        }
    }

    Context 'parameter shadowed by a loop variable' {
        It 'fires when a foreach variable matches a parameter ignoring case' {
            InModuleScope PowerGenAI {
                $src = 'param([string]$Section)
foreach ($section in "a","b") { $section }
if (-not $Section) { "diagnostics" }'
                (Get-GenAIPowerShellTrap -Source $src) -join ' ' | Should -Match 'same name as a parameter'
            }
        }
        It 'stays silent when the loop variable differs by more than case' {
            InModuleScope PowerGenAI {
                $src = 'param([string]$Section)
foreach ($sectionName in "a","b") { $sectionName }'
                (Get-GenAIPowerShellTrap -Source $src) -join ' ' | Should -Not -Match 'same name as a parameter'
            }
        }
    }

    Context 'Stop preference with a bare Write-Error before exit' {
        It 'fires when the diagnostic has no -ErrorAction' {
            InModuleScope PowerGenAI {
                $src = '$ErrorActionPreference = "Stop"
Write-Error "path not found"
exit 2'
                (Get-GenAIPowerShellTrap -Source $src) -join ' ' | Should -Match 'itself TERMINATING'
            }
        }
        It 'stays silent when -ErrorAction Continue is supplied' {
            InModuleScope PowerGenAI {
                $src = '$ErrorActionPreference = "Stop"
Write-Error "path not found" -ErrorAction Continue
exit 2'
                (Get-GenAIPowerShellTrap -Source $src) -join ' ' | Should -Not -Match 'itself TERMINATING'
            }
        }
        It 'stays silent when the preference is not Stop' {
            InModuleScope PowerGenAI {
                (Get-GenAIPowerShellTrap -Source 'Write-Error "x"
exit 2') -join ' ' | Should -Not -Match 'itself TERMINATING'
            }
        }
    }

    Context 'console writes' {
        It 'fires on [Console]::Error.WriteLine' {
            InModuleScope PowerGenAI {
                (Get-GenAIPowerShellTrap -Source '[Console]::Error.WriteLine("boom")') -join ' ' | Should -Match 'bypasses the PowerShell streams'
            }
        }
        It 'stays silent on Write-Error' {
            InModuleScope PowerGenAI {
                (Get-GenAIPowerShellTrap -Source 'Write-Error "boom"') -join ' ' | Should -Not -Match 'bypasses the PowerShell streams'
            }
        }
    }

    Context 'overall behaviour' {
        It 'returns nothing for ordinary correct code' {
            InModuleScope PowerGenAI {
                $src = '[CmdletBinding()]
param([string]$Path, [int]$Top = 10)
$files = Get-ChildItem -LiteralPath $Path -File | Sort-Object Length -Descending | Select-Object -First $Top
foreach ($f in $files) { Write-Output ("{0} {1}" -f $f.Name, $f.Length) }'
                Get-GenAIPowerShellTrap -Source $src | Should -BeNullOrEmpty
            }
        }
        It 'defers to the syntax gate on code that does not parse' {
            InModuleScope PowerGenAI {
                # Reporting a heuristic alongside a real syntax error would say the same failure
                # twice in different words.
                Get-GenAIPowerShellTrap -Source 'foreach ($i in 1,2) { $i } | Sort-Object' | Should -BeNullOrEmpty
            }
        }
        It 'is a no-op on empty input' {
            InModuleScope PowerGenAI {
                Get-GenAIPowerShellTrap -Source ''    | Should -BeNullOrEmpty
                Get-GenAIPowerShellTrap -Source '   ' | Should -BeNullOrEmpty
            }
        }
        It 'never throws on odd input' {
            InModuleScope PowerGenAI {
                { Get-GenAIPowerShellTrap -Source '$x = [ref]$null' } | Should -Not -Throw
                { Get-GenAIPowerShellTrap -Source 'Split-Path' }      | Should -Not -Throw
            }
        }
    }
}
