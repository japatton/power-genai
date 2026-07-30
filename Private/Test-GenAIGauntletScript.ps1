function Test-GenAIGauntletScript {
    <#
    .SYNOPSIS
        Static pre-flight on a generated script. Returns a refusal reason, or $null to allow the run.
    .DESCRIPTION
        A QUALITY GATE, NOT CONTAINMENT. This must never be described to a reviewer as a sandbox.
        Refusing 'Invoke-Expression' by name stops accidents, not adversaries:
        '& (Get-Command ("Inv" + "oke-Expression"))' walks straight through it, as does any
        reflection. The containment is the isolation backend; this function's job is to keep
        obviously-wrong scripts from burning a run, and to surface the constructs that make a
        gauntlet result untrustworthy.

        Refusals (the run does not happen):
          - the script does not parse
          - it names a destructive, network, process-spawning or COM construct
          - PSScriptAnalyzer reports an Error-severity issue

        Warnings (the run proceeds, the warning is recorded with the result):
          - [Console]::Error / [Console]::Out writes. Under the scheduled-task launcher there is no
            process-level stdio to redirect, so these vanish - the spike proved it. A script whose
            diagnostics disappear would be scored as silent, which is a false result rather than a
            failed one, so it is worth saying out loud.
          - Write-Host used where a spec asks for stdout, since in PowerShell 7 it writes to the
            information stream and a redirecting caller captures nothing.

        PSScriptAnalyzer is optional and absent on IL5; Get-GenAIScriptAnalyzerIssues skips cleanly
        there, so this function must never depend on it being present.
    .PARAMETER Source
        The generated script text.
    .EXAMPLE
        $refusal = Test-GenAIGauntletScript -Source $generated
        if ($refusal) { return }
    .NOTES
        PowerShell 7.6+. Private (not exported). Parses; never executes.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Source)

    $out = [ordered]@{ Refused = ''; Detail = ''; Warnings = @() }

    if ([string]::IsNullOrWhiteSpace($Source)) {
        $out.Refused = 'empty-script'; $out.Detail = 'the model returned no script'
        return [pscustomobject]$out
    }

    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Source, [ref]$tokens, [ref]$errors)
    if ($errors -and $errors.Count -gt 0) {
        $out.Refused = 'parse-error'
        $out.Detail  = "line $($errors[0].Extent.StartLineNumber): $($errors[0].Message)"
        return [pscustomobject]$out
    }

    $commandAsts = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true))
    $names = @($commandAsts | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })

    $destructive = @(
        'Remove-Item', 'Remove-ItemProperty', 'Clear-Content', 'Clear-Item', 'Clear-ItemProperty',
        'Move-Item', 'Rename-Item', 'Set-ItemProperty', 'Remove-Module', 'Uninstall-Module',
        'Stop-Process', 'Stop-Service', 'Stop-Computer', 'Restart-Computer', 'Format-Volume',
        'Remove-LocalUser', 'Set-LocalUser', 'Remove-Partition',
        'rm', 'del', 'erase', 'rd', 'rmdir', 'mv', 'ren'
    )
    $hit = @($names | Where-Object { $destructive -contains $_ } | Select-Object -Unique)
    if ($hit.Count -gt 0) {
        $out.Refused = 'destructive-cmdlet'; $out.Detail = ($hit -join ', ')
        return [pscustomobject]$out
    }

    $network = @(
        'Invoke-WebRequest', 'Invoke-RestMethod', 'Start-Process', 'Start-Job', 'Start-ThreadJob',
        'Invoke-Expression', 'iex', 'Invoke-Command', 'New-PSSession', 'Enter-PSSession',
        'curl', 'wget', 'Send-MailMessage', 'Install-Module', 'Import-Module', 'Add-Type',
        'Register-ScheduledTask', 'New-Service', 'Set-Service'
    )
    $netHit = @($names | Where-Object { $network -contains $_ } | Select-Object -Unique)
    if ($netHit.Count -gt 0) {
        $out.Refused = 'network-process-or-codegen'; $out.Detail = ($netHit -join ', ')
        return [pscustomobject]$out
    }

    $comPattern = '(?i)(New-Object\s+.*(Net\.|System\.Net|WebClient|Socket|HttpClient)|-ComObject|Excel\.Application|Shell\.Application|WScript\.Shell)'
    $comHit = @($commandAsts | Where-Object { $_.Extent.Text -match $comPattern })
    if ($comHit.Count -gt 0) {
        $out.Refused = 'com-or-network-object'
        $out.Detail  = ($comHit[0].Extent.Text -replace '\s+', ' ')
        return [pscustomobject]$out
    }

    # On IL5 PSScriptAnalyzer is never installed, so its absence is normal and stays silent. On a
    # workstation its absence means this check simply did not run, which the operator should know:
    # a pre-flight that quietly skipped a gate reads as a pre-flight that passed.
    if (-not (Get-Module -ListAvailable PSScriptAnalyzer)) {
        if ((Get-GenAIProfile).ExpectScriptAnalyzer) {
            $out.Warnings += 'PSScriptAnalyzer is not installed, so that pre-flight gate did not run. Install it (Install-Module PSScriptAnalyzer) or treat this result as unvalidated by it.'
        }
    }
    if (Get-Module -ListAvailable PSScriptAnalyzer) {
        $issues = @()
        try { $issues = @(Get-GenAIScriptAnalyzerIssues -Content $Source) } catch { $issues = @() }
        if ($issues.Count -gt 0) {
            $out.Refused = 'pssa-error'; $out.Detail = ($issues[0] -join ' ')
            return [pscustomobject]$out
        }
    }

    # ---- warnings: the run proceeds -----------------------------------------------------------
    if ($Source -match '\[Console\]::(Error|Out)\s*\.\s*Write') {
        $out.Warnings += 'writes via [Console]::Error/Out, which the sandbox cannot capture - those diagnostics will be invisible and the result may look silent rather than failed'
    }
    if ($names -contains 'Write-Host') {
        $out.Warnings += 'uses Write-Host, which in PowerShell 7 writes to the information stream, not stdout - a spec that asks for stdout will not see it'
    }
    return [pscustomobject]$out
}

