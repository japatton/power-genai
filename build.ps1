[CmdletBinding()]
param(
    [ValidateSet('Bootstrap', 'Lint', 'Test', 'CI', 'Package')]
    [string]$Task = 'CI',

    # Package only: where the zip and its manifest are written. Defaults to .\dist.
    [string]$OutputPath
)

$ErrorActionPreference = 'Stop'

# PowerGenAI targets PowerShell 7.6+ (see CLAUDE.md). When invoked from Windows PowerShell,
# re-execute under pwsh so lint and tests run on the actual target runtime.
if ($PSVersionTable.PSVersion.Major -lt 7) {
    $pwshCmd = Get-Command pwsh -ErrorAction SilentlyContinue
    if (-not $pwshCmd) {
        $fallbackPwsh = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
        if (Test-Path $fallbackPwsh) { $pwshCmd = $fallbackPwsh }
        else {
            Write-Host 'PowerShell 7 (pwsh) is required: winget install Microsoft.PowerShell' -ForegroundColor Red
            exit 1
        }
    }
    & $pwshCmd -NoProfile -File $PSCommandPath -Task $Task -OutputPath $OutputPath
    exit $LASTEXITCODE
}
Write-Host ("Runtime: PowerShell " + $PSVersionTable.PSVersion) -ForegroundColor DarkGray

$repoRoot = $PSScriptRoot

function Invoke-Bootstrap {
    Write-Host '== Bootstrap ==' -ForegroundColor Cyan
    if (-not (Get-PackageProvider -Name NuGet -ErrorAction SilentlyContinue)) {
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope CurrentUser | Out-Null
    }
    if ((Get-PSRepository -Name PSGallery).InstallationPolicy -ne 'Trusted') {
        Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
    }
    # Pester 6.x, bounded above so the next major can't arrive unannounced. Pester 6 changed mock
    # semantics: a call matching no -ParameterFilter with no default mock now THROWS instead of
    # invoking the original command. A box that only has Pester 5 installed (WIN-CI did) gets 6
    # added alongside; Invoke-Test then loads 6 explicitly.
    $havePester6 = Get-Module -ListAvailable Pester |
        Where-Object { $_.Version -ge [version]'6.0.0' -and $_.Version -lt [version]'7.0.0' }
    if (-not $havePester6) {
        Write-Host 'Installing Pester 6.x...' -ForegroundColor Yellow
        Install-Module Pester -MinimumVersion 6.0.0 -MaximumVersion 6.99.99 -Scope CurrentUser -Force -SkipPublisherCheck
    }
    if (-not (Get-Module -ListAvailable PSScriptAnalyzer)) {
        Write-Host 'Installing PSScriptAnalyzer...' -ForegroundColor Yellow
        Install-Module PSScriptAnalyzer -Scope CurrentUser -Force
    }
    Write-Host 'Bootstrap OK.' -ForegroundColor Green
}

function Invoke-Lint {
    Write-Host '== Lint ==' -ForegroundColor Cyan
    Import-Module PSScriptAnalyzer -ErrorAction Stop
    $settings = Join-Path $repoRoot 'PSScriptAnalyzerSettings.psd1'
    $targets = @(
        (Join-Path $repoRoot 'Public'),
        (Join-Path $repoRoot 'Private'),
        (Join-Path $repoRoot 'PowerGenAI.psm1'),
        (Join-Path $repoRoot 'build.ps1')
    )
    $results = @()
    foreach ($t in $targets) {
        if (Test-Path $t) {
            $r = Invoke-ScriptAnalyzer -Path $t -Recurse -Settings $settings
            if ($r) { $results += $r }
        }
    }
    if ($results.Count -gt 0) { $results | Format-Table -AutoSize | Out-String | Write-Host }
    $errCount = @($results | Where-Object { $_.Severity -eq 'Error' }).Count
    if ($errCount -gt 0) { throw "PSScriptAnalyzer found $errCount error(s)." }
    Write-Host ("Lint OK ({0} finding(s), 0 errors)." -f $results.Count) -ForegroundColor Green
}

