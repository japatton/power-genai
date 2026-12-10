#requires -Version 7.0
Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force
Import-PowerGenAIForTest

Describe 'Test-GenAIGauntletBackend — gates 1 and 2' {

    BeforeEach {
        # Snapshot and clear every variable the gates read, so one test cannot leak into another.
        $script:saved = @{}
        foreach ($n in 'POWERGENAI_ENABLE_GAUNTLET','POWERGENAI_GAUNTLET_BACKEND',
                       'POWERGENAI_GAUNTLET_DEV_UNSANDBOXED','POWERGENAI_GAUNTLET_SECRET',
                       'POWERGENAI_GAUNTLET_VAULT') {
            $script:saved[$n] = [Environment]::GetEnvironmentVariable($n)
            [Environment]::SetEnvironmentVariable($n, $null)
        }
    }
    AfterEach {
        foreach ($n in $script:saved.Keys) { [Environment]::SetEnvironmentVariable($n, $script:saved[$n]) }
    }

    It 'gate 1: refuses when POWERGENAI_ENABLE_GAUNTLET is unset' {
        InModuleScope PowerGenAI {
            $b = Test-GenAIGauntletBackend
            $b.Qualified | Should -BeFalse
            $b.Reason | Should -Match 'POWERGENAI_ENABLE_GAUNTLET is not set'
        }
    }

    It 'gate 1 fires even when a backend IS named — both gates are required' {
        $env:POWERGENAI_GAUNTLET_BACKEND = 'dev-unsandboxed'
        InModuleScope PowerGenAI {
            (Test-GenAIGauntletBackend).Reason | Should -Match 'POWERGENAI_ENABLE_GAUNTLET'
        }
    }

    It 'gate 2: refuses when no backend is named, and does NOT pick a default' {
        $env:POWERGENAI_ENABLE_GAUNTLET = '1'
        InModuleScope PowerGenAI {
            $b = Test-GenAIGauntletBackend
            $b.Qualified | Should -BeFalse
            $b.Reason | Should -Match 'names the required isolation and is not set'
            $b.Reason | Should -Match 'will not choose an isolation level on your behalf'
        }
    }

    It 'refuses an unknown backend name rather than falling back' {
        $env:POWERGENAI_ENABLE_GAUNTLET = '1'
        InModuleScope PowerGenAI {
            $b = Test-GenAIGauntletBackend -Backend 'something-else'
            $b.Qualified | Should -BeFalse
            $b.Reason | Should -Match "Unknown backend"
        }
    }

    It 'refuses the reserved appcontainer backend as not-implemented, not as something weaker' {
        $env:POWERGENAI_ENABLE_GAUNTLET = '1'
        InModuleScope PowerGenAI {
            $b = Test-GenAIGauntletBackend -Backend 'appcontainer'
            $b.Qualified | Should -BeFalse
            $b.Reason | Should -Match 'reserved but not implemented'
        }
    }

    It 'account backend refuses without an account name' {
        $env:POWERGENAI_ENABLE_GAUNTLET = '1'
        InModuleScope PowerGenAI {
            $b = Test-GenAIGauntletBackend -Backend 'account:'
            $b.Qualified | Should -BeFalse
        }
    }

    # The account checks only run on Windows, and need the LocalAccounts cmdlets to mock. Verified on
    # WIN-CI; skipped everywhere else.
    Context 'account backend: the unprivileged-account check' -Skip:(-not ($IsWindows -and (Get-Command Get-LocalUser -ErrorAction SilentlyContinue) -and (Get-Command Get-LocalGroupMember -ErrorAction SilentlyContinue))) {

        It 'refuses when Administrators membership cannot be read (fails closed, not open)' {
            # Regression: the read was wrapped in an empty catch, so a failure left an empty member
            # list and the check passed. Get-LocalGroupMember really does throw on a group holding
            # an orphaned SID.
            $env:POWERGENAI_ENABLE_GAUNTLET = '1'
            InModuleScope PowerGenAI {
                Mock Get-LocalUser { [pscustomobject]@{ Name = 'gauntlet-x'; Enabled = $true } }
                Mock Get-LocalGroupMember { throw 'Failed to compare two elements in the array.' }
                $b = Test-GenAIGauntletBackend -Backend 'account:gauntlet-x'
                $b.Qualified | Should -BeFalse
                $b.Reason | Should -Match 'Could not read the Administrators group'
                $b.Reason | Should -Match 'Failed to compare two elements'
            }
        }

        It 'refuses an account that is a member of Administrators' {
            $env:POWERGENAI_ENABLE_GAUNTLET = '1'
            InModuleScope PowerGenAI {
                Mock Get-LocalUser { [pscustomobject]@{ Name = 'gauntlet-x'; Enabled = $true } }
                Mock Get-LocalGroupMember { [pscustomobject]@{ Name = 'HOST\gauntlet-x' } }
                $b = Test-GenAIGauntletBackend -Backend 'account:gauntlet-x'
                $b.Qualified | Should -BeFalse
                $b.Reason | Should -Match 'member of Administrators'
            }
        }
    }

    Context 'dev-unsandboxed' {

        It 'demands its own second opt-in' -Skip:($IsWindows) {
            $env:POWERGENAI_ENABLE_GAUNTLET = '1'
            InModuleScope PowerGenAI {
                $b = Test-GenAIGauntletBackend -Backend 'dev-unsandboxed'
                $b.Qualified | Should -BeFalse
                $b.Reason | Should -Match 'POWERGENAI_GAUNTLET_DEV_UNSANDBOXED=1'
            }
        }

        It 'qualifies with both opt-ins, and says plainly that there is no isolation' -Skip:($IsWindows) {
            $env:POWERGENAI_ENABLE_GAUNTLET = '1'
            $env:POWERGENAI_GAUNTLET_DEV_UNSANDBOXED = '1'
            InModuleScope PowerGenAI {
                $b = Test-GenAIGauntletBackend -Backend 'dev-unsandboxed'
                $b.Qualified | Should -BeTrue
                $b.Reason | Should -Match 'NO ISOLATION'
            }
        }

        It 'refuses on Windows regardless of opt-ins' -Skip:(-not $IsWindows) {
            $env:POWERGENAI_ENABLE_GAUNTLET = '1'
            $env:POWERGENAI_GAUNTLET_DEV_UNSANDBOXED = '1'
            InModuleScope PowerGenAI {
                $b = Test-GenAIGauntletBackend -Backend 'dev-unsandboxed'
                $b.Qualified | Should -BeFalse
                $b.Reason | Should -Match 'refuses on Windows'
            }
        }
    }

    Context 'credential retrieval fails closed' {

        # Microsoft.PowerShell.SecretManagement is an optional dependency and is NOT installed on
        # every host - WIN-CI does not have it, which made these three tests pass on a dev Mac and
        # fail in CI with "Could not find Command Get-Secret", because Pester cannot mock a command
        # that does not exist. Declaring a stub inside the module scope gives Mock something to
        # attach to, so the LOGIC is tested wherever the suite runs.
        BeforeEach {
            InModuleScope PowerGenAI {
                if (-not (Get-Command Get-Secret -ErrorAction SilentlyContinue)) {
                    function global:Get-Secret { param($Name, $Vault, $ErrorAction) }
                }
            }
        }

        It 'never returns a credential when the vault module is absent' {
            InModuleScope PowerGenAI {
                Mock Get-Module { $null } -ParameterFilter { $ListAvailable -and $Name -eq 'Microsoft.PowerShell.SecretManagement' }
                $c = Get-GenAIGauntletCredential -AccountName 'x'
                $c.Credential | Should -BeNullOrEmpty
                $c.Reason | Should -Match 'not installed'
            }
        }

        It 'refuses a plaintext String secret instead of converting it' {
            InModuleScope PowerGenAI {
                Mock Get-Module { [pscustomobject]@{ Name = 'Microsoft.PowerShell.SecretManagement' } } -ParameterFilter { $ListAvailable }
                Mock Get-Secret { 'hunter2' }
                $c = Get-GenAIGauntletCredential -AccountName 'x'
                $c.Credential | Should -BeNullOrEmpty
                $c.Reason | Should -Match 'expected a PSCredential or SecureString'
            }
        }

        It 'surfaces a vault failure as a refusal, never a prompt' {
            InModuleScope PowerGenAI {
                Mock Get-Module { [pscustomobject]@{ Name = 'Microsoft.PowerShell.SecretManagement' } } -ParameterFilter { $ListAvailable }
                Mock Get-Secret { throw 'vault sealed' }
                Mock Read-Host { throw 'PROMPTED - this must never happen' }
                $c = Get-GenAIGauntletCredential -AccountName 'x'
                $c.Credential | Should -BeNullOrEmpty
                $c.Reason | Should -Match 'vault sealed'
                Should -Invoke Read-Host -Times 0 -Exactly
            }
        }

        It 'accepts a SecureString secret and wraps it for the account' {
            InModuleScope PowerGenAI {
                Mock Get-Module { [pscustomobject]@{ Name = 'Microsoft.PowerShell.SecretManagement' } } -ParameterFilter { $ListAvailable }
                Mock Get-Secret { ConvertTo-SecureString 'pw' -AsPlainText -Force }
                $c = Get-GenAIGauntletCredential -AccountName 'sandbox'
                $c.Credential | Should -Not -BeNullOrEmpty
                $c.Credential.UserName | Should -Be 'sandbox'
            }
        }
    }
}

