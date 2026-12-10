$script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

function Import-PowerGenAIForTest {
    # Redirect the app-data root for the WHOLE test process, so any store call that forgets its
    # -Root override (Memory, Sessions, Tasks, history.txt, ...) lands in a disposable scratch
    # directory instead of the developer's real profile. Get-GenAIAppDataRoot
    # (Private/Get-GenAIAppDataRoot.ps1) checks $env:APPDATA FIRST, on every platform - including
    # macOS/Linux, where it is normally unset - so overriding just that one env var is enough to
    # redirect every un-Rooted call, cross-platform, with no product-code change.
    #
    # This has bitten the project four times already: three review probes and one implementer
    # mutation each silently created a real ~/.config/PowerGenAI/Memory (or %APPDATA%\PowerGenAI)
    # on a developer machine, caught only by someone checking manually. The memory store is now
    # also a pure-PowerShell git repo, so a forgotten -Root no longer just writes a stray file - it
    # git-inits inside the user's real profile.
    #
    # ONE directory for the entire test process, not one per file: this function runs once per
    # test file's BeforeAll, and re-pointing APPDATA mid-run would make an earlier file's
    # already-un-Rooted writes land under a now-abandoned directory while later files see a
    # different one - worse than no isolation at all. $env:POWERGENAI_TEST_APPDATA is our own
    # sentinel (set only by this code) that makes repeat calls within one process idempotent; $PID
    # keys the directory name so two concurrent test processes never collide.
    #
    # LEAK NOTE: this mutates $env:APPDATA for the rest of the CURRENT process. Every sanctioned
    # way of running tests (`./build.ps1 -Task Test/CI`, or
    # `pwsh -NoProfile -Command "Invoke-Pester ..."`) launches a fresh pwsh process that exits when
    # the run finishes, so the redirect never reaches a developer's interactive shell. The one way
    # it DOES leak: running Invoke-Pester directly inside an already-open interactive pwsh session
    # (not a subprocess) and then using the module for real in that same session - $env:APPDATA
    # stays pointed at the scratch dir until that shell exits. The one-time warning below exists so
    # that developer notices rather than wondering where their memory/sessions/tasks went.
    #
    # Do NOT remove this as dead code - it is the only thing standing between a forgotten -Root and
    # the developer's real profile.
    if ([string]::IsNullOrWhiteSpace($env:POWERGENAI_TEST_APPDATA)) {
        # Reap scratch dirs left by earlier, now-dead test processes before creating a new one.
        # (Register-EngineEvent -SourceIdentifier PowerShell.Exiting was tried first and does NOT
        # fire for a plain non-interactive `pwsh -File`/`-Command` run - verified: the process exits
        # before the event queue is serviced, so the directory survives. Checking each sibling's PID
        # against the live process table is what actually works for the CI/batch case this project
        # runs tests under, not just an interactive host.) Every directory is named
        # PowerGenAI-TestHarness-<PID>; if that PID is not a running process anymore, its owning
        # test run is long over and the directory is garbage.
        $tempRoot = [IO.Path]::GetTempPath()
        Get-ChildItem -Path $tempRoot -Filter 'PowerGenAI-TestHarness-*' -Directory -ErrorAction SilentlyContinue |
            ForEach-Object {
                if ($_.Name -match '^PowerGenAI-TestHarness-(\d+)$') {
                    $ownerPid = [int]$Matches[1]
                    if (-not (Get-Process -Id $ownerPid -ErrorAction SilentlyContinue)) {
                        Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
                    }
                }
            }

        $testAppDataRoot = Join-Path $tempRoot "PowerGenAI-TestHarness-$PID"
        New-Item -ItemType Directory -Path $testAppDataRoot -Force | Out-Null
        $env:POWERGENAI_TEST_APPDATA = $testAppDataRoot
        Write-Warning (
            "PowerGenAI tests redirected `$env:APPDATA to '$testAppDataRoot' for this process. " +
            'If this is an interactive shell, start a new one before using the module for real.'
        )
    }
    $env:APPDATA = $env:POWERGENAI_TEST_APPDATA

    # The module under test, in a known-fresh state, in the global session so Pester can see it.
    #
    # This used to be `Import-Module -Force` on every call - once per test file, 230+ times a run.
    # Re-importing re-reads and re-compiles ~290 source files and throws away every compiled
    # function body, so each file paid for it again on first use. Measured on Linux (direct
    # Invoke-Pester, 2,129 tests): 43.9 s that way, 37.7 s importing once. The Windows runner is
    # where it is expected to matter - every dot-sourced file is also scanned there, and per-file
    # overhead was 357 of that run's 511 seconds - but that is an inference until a Windows run
    # prints the "Module set-up" line build.ps1 now reports from $global:PowerGenAITestTiming.
    #
    # So: import ONCE, snapshot the module's script-scope variables, and on every later call put
    # them back (Restore-PowerGenAITestState). What a test file is promised is unchanged - it
    # starts from the state a fresh import leaves - without paying for the import.
    #
    # A fresh import still happens when it has to:
    #   - the loaded module is not the instance that was snapshotted (a test imported the module
    #     itself, possibly under a deliberately odd environment - that state is not canonical);
    #   - $env:POWERGENAI_TEST_FRESH_IMPORT is set: the old behaviour, for bisecting a failure
    #     that might be state leaking between files in a way the snapshot does not cover (it is
    #     a SHALLOW copy: a test that mutates an object INSIDE a module collection in place, and
    #     does not put it back, is the one thing that survives).
    $loaded = Get-Module PowerGenAI
    $reuse = [string]::IsNullOrWhiteSpace($env:POWERGENAI_TEST_FRESH_IMPORT) -and $loaded -and
        $global:PowerGenAITestSnapshot -and [object]::ReferenceEquals($loaded, $global:PowerGenAITestSnapshot.Module)
    if (-not $global:PowerGenAITestTiming) { $global:PowerGenAITestTiming = @{ Imports = 0; ImportMs = 0; Restores = 0; RestoreMs = 0 } }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    if ($reuse) {
        Restore-PowerGenAITestState
        $global:PowerGenAITestTiming.Restores++
        $global:PowerGenAITestTiming.RestoreMs += $clock.ElapsedMilliseconds
        return
    }
    Import-Module (Join-Path $script:RepoRoot 'PowerGenAI.psd1') -Force -Global
    $global:PowerGenAITestTiming.Imports++
    $global:PowerGenAITestTiming.ImportMs += $clock.ElapsedMilliseconds

    # Module load calls Import-GenAIMemoryStore, which reads the REAL per-user memory store off
    # disk (Get-GenAIAppDataRoot\Memory) and populates $script:GenAIMemory/$script:GenAIMemoryIndex.
    # That's correct product behavior but makes tests non-hermetic: on any machine (or CI runner)
    # where a real memory has been saved via /remember, tests that assume an empty standing prompt
    # start failing for reasons unrelated to their subject. Reset the cache here, in the module's
    # own scope, so every test file starts from a known-empty store regardless of what's on disk.
    # Do NOT remove this as dead code - it's the only thing keeping tests independent of
    # developer/runner state.
    InModuleScope PowerGenAI {
        $script:GenAIMemory = @()
        $script:GenAIMemoryIndex = ''
    }
    Save-PowerGenAITestState
}