function Invoke-Test {
    Write-Host '== Test ==' -ForegroundColor Cyan
    Get-Module Pester | Remove-Module -Force -ErrorAction SilentlyContinue
    Import-Module Pester -MinimumVersion 6.0.0 -MaximumVersion 6.99.99 -Force -ErrorAction Stop
    $config = New-PesterConfiguration
    $config.Run.Path = Join-Path $repoRoot 'tests'
    $config.Run.PassThru = $true
    $config.Run.Exit = $false
    $config.TestResult.Enabled = $true
    $config.TestResult.OutputPath = Join-Path $repoRoot 'testResults.xml'
    $config.TestResult.OutputFormat = 'NUnitXml'
    $config.CodeCoverage.Enabled = $true
    $config.CodeCoverage.Path = @((Join-Path $repoRoot 'Public'), (Join-Path $repoRoot 'Private'))
    $config.CodeCoverage.OutputPath = Join-Path $repoRoot 'coverage.xml'
    $config.Output.Verbosity = 'Detailed'
    $result = Invoke-Pester -Configuration $config
    # What getting the module ready cost this run (tests/_helpers/TestHelpers.psm1 counts it).
    # Printed before any failure is thrown: it is the number that says whether per-file overhead
    # on a runner is the module import, and a failed run is exactly when someone looks.
    $setup = Get-Variable -Name PowerGenAITestTiming -Scope Global -ValueOnly -ErrorAction Ignore
    if ($setup) {
        Write-Host ("Module set-up: {0} import(s) {1:N1}s, {2} state restore(s) {3:N1}s; suite {4:N1}s." -f
            $setup.Imports, ($setup.ImportMs / 1000.0), $setup.Restores, ($setup.RestoreMs / 1000.0), $result.Duration.TotalSeconds) -ForegroundColor DarkGray
    }
    if ($result.FailedCount -gt 0) { throw "$($result.FailedCount) test(s) failed." }
    # FailedCount counts failed It blocks ONLY. A failure in BeforeAll/AfterAll, in TestDrive cleanup,
    # or in a whole container is counted separately - and was invisible here: the gauntlet symlink
    # loop crashed Clear-TestDrive with OutOfMemory on every WIN-CI run while CI stayed green.
    $frameworkFailures = $result.FailedBlocksCount + $result.FailedContainersCount
    if ($frameworkFailures -gt 0 -or $result.Result -ne 'Passed') {
        throw ("Pester result '{0}': {1} block(s) and {2} container(s) failed outside any test." -f
            $result.Result, $result.FailedBlocksCount, $result.FailedContainersCount)
    }
    Write-Host ("All {0} test(s) passed." -f $result.PassedCount) -ForegroundColor Green
}

