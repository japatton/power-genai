[CmdletBinding()]
param(
    [ValidateSet('Bootstrap', 'Lint', 'Test', 'CI')]
    [string]$Task = 'CI'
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
    & $pwshCmd -NoProfile -File $PSCommandPath -Task $Task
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

try {
    switch ($Task) {
        'Bootstrap' { Invoke-Bootstrap }
        'Lint'      { Invoke-Lint }
        'Test'      { Invoke-Test }
        'CI'        { Invoke-Bootstrap; Invoke-Lint; Invoke-Test }
    }
} catch {
    Write-Host ("BUILD FAILED: " + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
exit 0
