function Add-GenAIGauntletAuditRecord {
    <#
    .SYNOPSIS
        Appends one JSON line to Logs\gauntlet-audit.jsonl. Never throws.
    .DESCRIPTION
        An operator CONVENIENCE, not a compliance artifact. Per the maintainer's disposition,
        PowerShell script-block logging is enforced by GPO and already captures the executed source;
        that is the record of what ran. This file exists so /gauntlet report and compare have
        something to read, carries no retention policy, and must not be described to anyone as the
        authoritative log.

        Never records the generated source or fixture contents - both are large, and the GPO log
        already has the source.
    .PARAMETER Record
        Hashtable of fields to write.
    .PARAMETER Root
        Override the app-data root (tests).
    .NOTES
        PowerShell 7.6+. Private. Swallows every failure: an audit write must never break a run.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Record,
        [Parameter(Mandatory = $false)][string]$Root
    )
    try {
        # POWERGENAI_NO_AUDIT is honoured ONLY where auditing is not an accreditation requirement.
        # Under the il5 profile the variable is ignored outright rather than warned about: a control
        # that can be switched off by an environment variable is not a control.
        if ($env:POWERGENAI_NO_AUDIT -and -not (Get-GenAIProfile).AuditRequired) { return }
        if (-not $Root) { $Root = Get-GenAIAppDataRoot }
        $dir = Join-Path $Root 'Logs'
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $Record['timestamp'] = [datetime]::UtcNow.ToString('o')
        Add-Content -LiteralPath (Join-Path $dir 'gauntlet-audit.jsonl') `
                    -Value (ConvertTo-Json -InputObject $Record -Depth 6 -Compress) -Encoding UTF8
    } catch {
        # Deliberately silent. Losing an audit line is strictly better than aborting a run that has
        # already executed something.
        Write-Verbose ('gauntlet audit write failed: ' + $_.Exception.Message)
    }
}

function Measure-GenAIGauntletRun {
    <#
    .SYNOPSIS
        Runs one spec once: generate a script, pre-flight it, execute it, evaluate its assertions.
    .DESCRIPTION
        The orchestration seam. Every step that could refuse does so before the next begins, so a
        refusal is never mistaken for a failing script:

          generate -> no code block            => Status 'no-block'
          pre-flight refuses                   => Status 'refused'   (the run did not happen)
          sandbox refuses or errors            => Status 'refused'
          assertions produce findings          => Status 'fail'
          otherwise                            => Status 'pass'

        A 'refused' result is NOT a model failure and must never be counted as one - conflating the
        two is how a broken harness comes to look like a weak model, which cost several rounds in
        the dev exercise before the distinction was enforced.
    .PARAMETER Spec
        A spec record from Get-GenAIGauntletPack (Id, SpecPath, Cases).
    .PARAMETER PromptBody
        The system-prompt text under test.
    .PARAMETER Backend
        A qualified backend record.
    .PARAMETER RunDir
        Directory for this sample's artifacts.
    .PARAMETER Model
        Model id to generate with.
    .PARAMETER TimeoutSec
        Per-case wall-clock bound.
    .NOTES
        PowerShell 7.6+. Private. One gateway call per invocation.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][object]$Spec,
        [Parameter(Mandatory = $true)][string]$PromptBody,
        [Parameter(Mandatory = $true)][object]$Backend,
        [Parameter(Mandatory = $true)][string]$RunDir,
        [Parameter(Mandatory = $false)][string]$Model,
        [Parameter(Mandatory = $false)][int]$TimeoutSec = 60
    )

    if (-not (Test-Path -LiteralPath $RunDir)) { New-Item -ItemType Directory -Path $RunDir -Force | Out-Null }
    if (-not $Model) { $Model = Get-GenAIDefaultModel }

    $specText = Get-Content -LiteralPath $Spec.SpecPath -Raw
    $prompt   = $PromptBody + "`n`n---`n`n" + $specText

    $generated = ''
    $genError  = ''
    try {
        $generated = [string](Invoke-GenAIBuildCall -Messages @(@{ role = 'user'; content = $prompt }) `
                        -Model $Model -Temperature 0.2 -MaxTokens 8000 -TimeoutSec ([Math]::Max($TimeoutSec, 120)))
    } catch { $genError = $_.Exception.Message }

    if ($genError) {
        return [pscustomobject]@{ SpecId = $Spec.Id; Status = 'gen-error'; Findings = @($genError); Warnings = @() }
    }

    # The reply is prose plus a fenced block; take the first powershell block.
    $m = [regex]::Match($generated, '(?s)```(?:powershell|ps1)?\s*\n(.*?)```')
    if (-not $m.Success) {
        return [pscustomobject]@{ SpecId = $Spec.Id; Status = 'no-block'; Findings = @('the reply contained no powershell code block'); Warnings = @() }
    }
    $scriptText = $m.Groups[1].Value.Trim()
    Set-Content -LiteralPath (Join-Path $RunDir "$($Spec.Id).ps1") -Value $scriptText -Encoding UTF8

    $pre = Test-GenAIGauntletScript -Source $scriptText
    if ($pre.Refused) {
        return [pscustomobject]@{
            SpecId = $Spec.Id; Status = 'refused'
            Findings = @("static pre-flight refused: $($pre.Refused) - $($pre.Detail)")
            Warnings = @($pre.Warnings)
        }
    }

    $findings = @()
    foreach ($case in @($Spec.Cases)) {
        $caseName = if ($case.ContainsKey('name')) { [string]$case['name'] } else { 'case' }
        $fx = $null
        try { $fx = New-GenAIGauntletFixture -Case $case -Root $RunDir }
        catch { $findings += "[$caseName] fixture could not be built: $($_.Exception.Message)"; continue }

        $sandboxArgs = @{
            ScriptText = $scriptText; Parameters = $fx.Parameters
            WorkDir = $fx.Path; Backend = $Backend; TimeoutSec = $TimeoutSec
        }
        if ($case.ContainsKey('stdinJson') -and $case['stdinJson']) { $sandboxArgs['StdinJson'] = [string]$case['stdinJson'] }
        if ($case.ContainsKey('captureObjects') -and $case['captureObjects']) { $sandboxArgs['CaptureObjects'] = $true }
        $res = Invoke-GenAIGauntletSandbox @sandboxArgs
        # sourceMatch/sourceNotMatch assert on the generated script itself, so it has to travel
        # with the result rather than being re-read from disk by every assertion.
        $res | Add-Member -NotePropertyName Source -NotePropertyValue $scriptText -Force
        if (-not $res.Ran) {
            return [pscustomobject]@{
                SpecId = $Spec.Id; Status = 'refused'
                Findings = @("[$caseName] sandbox did not run: $($res.Refused) - $($res.Detail)")
                Warnings = @($pre.Warnings)
            }
        }

        Set-Content -LiteralPath (Join-Path $RunDir "$($Spec.Id).$caseName.streams.txt") -Encoding UTF8 -Value @"
--- exit code: $($res.ExitCode)   timedOut: $($res.TimedOut)
--- stdout ---
$($res.Stdout)
--- stderr ---
$($res.Stderr)
--- information ---
$($res.Info)
"@

        foreach ($assertion in @($case['assert'])) {
            $f = Test-GenAIGauntletAssertion -Assertion $assertion -Result $res -WorkDir $fx.Path
            if ($f) { $findings += "[$caseName] $f" }
        }
    }

    [pscustomobject]@{
        SpecId   = $Spec.Id
        Status   = if ($findings.Count -eq 0) { 'pass' } else { 'fail' }
        Findings = @($findings)
        Warnings = @($pre.Warnings)
    }
}