function Invoke-Package {
    # Builds the IL5 deployable: ONLY the ship set from Get-GenAIDeployBoundary, staged in a fresh
    # temp directory, proven importable on its own, then zipped with a checksum manifest beside it.
    #
    # Nothing under -OutputPath is ever deleted: the stage lives in a GUID-named temp directory this
    # function created, and the only two files written to -OutputPath are the ones it names. (An
    # earlier draft staged into "<OutputPath>\PowerGenAI" and cleared it first - which, pointed at
    # a Modules directory, would have deleted an installed module.)
    param([string]$OutputPath)
    Write-Host '== Package ==' -ForegroundColor Cyan
    . (Join-Path $repoRoot 'Private' 'Get-GenAIDeployBoundary.ps1')
    $boundary = Get-GenAIDeployBoundary
    if ([string]::IsNullOrWhiteSpace($OutputPath)) { $OutputPath = Join-Path $repoRoot 'dist' }
    $version = [string](Import-PowerShellDataFile -LiteralPath (Join-Path $repoRoot 'PowerGenAI.psd1')).ModuleVersion

    $work = Join-Path ([IO.Path]::GetTempPath()) ('powergenai-package-' + [Guid]::NewGuid().ToString('N'))
    $stage = Join-Path $work 'PowerGenAI'
    $null = New-Item -ItemType Directory -Path $stage -Force
    try {
        foreach ($name in $boundary.Ship) {
            $src = Join-Path $repoRoot $name
            if (-not (Test-Path -LiteralPath $src)) { throw "Ship item '$name' is missing from the repository." }
            Copy-Item -LiteralPath $src -Destination $stage -Recurse -Force
        }

        # The copy is driven by the Ship list, so this can only fail if a dev-only name is ever
        # added to it - which is exactly the mistake worth stopping.
        $leaked = @(Get-ChildItem -LiteralPath $stage -Force | Where-Object { $boundary.Ship -notcontains $_.Name })
        if ($leaked.Count -gt 0) { throw "Staged package holds items outside the ship set: $($leaked.Name -join ', ')" }

        # Smoke test in a CLEAN process: the staged copy must import with nothing but itself, so a
        # dependency on a dev-only file is caught here rather than on the far side of an air gap.
        # APPDATA is redirected so the import never reads or writes the developer's real store.
        $smoke = Join-Path $work 'smoke.ps1'
        Set-Content -LiteralPath $smoke -Encoding utf8 -Value @'
param([string]$Manifest, [string]$AppData)
$ErrorActionPreference = 'Stop'
$env:APPDATA = $AppData
Import-Module $Manifest
$m = Get-Module PowerGenAI
& $m {
    @{
        commands = @($script:GenAISlashCommands.Keys).Count
        skills   = @($script:GenAISkills.Keys).Count
        exported = @((Get-Module PowerGenAI).ExportedFunctions.Keys).Count
        devOnly  = @(Test-GenAIDeployBoundary)
    } | ConvertTo-Json -Compress
}
'@
        $pwshExe = (Get-Process -Id $PID).Path
        $raw = & $pwshExe -NoProfile -NonInteractive -File $smoke -Manifest (Join-Path $stage 'PowerGenAI.psd1') -AppData (Join-Path $work 'appdata') 2>&1
        if ($LASTEXITCODE -ne 0) { throw "The staged package failed to import on its own: $(($raw | Out-String).Trim())" }
        $probe = ($raw | Where-Object { $_ -is [string] -and $_.TrimStart().StartsWith('{') } | Select-Object -Last 1) | ConvertFrom-Json
        $builtinSkills = @(Get-ChildItem -LiteralPath (Join-Path $stage 'Skills') -Directory).Count
        if (-not $probe -or [int]$probe.commands -le 0 -or [int]$probe.exported -le 0) { throw 'The staged package imported but registered no commands.' }
        if ([int]$probe.skills -lt $builtinSkills) { throw "The staged package loaded $($probe.skills) skill(s); $builtinSkills ship." }
        if (@($probe.devOnly).Count -gt 0) { throw "The staged package reports dev-only items: $(@($probe.devOnly) -join ', ')" }

        # Provenance: which commit this is, and whether the tree had uncommitted changes.
        $commit = 'unknown'; $dirty = $false
        if (Get-Command git -ErrorAction SilentlyContinue) {
            $rev = & git -C $repoRoot rev-parse --short HEAD 2>$null
            if ($LASTEXITCODE -eq 0 -and $rev) {
                $commit = [string]$rev
                $dirty = [bool](& git -C $repoRoot status --porcelain 2>$null)
            }
        }

        $null = New-Item -ItemType Directory -Path $OutputPath -Force
        $zip = Join-Path $OutputPath "PowerGenAI-$version.zip"
        $manifest = Join-Path $OutputPath "PowerGenAI-$version.manifest.txt"
        if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
        Remove-Item -LiteralPath $smoke -Force
        # ZipFile rather than Compress-Archive: forward-slash entry names on every platform, and
        # the archive root is the PowerGenAI folder, so it expands straight into a Modules directory.
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip, [System.IO.Compression.CompressionLevel]::Optimal, $true)

        $files = @(Get-ChildItem -LiteralPath $stage -Recurse -File | Sort-Object FullName)
        $lines = [System.Collections.Generic.List[string]]::new()
        $lines.Add("PowerGenAI $version")
        $lines.Add("commit:  $commit$(if ($dirty) { ' (built from a tree with uncommitted changes)' })")
        $lines.Add("built:   $([datetime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ'))")
        $lines.Add("archive: $(Split-Path -Leaf $zip)")
        $lines.Add("sha256:  $((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLower())")
        $lines.Add("files:   $($files.Count)")
        $lines.Add('')
        foreach ($f in $files) {
            $rel = [IO.Path]::GetRelativePath($work, $f.FullName).Replace('\', '/')
            $lines.Add(('{0}  {1}' -f (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLower(), $rel))
        }
        Set-Content -LiteralPath $manifest -Value $lines -Encoding utf8

        if ($dirty) { Write-Host 'WARNING: packaged from a tree with uncommitted changes.' -ForegroundColor Yellow }
        Write-Host ("Package OK: {0} ({1} files, {2} commands, commit {3})" -f $zip, $files.Count, $probe.commands, $commit) -ForegroundColor Green
        Write-Host ("Manifest:   {0}" -f $manifest) -ForegroundColor Green
    } finally {
        # Safe to clear: a GUID-named directory under the temp root that this function created.
        if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

try {
    switch ($Task) {
        'Bootstrap' { Invoke-Bootstrap }
        'Lint'      { Invoke-Lint }
        'Test'      { Invoke-Test }
        'CI'        { Invoke-Bootstrap; Invoke-Lint; Invoke-Test }
        'Package'   { Invoke-Package -OutputPath $OutputPath }
    }
} catch {
    Write-Host ("BUILD FAILED: " + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
exit 0