function New-GenAIGauntletFixture {
    <#
    .SYNOPSIS
        Materialises one case's fixture into a fresh directory and resolves its parameter values.
    .DESCRIPTION
        The fixture manifest is data: relative path -> file content. Paths were already linted by
        Get-GenAIGauntletPack for rootedness and traversal; this function re-checks rather than
        trusting that, because it is the last thing standing between pack data and the filesystem.

        Parameter values may contain '{fx}', which expands to the fixture directory, so a pack can
        hand the script real paths without knowing them at authoring time.
    .PARAMETER Case
        The case hashtable from a pack's cases file.
    .PARAMETER Root
        Directory to create the fixture under.
    .EXAMPLE
        $fx = New-GenAIGauntletFixture -Case $case -Root $runDir
    .NOTES
        PowerShell 7.6+. Private (not exported). Writes only under -Root.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Case,
        [Parameter(Mandatory = $true)][string]$Root
    )

    # Packs are authored with Windows-style '\' separators because the deployment target is Windows,
    # but the dev-unsandboxed backend runs on macOS/Linux where '\' is not a separator at all. Without
    # this, a pack silently produces one long filename instead of a directory tree, and every path
    # assertion then fails for a reason that has nothing to do with the generated script.
    function ConvertTo-PlatformPath {
        param([string]$Value)
        if ([string]::IsNullOrEmpty($Value)) { return $Value }
        # String .Replace, not -replace: on Windows the separator IS '\', which a regex replacement
        # string treats as an escape character.
        $s = [string][IO.Path]::DirectorySeparatorChar
        $Value.Replace('\', $s).Replace('/', $s)
    }

    $name = if ($Case.ContainsKey('name')) { [string]$Case['name'] } else { 'case' }
    $dir  = Join-Path $Root ($name -replace '[^\w\-]', '-')
    if (Test-Path -LiteralPath $dir) { [IO.Directory]::Delete($dir, $true) }
    New-Item -ItemType Directory -Path $dir -Force | Out-Null

    # 'fixtureBytes': path -> byte count. Some specs assert on exact byte totals, which text
    # content cannot express portably (Set-Content adds a trailing newline whose width depends on
    # the platform). Still data: an integer, not code.
    if ($Case.ContainsKey('fixtureBytes') -and $Case['fixtureBytes']) {
        foreach ($rel in @($Case['fixtureBytes'].Keys)) {
            if ([IO.Path]::IsPathRooted($rel) -or $rel -match '(^|[\\/])\.\.([\\/]|$)') {
                throw "fixture path '$rel' is not confined to the fixture directory"
            }
            $target = Join-Path $dir (ConvertTo-PlatformPath $rel)
            $parent = Split-Path -Path $target -Parent
            if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
            [IO.File]::WriteAllBytes($target, (New-Object byte[] ([int]$Case['fixtureBytes'][$rel])))
        }
    }

    # 'fixtureDirs': directories that must exist even when empty (a walk counts them).
    if ($Case.ContainsKey('fixtureDirs') -and $Case['fixtureDirs']) {
        foreach ($rel in @($Case['fixtureDirs'])) {
            if ([IO.Path]::IsPathRooted($rel) -or $rel -match '(^|[\\/])\.\.([\\/]|$)') {
                throw "fixture path '$rel' is not confined to the fixture directory"
            }
            New-Item -ItemType Directory -Path (Join-Path $dir (ConvertTo-PlatformPath $rel)) -Force | Out-Null
        }
    }

    if ($Case.ContainsKey('fixture') -and $Case['fixture']) {
        foreach ($rel in @($Case['fixture'].Keys)) {
            if ([IO.Path]::IsPathRooted($rel) -or $rel -match '(^|[\\/])\.\.([\\/]|$)') {
                throw "fixture path '$rel' is not confined to the fixture directory"
            }
            $target = Join-Path $dir (ConvertTo-PlatformPath $rel)
            $parent = Split-Path -Path $target -Parent
            if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
            Set-Content -LiteralPath $target -Value ([string]$Case['fixture'][$rel]) -Encoding UTF8
        }
    }

    # 'fixtureLinks': link path -> target path, both relative to the fixture. Created last, because
    # a link's target must exist first. This is how a spec can require loop-safe tree walking without
    # the pack containing any code.
    if ($Case.ContainsKey('fixtureLinks') -and $Case['fixtureLinks']) {
        foreach ($rel in @($Case['fixtureLinks'].Keys)) {
            $tgt = [string]$Case['fixtureLinks'][$rel]
            foreach ($candidate in @($rel, $tgt)) {
                if ([IO.Path]::IsPathRooted($candidate) -or $candidate -match '(^|[\\/])\.\.([\\/]|$)') {
                    throw "fixture link path '$candidate' is not confined to the fixture directory"
                }
            }
            $linkPath   = Join-Path $dir (ConvertTo-PlatformPath $rel)
            $targetPath = Join-Path $dir (ConvertTo-PlatformPath $tgt)
            $parent = Split-Path -Path $linkPath -Parent
            if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
            New-Item -ItemType SymbolicLink -Path $linkPath -Target $targetPath -Force | Out-Null
        }
    }

    $parameters = @{}
    if ($Case.ContainsKey('parameters') -and $Case['parameters']) {
        foreach ($k in @($Case['parameters'].Keys)) {
            $v = $Case['parameters'][$k]
            # Normalise only values the harness built a path into: a plain string parameter must
            # pass through byte-for-byte.
            if ($v -is [string]) {
                if ($v.Contains('{fx}')) { $v = ConvertTo-PlatformPath ($v.Replace('{fx}', $dir)) }
            }
            $parameters[$k] = $v
        }
    }

    [pscustomobject]@{ Name = $name; Path = $dir; Parameters = $parameters }
}
