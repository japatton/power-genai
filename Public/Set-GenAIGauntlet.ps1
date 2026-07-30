function Set-GenAIGauntlet {
    <#
    .SYNOPSIS
        /gauntlet - measure a generation prompt's real pass rate against the model the gateway serves.
    .DESCRIPTION
        PROTOTYPE, air-gapped hosts only. This is the only PowerGenAI command that executes
        model-authored code, and it is off unless two environment variables are set deliberately -
        see docs/superpowers/specs/2026-07-29-gauntlet-tuning-harness-design.md.

        Verbs:
          list                      packs, specs, and whether this host's backend qualifies
          run [options]             generate, execute and score; DEFAULTS TO 3 SAMPLES per spec
          report [<run>]            findings-first summary of a stored run
          compare <runA> <runB>     per-spec comparison that refuses unsupported verdicts
          rm <run>                  delete a stored run

        run options: --pack <name> --only <ids> --samples <k> --name <run> --prompt <file>
                     --skill <name> --model <id> --timeout <sec>

        Three gates protect it. Gates 1 and 2 are environment (POWERGENAI_ENABLE_GAUNTLET and
        POWERGENAI_GAUNTLET_BACKEND); gate 3 is a typed confirmation here - the operator types
        'gauntlet', not 'y', on a screen that also serves as the cost preview.

        Sampling defaults to 3 because single runs mislead: the same prompt measured 5/5 then 3/5 on
        consecutive runs during development. --samples 1 is allowed but must be asked for.
    .PARAMETER CommandInput
        The raw text after /gauntlet.
    .PARAMETER Root
        Override the app-data root (tests).
    .EXAMPLE
        /gauntlet list
    .EXAMPLE
        /gauntlet run --pack scripts --samples 3 --name v21-baseline
    .EXAMPLE
        /gauntlet compare v17-baseline v21-baseline
    .NOTES
        PowerShell 7.6+. Executes generated code - read the spec's security model first.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)][AllowEmptyString()][string]$CommandInput = '',
        [Parameter(Mandatory = $false)][string]$Root
    )

    if (-not $Root) { $Root = Get-GenAIAppDataRoot }
    $runsRoot = Join-Path $Root 'Gauntlet\runs'

    $tokens = @($CommandInput -split '\s+' | Where-Object { $_ })
    $verb   = if ($tokens.Count -gt 0) { $tokens[0].ToLower() } else { 'list' }

    function Get-Opt {
        param([string]$Name, $Default = $null)
        for ($i = 0; $i -lt $tokens.Count - 1; $i++) {
            if ($tokens[$i] -eq "--$Name") { return $tokens[$i + 1] }
        }
        $Default
    }

    switch ($verb) {

        'list' {
            $packs = @(Get-GenAIGauntletPack)
            if ($packs.Count -eq 0) { Write-GenAIOutput "`n• No gauntlet packs found.`n"; return }
            Write-GenAIOutput ''
            foreach ($p in $packs) {
                $state = if ($p.IsValid) { "$(@($p.Specs).Count) spec(s)" } else { "INVALID: $($p.Error)" }
                Write-GenAIOutput ("  {0,-14} {1}" -f $p.Name, $state)
                if ($p.IsValid) { foreach ($s in $p.Specs) { Write-GenAIOutput ("      {0,-16} {1} case(s)" -f $s.Id, @($s.Cases).Count) } }
            }
            # -SkipCredential: reporting whether a host COULD run should not pull a secret.
            $b = Test-GenAIGauntletBackend -SkipCredential
            Write-GenAIOutput ''
            Write-GenAIOutput ("  backend: " + $(if ($b.Qualified) { "$($b.Backend) - qualified" } else { "NOT AVAILABLE - $($b.Reason)" }))
            Write-GenAIOutput ''
            return
        }

        'rm' {
            $name = if ($tokens.Count -gt 1) { $tokens[1] } else { '' }
            if (-not $name) { Write-GenAIOutput "`n• Usage: /gauntlet rm <run>`n"; return }
            $dir = Resolve-GenAISafeNamePath -Root $runsRoot -Name $name
            if (-not (Test-Path -LiteralPath $dir)) { Write-GenAIOutput "`n• No such run: $name`n"; return }
            Remove-Item -LiteralPath $dir -Recurse -Force
            Write-GenAIOutput "`n• Removed run '$name'.`n"
            return
        }

        'report' {
            $name = if ($tokens.Count -gt 1) { $tokens[1] } else { '' }
            $dir = if ($name) { Resolve-GenAISafeNamePath -Root $runsRoot -Name $name } else {
                @(Get-ChildItem -LiteralPath $runsRoot -Directory -ErrorAction SilentlyContinue |
                  Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
            }
            if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { Write-GenAIOutput "`n• No stored run to report.`n"; return }
            $manifestPath = Join-Path $dir 'manifest.json'
            if (-not (Test-Path -LiteralPath $manifestPath)) { Write-GenAIOutput "`n• Run has no manifest.`n"; return }
            $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
            Write-GenAIOutput (Format-GenAIGauntletReport -Manifest $manifest)
            return
        }

        'compare' {
            if ($tokens.Count -lt 3) { Write-GenAIOutput "`n• Usage: /gauntlet compare <runA> <runB>`n"; return }
            $summaries = @()
            foreach ($n in @($tokens[1], $tokens[2])) {
                $mp = Join-Path (Resolve-GenAISafeNamePath -Root $runsRoot -Name $n) 'manifest.json'
                if (-not (Test-Path -LiteralPath $mp)) { Write-GenAIOutput "`n• No such run: $n`n"; return }
                $m = Get-Content -LiteralPath $mp -Raw | ConvertFrom-Json
                $specs = @{}
                foreach ($s in $m.specs) { $specs[$s.id] = [int]$s.passed }
                $summaries += @{ Name = $n; Samples = [int]$m.samples; Specs = $specs }
            }
            $cmp = Compare-GenAIGauntletRun -Left $summaries[0] -Right $summaries[1]
            Write-GenAIOutput ''
            Write-GenAIOutput ("  {0,-16} {1,6} {2,6}   {3}" -f 'spec', $tokens[1], $tokens[2], 'verdict')
            foreach ($r in $cmp.Rows) { Write-GenAIOutput ("  {0,-16} {1,6} {2,6}   {3}" -f $r.SpecId, $r.Left, $r.Right, $r.Verdict) }
            Write-GenAIOutput ''
            Write-GenAIOutput "  overall: $($cmp.Overall)"
            Write-GenAIOutput ''
            return
        }

        'run' {
            $packName = Get-Opt 'pack' 'scripts'
            $samples  = [int](Get-Opt 'samples' 3)
            if ($samples -lt 1) { $samples = 1 }
            $only     = @((Get-Opt 'only' '') -split ',' | Where-Object { $_ })
            $model    = Get-Opt 'model' (Get-GenAIDefaultModel)
            $timeout  = [int](Get-Opt 'timeout' 60)
            $runName  = Get-Opt 'name' ("run-" + [datetime]::UtcNow.ToString('yyyyMMdd-HHmmss'))

            $pack = @(Get-GenAIGauntletPack -Name $packName)
            if ($pack.Count -eq 0) { Write-GenAIOutput "`n• No such pack: $packName`n"; return }
            $pack = $pack[0]
            if (-not $pack.IsValid) { Write-GenAIOutput "`n• Pack '$packName' does not lint: $($pack.Error)`n"; return }

            $specs = @($pack.Specs)
            if ($only.Count -gt 0) { $specs = @($specs | Where-Object { $only -contains $_.Id }) }
            if ($specs.Count -eq 0) { Write-GenAIOutput "`n• No specs selected.`n"; return }

            # --- the prompt under test ---
            $promptFile = Get-Opt 'prompt' ''
            $skillName  = Get-Opt 'skill' 'oneshot-script'
            $promptBody = ''
            $promptLabel = ''
            if ($promptFile) {
                if (-not (Test-Path -LiteralPath $promptFile)) { Write-GenAIOutput "`n• No such prompt file: $promptFile`n"; return }
                $raw = Get-Content -LiteralPath $promptFile -Raw
                $parsed = ConvertFrom-GenAISkillFile -Content $raw
                $promptBody = if ($parsed.IsValid) { $parsed.Body } else { $raw }
                $promptLabel = "file:$promptFile"
            } else {
                $skill = $script:GenAISkills[$skillName]
                if (-not $skill) { Write-GenAIOutput "`n• No such skill: $skillName`n"; return }
                $promptBody = $skill.Body
                $promptLabel = "skill:$skillName"
            }
            $promptHash = ([BitConverter]::ToString(
                [Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($promptBody))) -replace '-').Substring(0, 16)

            # --- gates 1 and 2 ---
            $backend = Test-GenAIGauntletBackend
            if (-not $backend.Qualified) {
                Write-GenAIOutput "`n• The gauntlet cannot run on this host:`n    $($backend.Reason)`n"
                return
            }

            # --- gate 3: typed confirmation, doubling as the cost preview ---
            $calls = $specs.Count * $samples
            Write-GenAIOutput ''
            Write-GenAIOutput '  ┌─ /gauntlet run ────────────────────────────────────────────'
            Write-GenAIOutput "  │ This EXECUTES code written by the model."
            Write-GenAIOutput "  │ isolation : $($backend.Backend)"
            Write-GenAIOutput "  │ prompt    : $promptLabel  (sha $promptHash)"
            Write-GenAIOutput "  │ model     : $model"
            Write-GenAIOutput "  │ pack      : $($pack.Name) - $($specs.Count) spec(s) x $samples sample(s) = $calls gateway call(s)"
            Write-GenAIOutput "  │ run name  : $runName"
            Write-GenAIOutput '  └────────────────────────────────────────────────────────────'
            $answer = Read-GenAIPrompt -Prompt "  Type 'gauntlet' to proceed"
            if ($answer -ne 'gauntlet') {
                Write-GenAIOutput "`n• Cancelled.`n"
                Add-GenAIGauntletAuditRecord -Root $Root -Record @{ event = 'cancelled'; run = $runName; backend = $backend.Backend }
                return
            }

            # --- drift detection: the gateway can change models without telling you ---
            $runDir = Resolve-GenAISafeNamePath -Root $runsRoot -Name $runName
            if (-not (Test-Path -LiteralPath $runDir)) { New-Item -ItemType Directory -Path $runDir -Force | Out-Null }
            $previous = @(Get-ChildItem -LiteralPath $runsRoot -Directory -ErrorAction SilentlyContinue |
                          Where-Object { $_.FullName -ne $runDir } | Sort-Object LastWriteTime -Descending | Select-Object -First 1)
            if ($previous.Count -gt 0) {
                $pm = Join-Path $previous[0].FullName 'manifest.json'
                if (Test-Path -LiteralPath $pm) {
                    $prevModel = (Get-Content -LiteralPath $pm -Raw | ConvertFrom-Json).model
                    if ($prevModel -and $prevModel -ne $model) {
                        Write-GenAIOutput "`n  ! the gateway is serving '$model'; the previous run measured '$prevModel'."
                        Write-GenAIOutput "    Earlier measurements no longer describe the serving model.`n"
                    }
                }
            }

            Add-GenAIGauntletAuditRecord -Root $Root -Record @{
                event = 'run-start'; run = $runName; backend = $backend.Backend; model = $model
                pack = $pack.Name; specs = $specs.Count; samples = $samples; promptSha = $promptHash
            }

            $tally = [ordered]@{}
            foreach ($s in $specs) { $tally[$s.Id] = @{ passed = 0; attempts = 0; findings = @() } }

            foreach ($sample in 1..$samples) {
                foreach ($s in $specs) {
                    $sampleDir = Join-Path $runDir "s$sample"
                    Write-GenAIOutput ("  s{0} {1,-16} ..." -f $sample, $s.Id)
                    $r = Measure-GenAIGauntletRun -Spec $s -PromptBody $promptBody -Backend $backend `
                            -RunDir $sampleDir -Model $model -TimeoutSec $timeout
                    $tally[$s.Id].attempts++
                    if ($r.Status -eq 'pass') { $tally[$s.Id].passed++ }
                    else { $tally[$s.Id].findings += @($r.Findings | ForEach-Object { "s$sample $_" }) }
                    Write-GenAIOutput ("  s{0} {1,-16} {2}" -f $sample, $s.Id, $r.Status.ToUpper())
                    foreach ($f in @($r.Findings)) { Write-GenAIOutput "        - $f" }
                    Add-GenAIGauntletAuditRecord -Root $Root -Record @{
                        event = 'sample'; run = $runName; sample = $sample; spec = $s.Id
                        status = $r.Status; findingCount = @($r.Findings).Count
                    }
                }
            }

            $manifest = [ordered]@{
                name = $runName; samples = $samples; model = $model; pack = $pack.Name
                prompt = $promptLabel; promptSha = $promptHash; backend = $backend.Backend
                created = [datetime]::UtcNow.ToString('o')
                specs = @(foreach ($k in $tally.Keys) {
                    [ordered]@{ id = $k; passed = $tally[$k].passed; attempts = $tally[$k].attempts; findings = @($tally[$k].findings) }
                })
            }
            (ConvertTo-Json -InputObject $manifest -Depth 8) | Set-Content -LiteralPath (Join-Path $runDir 'manifest.json') -Encoding UTF8
            Write-GenAIOutput (Format-GenAIGauntletReport -Manifest ([pscustomobject]$manifest))
            Add-GenAIGauntletAuditRecord -Root $Root -Record @{ event = 'run-end'; run = $runName }
            return
        }

        default {
            Write-GenAIOutput "`n• Usage: /gauntlet [list|run [--pack <p>] [--samples <k>] [--only <ids>] [--name <run>] [--prompt <file>|--skill <name>] [--model <id>]|report [<run>]|compare <a> <b>|rm <run>]`n"
            return
        }
    }
}

function Format-GenAIGauntletReport {
    <#
    .SYNOPSIS
        Renders a run manifest findings-first.
    .DESCRIPTION
        Findings before totals, on purpose: in the dev exercise the per-case findings were the only
        artifact that ever explained anything, while the score alone never did. Also states the
        sample count beside every rate, so a reader cannot mistake 1-of-1 for a measurement.
    .PARAMETER Manifest
        The parsed manifest object.
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object]$Manifest)

    $lines = @('', "  run '$($Manifest.name)'  model $($Manifest.model)  prompt $($Manifest.prompt) (sha $($Manifest.promptSha))", '')
    $totalPass = 0; $totalAttempts = 0
    foreach ($s in $Manifest.specs) {
        $totalPass += [int]$s.passed; $totalAttempts += [int]$s.attempts
        $lines += ("  {0,-16} {1}/{2}" -f $s.id, $s.passed, $s.attempts)
        foreach ($f in @($s.findings)) { $lines += "        - $f" }
    }
    $lines += ''
    $lines += ("  {0}/{1} across {2} sample(s) per spec" -f $totalPass, $totalAttempts, $Manifest.samples)
    if ([int]$Manifest.samples -eq 1) {
        $lines += '  ! one sample per spec: this is an anecdote, not a rate. The same prompt has scored'
        $lines += '    5/5 and then 3/5 on consecutive runs - use --samples 3 or more to compare prompts.'
    }
    $lines += ''
    return ($lines -join "`n")
}

Register-GenAISlashCommand -Name "gauntlet" -Description "Measure a generation prompt against the served model (/gauntlet [list|run|report|compare|rm]) - EXECUTES generated code, off by default" -Type "Action" -Action {
    param($CommandInput)
    Set-GenAIGauntlet -CommandInput $CommandInput
}