Describe 'Invoke-GenAIGauntletSandbox — the last gate before execution' {

    It 'refuses an unqualified backend outright' {
        InModuleScope PowerGenAI {
            $r = Invoke-GenAIGauntletSandbox -ScriptText 'exit 0' -WorkDir $TestDrive `
                    -Backend ([pscustomobject]@{ Qualified = $false; Reason = 'gate 2 failed'; Kind = 'account' })
            $r.Ran | Should -BeFalse
            $r.Refused | Should -Be 'backend-not-qualified'
            $r.Detail | Should -Match 'gate 2 failed'
        }
    }

    It 'refuses a backend kind with no executor rather than running unprotected' {
        InModuleScope PowerGenAI {
            $r = Invoke-GenAIGauntletSandbox -ScriptText 'exit 0' -WorkDir $TestDrive `
                    -Backend ([pscustomobject]@{ Qualified = $true; Kind = 'appcontainer'; Reason = ''; AccountName = ''; Credential = $null })
            $r.Ran | Should -BeFalse
            $r.Refused | Should -Be 'backend-not-implemented'
        }
    }

    It 'reports a missing fixture directory instead of creating one' {
        InModuleScope PowerGenAI {
            $missing = Join-Path $TestDrive 'does-not-exist'
            $r = Invoke-GenAIGauntletSandbox -ScriptText 'exit 0' -WorkDir $missing `
                    -Backend ([pscustomobject]@{ Qualified = $true; Kind = 'dev-unsandboxed'; Reason = ''; AccountName = ''; Credential = $null })
            $r.Ran | Should -BeFalse
            $r.Refused | Should -Be 'no-workdir'
            Test-Path -LiteralPath $missing | Should -BeFalse
        }
    }

    It 'never throws — every failure comes back as a record' {
        InModuleScope PowerGenAI {
            { Invoke-GenAIGauntletSandbox -ScriptText '' -WorkDir 'Z:\nope' -Backend ([pscustomobject]@{ Qualified = $true; Kind = 'nonsense' }) } |
                Should -Not -Throw
        }
    }
}

Describe 'Test-GenAIGauntletScript — static pre-flight' {

    It 'allows an ordinary script' {
        InModuleScope PowerGenAI {
            $r = Test-GenAIGauntletScript -Source "[CmdletBinding()]`nparam([string]`$Path)`nGet-ChildItem -LiteralPath `$Path | Select-Object Name"
            $r.Refused | Should -BeNullOrEmpty
        }
    }

    It 'refuses a script that does not parse, naming the line' {
        InModuleScope PowerGenAI {
            $r = Test-GenAIGauntletScript -Source "foreach (`$i in 1,2) { `$i } | Sort-Object"
            $r.Refused | Should -Be 'parse-error'
            $r.Detail | Should -Match 'line \d+'
        }
    }

    It 'refuses an empty script' {
        InModuleScope PowerGenAI {
            (Test-GenAIGauntletScript -Source '').Refused | Should -Be 'empty-script'
        }
    }

    It 'refuses each forbidden category' {
        InModuleScope PowerGenAI {
            (Test-GenAIGauntletScript -Source 'Remove-Item -LiteralPath x').Refused         | Should -Be 'destructive-cmdlet'
            (Test-GenAIGauntletScript -Source 'Invoke-WebRequest -Uri http://x').Refused    | Should -Be 'network-process-or-codegen'
            (Test-GenAIGauntletScript -Source 'Invoke-Expression $x').Refused               | Should -Be 'network-process-or-codegen'
            (Test-GenAIGauntletScript -Source 'Start-Process cmd.exe').Refused              | Should -Be 'network-process-or-codegen'
            (Test-GenAIGauntletScript -Source 'New-Object -ComObject Excel.Application').Refused | Should -Be 'com-or-network-object'
        }
    }

    It 'warns without refusing on constructs whose output the sandbox cannot capture' {
        InModuleScope PowerGenAI {
            $r = Test-GenAIGauntletScript -Source '[Console]::Error.WriteLine("x")'
            $r.Refused | Should -BeNullOrEmpty -Because 'this is a fidelity problem, not a safety one'
            ($r.Warnings -join ' ') | Should -Match 'cannot capture'

            $w = Test-GenAIGauntletScript -Source 'Write-Host "hello"'
            $w.Refused | Should -BeNullOrEmpty
            ($w.Warnings -join ' ') | Should -Match 'information stream'
        }
    }
}

Describe 'New-GenAIGauntletFixture' {

    It 'materialises files, creates parent directories, and expands {fx}' {
        InModuleScope PowerGenAI {
            $case = @{
                name = 'demo'
                fixture = @{ 'in\a.csv' = "id`n1"; 'top.txt' = 'x' }
                parameters = @{ Path = '{fx}\in'; Depth = 3 }
            }
            $fx = New-GenAIGauntletFixture -Case $case -Root $TestDrive
            Test-Path -LiteralPath (Join-Path $fx.Path 'in\a.csv') | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $fx.Path 'top.txt')  | Should -BeTrue
            $fx.Parameters['Path'] | Should -Be (Join-Path $fx.Path 'in')
            $fx.Parameters['Depth'] | Should -Be 3 -Because 'non-string values pass through untouched'
        }
    }

    It 'builds exact-size files, empty directories, and symlinks — all from data' {
        InModuleScope PowerGenAI {
            $case = @{
                name         = 'links'
                fixtureDirs  = @('root\sub')
                fixtureBytes = @{ 'root\a.txt' = 10; 'root\sub\c.txt' = 30 }
                fixtureLinks = @{ 'root\sub\loop' = 'root' }
                parameters   = @{ Path = '{fx}\root' }
            }
            $fx = New-GenAIGauntletFixture -Case $case -Root $TestDrive
            $loopPath = Join-Path $fx.Path 'root/sub/loop'
            # The loop MUST be removed before the block ends. Pester's Clear-TestDrive enumerates
            # TestDrive with GetFileSystemEntries(..., AllDirectories), which on Windows FOLLOWS a
            # directory symlink - so a root\sub\loop -> root cycle recursed until OutOfMemory, after
            # ~97s on Pester 5 and ~590s on Pester 6, on every WIN-CI run. Linux's enumeration does
            # not follow the link, so only the Windows runner ever paid for it. Delete the LINK
            # itself (non-recursive), never the target.
            try {
                $a = Get-Item -LiteralPath (Join-Path $fx.Path 'root/a.txt')
                $a.Length | Should -Be 10 -Because 'fixtureBytes must give an EXACT size; Set-Content would add a trailing newline'
                (Get-Item -LiteralPath (Join-Path $fx.Path 'root/sub/c.txt')).Length | Should -Be 30

                $link = Get-Item -LiteralPath $loopPath -Force
                [bool]($link.Attributes -band [IO.FileAttributes]::ReparsePoint) | Should -BeTrue -Because 'the loop must be a real symlink or the spec cannot be tested'
                $link.ResolvedTarget | Should -Be (Get-Item -LiteralPath (Join-Path $fx.Path 'root')).FullName
            }
            finally {
                if (Test-Path -LiteralPath $loopPath) { [System.IO.Directory]::Delete($loopPath, $false) }
            }
            Test-Path -LiteralPath $loopPath | Should -BeFalse -Because 'a surviving loop hangs TestDrive cleanup on Windows'
            Test-Path -LiteralPath (Join-Path $fx.Path 'root/a.txt') | Should -BeTrue -Because 'deleting the link must not touch its target'
        }
    }

    It 'refuses a symlink whose TARGET escapes the fixture, not just its name' {
        InModuleScope PowerGenAI {
            $bad = @{ name = 'esc'; fixtureLinks = @{ 'link' = '..\..\etc' }; parameters = @{} }
            { New-GenAIGauntletFixture -Case $bad -Root $TestDrive } | Should -Throw -ExpectedMessage '*not confined*'
        }
    }

    It 'throws rather than writing outside the fixture' {
        InModuleScope PowerGenAI {
            $bad = @{ name = 'esc'; fixture = @{ '..\escape.txt' = 'x' }; parameters = @{} }
            { New-GenAIGauntletFixture -Case $bad -Root $TestDrive } | Should -Throw -ExpectedMessage '*not confined*'
        }
    }
}
