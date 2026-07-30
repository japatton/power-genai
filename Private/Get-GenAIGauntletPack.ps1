function Get-GenAIGauntletPack {
    <#
    .SYNOPSIS
        Discovers, parses and lints gauntlet packs (built-in and user), returning one record per pack.
    .DESCRIPTION
        A pack is a folder of DATA - never code - so a user-supplied pack cannot widen the trust
        surface of a feature whose whole risk is that it executes generated scripts:

            <pack>/pack.psd1              name, description, specs list
            <pack>/specs/NN-<id>.md       the spec sheet, sent verbatim as the model's user turn
            <pack>/cases/NN-<id>.psd1     fixture manifest + declarative assertions

        Built-ins ship under <module>\Gauntlet\packs; user packs live under
        %APPDATA%\PowerGenAI\Gauntlet, mirroring how Import-GenAISkill layers built-in and user
        skills. A user pack whose name collides with a built-in wins, so a site can correct a
        shipped pack without editing the deployment.

        Every pack is LINTED here rather than at run time. A pack that names a missing spec, uses an
        unknown assertion type, or reaches outside its fixture with an absolute or traversing path
        is returned with IsValid = $false and an Error explaining why - discovered before a model
        call is spent, not after.

        Import-PowerShellDataFile is used deliberately: unlike dot-sourcing a .ps1, it parses data
        and will not execute code, which is what makes "packs are data" an enforced property rather
        than a convention.
    .PARAMETER BuiltinPath
        Directory holding built-in packs. Defaults to <module>\Gauntlet\packs.
    .PARAMETER Path
        Extra pack directories to search, highest precedence last.
    .PARAMETER Name
        Return only the pack with this name.
    .EXAMPLE
        Get-GenAIGauntletPack | Where-Object IsValid
    .NOTES
        PowerShell 7.6+. Private (not exported). No model calls, no execution.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)][string]$BuiltinPath,
        [Parameter(Mandatory = $false)][string[]]$Path,
        [Parameter(Mandatory = $false)][string]$Name
    )

    $knownAssertions = @(
        'exitCode', 'stdoutMatch', 'stdoutNotMatch', 'stderrMatch', 'infoMatch',
        'orderBefore', 'fileExists', 'fileAbsent', 'fileMatch', 'csvColumns', 'csvCell',
        'sourceMatch', 'sourceNotMatch'
    )
    # Required keys per assertion type. Missing keys are a lint failure, not a run-time surprise.
    $requiredKeys = @{
        exitCode       = @('value')
        stdoutMatch    = @('pattern')
        stdoutNotMatch = @('pattern')
        stderrMatch    = @('pattern')
        infoMatch      = @('pattern')
        orderBefore    = @('first', 'second')
        fileExists     = @('path')
        fileAbsent     = @('path')
        fileMatch      = @('path', 'pattern')
        csvColumns     = @('path', 'columns')
        csvCell        = @('path', 'row', 'column', 'value')
        sourceMatch    = @('pattern')
        sourceNotMatch = @('pattern')
    }

    if (-not $BuiltinPath) { $BuiltinPath = Join-Path $PSScriptRoot '..\Gauntlet\packs' }
    $roots = @()
    if (Test-Path -LiteralPath $BuiltinPath) { $roots += (Resolve-Path -LiteralPath $BuiltinPath).Path }
    $userRoot = Join-Path (Get-GenAIAppDataRoot) 'Gauntlet'
    if (Test-Path -LiteralPath $userRoot) { $roots += $userRoot }
    if ($Path) { foreach ($p in $Path) { if (Test-Path -LiteralPath $p) { $roots += (Resolve-Path -LiteralPath $p).Path } } }

    # A path is safe only if it stays inside the fixture: no rooted paths, no traversal. Checked as
    # text because the fixture directory does not exist yet at lint time.
    function Test-SafeRelativePath {
        param([string]$Candidate)
        if ([string]::IsNullOrWhiteSpace($Candidate)) { return $false }
        if ([IO.Path]::IsPathRooted($Candidate)) { return $false }
        if ($Candidate -match '(^|[\\/])\.\.([\\/]|$)') { return $false }
        if ($Candidate -match '^[A-Za-z]:') { return $false }
        return $true
    }

    $byName = [ordered]@{}

    foreach ($root in $roots) {
        foreach ($dir in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            $manifestPath = Join-Path $dir.FullName 'pack.psd1'
            $record = [ordered]@{
                Name = $dir.Name; Description = ''; Root = $dir.FullName
                Specs = @(); IsValid = $false; Error = ''
            }

            if (-not (Test-Path -LiteralPath $manifestPath)) {
                $record.Error = 'no pack.psd1'
                $byName[$dir.Name] = [pscustomobject]$record
                continue
            }

            $manifest = $null
            try { $manifest = Import-PowerShellDataFile -LiteralPath $manifestPath -ErrorAction Stop }
            catch {
                $record.Error = "pack.psd1 is not valid PowerShell data: $($_.Exception.Message)"
                $byName[$dir.Name] = [pscustomobject]$record
                continue
            }

            if ($manifest.ContainsKey('name') -and $manifest['name']) { $record.Name = [string]$manifest['name'] }
            if ($manifest.ContainsKey('description')) { $record.Description = [string]$manifest['description'] }

            $specIds = @()
            if ($manifest.ContainsKey('specs')) { $specIds = @($manifest['specs']) }
            if ($specIds.Count -eq 0) {
                $record.Error = 'pack.psd1 lists no specs'
                $byName[$record.Name] = [pscustomobject]$record
                continue
            }

            $specs = @()
            $problems = @()
            foreach ($id in $specIds) {
                $specFile = Join-Path $dir.FullName "specs\$id.md"
                $caseFile = Join-Path $dir.FullName "cases\$id.psd1"
                if (-not (Test-Path -LiteralPath $specFile)) { $problems += "spec '$id' has no specs\$id.md"; continue }
                if (-not (Test-Path -LiteralPath $caseFile)) { $problems += "spec '$id' has no cases\$id.psd1"; continue }

                $caseData = $null
                try { $caseData = Import-PowerShellDataFile -LiteralPath $caseFile -ErrorAction Stop }
                catch { $problems += "spec '$id' cases file is not valid PowerShell data: $($_.Exception.Message)"; continue }

                $cases = @()
                if ($caseData.ContainsKey('cases')) { $cases = @($caseData['cases']) }
                if ($cases.Count -eq 0) { $problems += "spec '$id' defines no cases"; continue }

                foreach ($case in $cases) {
                    $caseName = if ($case.ContainsKey('name')) { [string]$case['name'] } else { '<unnamed>' }

                    foreach ($key in @('fixture', 'fixtureBytes', 'fixtureLinks')) {
                        if (-not $case.ContainsKey($key) -or -not $case[$key]) { continue }
                        foreach ($f in @($case[$key].Keys)) {
                            if (-not (Test-SafeRelativePath $f)) {
                                $problems += "spec '$id' case '$caseName' $key path '$f' must be relative and must not traverse"
                            }
                            # a link's TARGET is a path too, and must be confined just like its name
                            if ($key -eq 'fixtureLinks' -and -not (Test-SafeRelativePath ([string]$case[$key][$f]))) {
                                $problems += "spec '$id' case '$caseName' fixtureLinks target '$($case[$key][$f])' must be relative and must not traverse"
                            }
                        }
                    }
                    if ($case.ContainsKey('fixtureDirs') -and $case['fixtureDirs']) {
                        foreach ($f in @($case['fixtureDirs'])) {
                            if (-not (Test-SafeRelativePath $f)) {
                                $problems += "spec '$id' case '$caseName' fixtureDirs path '$f' must be relative and must not traverse"
                            }
                        }
                    }
                    $assertions = @()
                    if ($case.ContainsKey('assert')) { $assertions = @($case['assert']) }
                    if ($assertions.Count -eq 0) {
                        # A case that asserts nothing always passes, which is worse than no case at
                        # all: it reports coverage it does not have.
                        $problems += "spec '$id' case '$caseName' has no assertions"
                    }
                    foreach ($a in $assertions) {
                        $t = if ($a.ContainsKey('type')) { [string]$a['type'] } else { '' }
                        if ($t -notin $knownAssertions) {
                            $problems += "spec '$id' case '$caseName' uses unknown assertion type '$t'"
                            continue
                        }
                        foreach ($k in $requiredKeys[$t]) {
                            if (-not $a.ContainsKey($k)) {
                                $problems += "spec '$id' case '$caseName' assertion '$t' is missing '$k'"
                            }
                        }
                        if ($a.ContainsKey('path') -and -not (Test-SafeRelativePath ([string]$a['path']))) {
                            $problems += "spec '$id' case '$caseName' assertion path '$($a['path'])' must be relative and must not traverse"
                        }
                    }
                }

                $specs += [pscustomobject]@{
                    Id       = [string]$id
                    SpecPath = $specFile
                    Cases    = $cases
                }
            }

            $record.Specs = $specs
            if ($problems.Count -gt 0) { $record.Error = ($problems -join '; ') }
            else { $record.IsValid = $true }
            # Later roots win, so a user pack may replace a built-in of the same name.
            $byName[$record.Name] = [pscustomobject]$record
        }
    }

    $all = @($byName.Values)
    if ($Name) { $all = @($all | Where-Object { $_.Name -eq $Name }) }
    return @($all)
}