function Copy-PowerGenAITestValue {
    # One level deep, which is what "a test added a key / appended an item / reassigned the
    # variable" needs. Strings, numbers and $null are immutable and returned as they are.
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [hashtable]) { return , $Value.Clone() }
    if ($Value -is [System.Collections.Specialized.OrderedDictionary]) {
        $copy = [ordered]@{}
        foreach ($k in $Value.Keys) { $copy[$k] = $Value[$k] }
        return , $copy
    }
    if ($Value -is [array]) { return , $Value.Clone() }
    if ($Value -is [System.ICloneable] -and $Value -isnot [string]) { return , $Value.Clone() }
    $type = $Value.GetType()
    if ($type.IsGenericType -and $type.GetConstructor(@($type))) { return , $type.GetConstructor(@($type)).Invoke(@(, $Value)) }   # List<T>, HashSet<T>, Queue<T>, Dictionary<,>...
    return , $Value
}

function Get-PowerGenAITestVariable {
    # The module's own script-scope variables: everything the loader and the dot-sourced files
    # assigned, minus what PowerShell itself puts in every scope (those are Constant, ReadOnly or
    # AllScope, or are the per-invocation automatics named here).
    $automatic = @('PSScriptRoot', 'PSCommandPath', 'MyInvocation', 'PSBoundParameters', 'args', 'input', 'this', '_', 'PSItem',
        'foreach', 'switch', 'Matches', 'LASTEXITCODE', 'StackTrace', 'Error', 'null', 'true', 'false', 'PSCmdlet')
    $module = Get-Module PowerGenAI
    @(& $module { Get-Variable -Scope Script }) | Where-Object { $_.Options -eq 'None' -and $_.Name -notin $automatic }
}

function Save-PowerGenAITestState {
    $values = @{}
    foreach ($v in Get-PowerGenAITestVariable) { $values[$v.Name] = Copy-PowerGenAITestValue -Value $v.Value }
    $global:PowerGenAITestSnapshot = @{ Module = (Get-Module PowerGenAI); Values = $values }
}

function Restore-PowerGenAITestState {
    # Put every module variable back to its post-import value, and remove any the previous test
    # file created (a variable that does not exist reads as $null, which is what a fresh import
    # would give). Each restore hands out a NEW copy, so the snapshot itself is never mutated.
    $snapshot = $global:PowerGenAITestSnapshot.Values
    $module = $global:PowerGenAITestSnapshot.Module
    $current = @(Get-PowerGenAITestVariable | ForEach-Object { $_.Name })
    $stale = @($current | Where-Object { -not $snapshot.ContainsKey($_) })
    $fresh = @{}
    foreach ($name in $snapshot.Keys) { $fresh[$name] = Copy-PowerGenAITestValue -Value $snapshot[$name] }
    & $module {
        param($Stale, $Fresh)
        foreach ($name in $Stale) { Remove-Variable -Name $name -Scope Script -Force -ErrorAction SilentlyContinue }
        foreach ($name in $Fresh.Keys) { Set-Variable -Name $name -Scope Script -Value $Fresh[$name] -Force }
    } $stale $fresh
}

function New-GatewayResponse {
    # Builds the OpenAI-style shape the real gateway returns: choices[0].message.content
    param([string]$Content)
    [pscustomobject]@{
        choices = @(
            [pscustomobject]@{ message = [pscustomobject]@{ content = $Content } }
        )
    }
}

Export-ModuleMember -Function Import-PowerGenAIForTest, New-GatewayResponse