function Compare-GenAIGauntletRun {
    <#
    .SYNOPSIS
        Compares two runs per spec and refuses to declare a winner the sample size cannot support.
    .DESCRIPTION
        This exists because of a measured mistake, not a hypothetical one. During development the
        same prompt scored 5/5 and then 3/5 on consecutive runs, and two prompt versions six rules
        apart scored 10/15 and 9/15 - indistinguishable. Several prompt decisions taken on
        single-sample comparisons turned out to be noise reported as signal.

        So the rule here is deliberately conservative: a difference is only called when it exceeds
        what one sample flipping could explain (difference > 1 at the given sample count). Anything
        else is reported as 'indistinguishable at n=<k>', which is the honest reading.
    .PARAMETER Left
        First run summary: @{ Name; Samples; Specs = @{ specId = passCount } }.
    .PARAMETER Right
        Second run summary, same shape.
    .NOTES
        PowerShell 7.6+. Private. Pure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Left,
        [Parameter(Mandatory = $true)][hashtable]$Right
    )

    $n = [Math]::Min([int]$Left['Samples'], [int]$Right['Samples'])
    $ids = @(@($Left['Specs'].Keys) + @($Right['Specs'].Keys) | Select-Object -Unique | Sort-Object)
    $rows = foreach ($id in $ids) {
        $l = if ($Left['Specs'].ContainsKey($id))  { [int]$Left['Specs'][$id] }  else { 0 }
        $r = if ($Right['Specs'].ContainsKey($id)) { [int]$Right['Specs'][$id] } else { 0 }
        $delta = $r - $l
        $verdict = if ([Math]::Abs($delta) -le 1) { "indistinguishable at n=$n" }
                   elseif ($delta -gt 0) { "$($Right['Name']) better by $delta" }
                   else { "$($Left['Name']) better by $([Math]::Abs($delta))" }
        [pscustomobject]@{ SpecId = $id; Left = $l; Right = $r; Delta = $delta; Verdict = $verdict }
    }

    $lTotal = ($rows | Measure-Object -Property Left  -Sum).Sum
    $rTotal = ($rows | Measure-Object -Property Right -Sum).Sum
    # The aggregate needs a wider band than a single spec: with k specs, k independent flips are
    # possible, so anything within the smaller of (k, n) is not a signal.
    $band = [Math]::Min(@($rows).Count, [Math]::Max($n, 1))
    $overall = if ([Math]::Abs($rTotal - $lTotal) -le $band) {
        "indistinguishable at n=$n (a difference of $([Math]::Abs($rTotal - $lTotal)) is within the $band that sampling alone can produce)"
    } elseif ($rTotal -gt $lTotal) { "$($Right['Name']) better: $rTotal vs $lTotal" }
    else { "$($Left['Name']) better: $lTotal vs $rTotal" }

    [pscustomobject]@{ Samples = $n; Rows = @($rows); LeftTotal = $lTotal; RightTotal = $rTotal; Overall = $overall }
}
