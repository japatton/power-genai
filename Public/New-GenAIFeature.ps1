function New-GenAIFeature {
    <#
    .SYNOPSIS
        Generates, validates, and registers a new slash-command feature with the AI (the /buildfeature command).
    .DESCRIPTION
        The agentic code-generation feature. Prompts the model to write ONLY the body of a new
        command (the tool supplies the function wrapper, param block, and Register-GenAISlashCommand
        deterministically), validates the assembled code with the PowerShell AST, and retries up to
        three times. On success it shows a numbered preview and a confirm-before-save gate, writes
        the file to the module's Public folder, and appends an audit record. Type /reload to activate.
    .PARAMETER Description
        Natural-language description of the feature to build.
    .PARAMETER Model
        Model id used for the build conversation; defaults to (Get-GenAIDefaultModel).
    .EXAMPLE
        New-GenAIFeature -Description "show the current weather for a city via the gateway"
    .NOTES
        PowerShell 7.6+. Registered as the /buildfeature slash command. IL5 governance: keeps
        a human confirm-before-save gate and an append-only JSONL audit log
        (<ModuleBase>\Logs\buildfeature-audit.jsonl) — do not remove these.
    #>
    [CmdletBinding()]
    param(
        [string]$Description,
        [string]$Model = (Get-GenAIDefaultModel)
    )

    if ([string]::IsNullOrWhiteSpace($Description)) {
        Write-Host "`n• Please provide a description of the feature you want.`n" -ForegroundColor Red
        return
    }

    # --- Optional "--example <command>": inject an existing command's source as a reference ---
    $exampleUsed = ''
    $exampleSource = ''
    if ($Description -match '(?i)(^|\s)--example\s+(\S+)') {
        $exampleUsed = $Matches[2].TrimStart('/').ToLower()
        $Description = ($Description -replace '(?i)(^|\s)--example\s+\S+', ' ').Trim()
        if ($script:GenAISlashCommands -and $script:GenAISlashCommands.ContainsKey($exampleUsed)) {
            $fn = Get-GenAIActionFunction -Action $script:GenAISlashCommands[$exampleUsed].Action
            if ($fn) {
                $cmdInfo = Get-Command -Name $fn -ErrorAction SilentlyContinue
                if ($cmdInfo -and $cmdInfo.Definition) {
                    $def = [string]$cmdInfo.Definition
                    if ($def.Length -gt 4096) { $def = $def.Substring(0, 4096) }
                    $exampleSource = $def
                }
            }
        }
        if ([string]::IsNullOrWhiteSpace($exampleSource)) {
            Write-Host ("• Could not resolve --example '" + $exampleUsed + "'; continuing without it.") -ForegroundColor Yellow
        }
        if ([string]::IsNullOrWhiteSpace($Description)) {
            Write-Host "`n• Please describe the feature too (not just --example <command>).`n" -ForegroundColor Red
            return
        }
    }

    # Resolve paths from the module object, NOT $PSScriptRoot: after /reload the functions
    # are rebuilt from [scriptblock]::Create(), which leaves $PSScriptRoot empty. The module
    # object persists across reload, so ModuleBase is reliable.
    $module = Get-Module PowerGenAI
    if ($module -and $module.ModuleBase) {
        $publicPath = Join-Path -Path $module.ModuleBase -ChildPath 'Public'
        $logPath    = Join-Path -Path $module.ModuleBase -ChildPath 'Logs'
    } elseif ($PSScriptRoot) {
        $publicPath = $PSScriptRoot
        $logPath    = Join-Path -Path $PSScriptRoot -ChildPath 'Logs'
    } else {
        Write-Host "`n• Could not resolve the PowerGenAI module path. Is the module imported?`n" -ForegroundColor Red
        return
    }
    if (-not (Test-Path -Path $publicPath)) {
        Write-Host "`n• Public folder not found at: $publicPath`n" -ForegroundColor Red
        return
    }

    # The function name is the only "creative" naming the human supplies; the scaffold owns the rest.
    Write-Host ""
    $FeatureName = Read-GenAIPrompt -Prompt "Enter a function name (e.g., Invoke-ServerPing)"
    if ([string]::IsNullOrWhiteSpace($FeatureName)) { $FeatureName = "Invoke-NewFeature" }
    $FeatureName = $FeatureName -replace '[^a-zA-Z0-9\-]', ''
    if (-not ($FeatureName -match '-')) { $FeatureName = "Invoke-$FeatureName" }

    # Documented STARK knobs: low temperature for deterministic codegen, generous output cap.
    $buildTemperature = 0.2
    $buildMaxTokens   = 4000
    # Probe once per session whether the gateway honours response_format JSON mode.
    # The cli provider uses fence mode only (no response_format support); skip the probe.
    if ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli') {
        $jsonMode = $false
    } else {
        $jsonMode = Test-GenAIJsonModeSupport
    }
    Write-Host "`n• Designing feature [$FeatureName]..." -ForegroundColor DarkGray
    if ($jsonMode) { Write-Host "• JSON mode: on (structured envelope)" -ForegroundColor DarkGray }
    else { Write-Host "• JSON mode: unavailable, using the fence contract" -ForegroundColor DarkGray }

    # Mode-dependent prompt assembly: the contract core + STARK API card + format contract + worked example.
    $contractCore = @'
You are a PowerShell 7 (pwsh) engineer writing ONE feature for an existing CLI.

You write ONLY the BODY of a function. The CLI supplies the function wrapper, the parameter
block, and the slash-command registration. Do NOT write a function declaration, a param()
block, [CmdletBinding()], or Register-GenAISlashCommand. Write only the statements that go
inside the function.

Contract:
- Your code runs inside a function that already declares:  param([string]$CommandInput)
- $CommandInput is the user's argument string and may be empty. Handle the empty case.
- $CommandInput is the ONLY input. If you need a path, host, name, or other value, ASSIGN it
  from $CommandInput first (e.g. $path = $CommandInput.Trim()). NEVER read a variable you have
  not assigned in the body.
- Show results by writing them (Write-Host, or just emit a string/object). Output is shown.
- PowerShell 7 (pwsh). Modern syntax (??, ?., ternary) is allowed.
- Use ONLY commands that exist in PowerShell 7 (pwsh) on Windows (or this CLI's documented
  gateway helper). Double-check parameter names - invalid parameters fail validation.
- Do NOT write comment-based help (a <# ... #> block) or function header comments; the CLI adds help.
'@

    $starkCard = @'

Gateway contract (STARK API, OpenAI-compatible):
- POST chat/completions via: Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body <hashtable>
- The ONLY documented body keys are: model, messages, max_tokens, stream, temperature.
  Do not use other keys (e.g. response_format, tools) in generated features.
- messages is an array of @{ role = '...'; content = '...' } hashtables; content is a string.
- Pass a RAW hashtable to -Body; never ConvertTo-Json it.
- Model id: always (Get-GenAIDefaultModel).
- Errors you may see: 400 bad body, 403 model scope, 404 model not enabled, 429 rate limit, 502 upstream.
'@

    if ($jsonMode) {
        $formatContract = @'

Return EXACTLY one JSON object (no markdown, no fences, no other text):
{
  "command": "<one lowercase word>",
  "description": "<one short line>",
  "commandType": "Action" or "Prompt",
  "body": "<the PowerShell function body as a single JSON string>",
  "testHint": "/<command> <example argument>"
}
commandType "Action" = the body runs locally and prints its own output.
commandType "Prompt" = the body RETURNS a prompt string and the CLI sends it to the AI
(use Prompt when the feature's job is to compose a question/analysis for the model).
'@
        $workedExample = @'

Worked example for "ask the AI a one-off question":
{"command":"ask","description":"Ask the AI a one-off question","commandType":"Action","body":"if ([string]::IsNullOrWhiteSpace($CommandInput)) {\n    Write-Host \"Usage: /ask <question>\" -ForegroundColor Yellow\n    return\n}\n$body = @{\n    model    = (Get-GenAIDefaultModel)\n    messages = @( @{ role = 'user'; content = $CommandInput } )\n}\n$response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body $body\nif ($response) {\n    Write-Host $response.choices[0].message.content -ForegroundColor White\n}","testHint":"/ask what is dns"}
'@
    } else {
        $formatContract = @'

Return EXACTLY this, and nothing else:
COMMAND: <one lowercase word, the slash-command name>
DESCRIPTION: <one short line>
COMMANDTYPE: Action or Prompt
TESTHINT: /<command> <example argument>

```powershell
<the function body only>
```
COMMANDTYPE Action = the body runs locally and prints its own output.
COMMANDTYPE Prompt = the body RETURNS a prompt string and the CLI sends it to the AI.
'@
        $workedExample = @'

Worked example for "ask the AI a one-off question":
COMMAND: ask
DESCRIPTION: Ask the AI a one-off question
COMMANDTYPE: Action
TESTHINT: /ask what is dns

```powershell
if ([string]::IsNullOrWhiteSpace($CommandInput)) {
    Write-Host "Usage: /ask <question>" -ForegroundColor Yellow
    return
}
$body = @{
    model    = (Get-GenAIDefaultModel)
    messages = @( @{ role = 'user'; content = $CommandInput } )
}
$response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Body $body
if ($response) {
    Write-Host $response.choices[0].message.content -ForegroundColor White
}
```
'@
    }

    $systemPrompt = $contractCore + $starkCard + $formatContract + $workedExample

    if (-not [string]::IsNullOrWhiteSpace($exampleSource)) {
        $systemPrompt += ("`n`nReference implementation (an existing command in this CLI; mimic its patterns):`n" + $exampleSource)
    }

    $userPrompt = "Feature request: " + $Description + "`n`nWrite the function body following the contract and format above."

    $chatHistory = @(
        @{ role = 'system'; content = $systemPrompt },
        @{ role = 'user';   content = $userPrompt }
    )

    $maxAttempts    = 3
    $maxApiFailures = 3
    $attempt        = 0
    $apiFailures    = 0
    $done           = $false

    # Audit fields are seeded here so the record is always complete, even on early failure.
    $command      = ''
    $description  = ''
    $fullCode     = ''
    $issues       = @()
    $warnings     = @()
    $decision     = 'failed'
    $savedPath    = ''
    $willOverwrite = $false
    $commandType  = 'Action'
    $testHint     = ''
    $critiqueRounds = 0
    $lastCritique   = @()
    $lastIssues     = @()

    while (-not $done -and $attempt -lt $maxAttempts) {
        $attempt++
        if ($attempt -gt 1) { Write-Host ("`n• Attempt $attempt of $maxAttempts...") -ForegroundColor DarkGray }

        # http: build body with response_format when JSON mode is active; cli: Invoke-GenAIBuildCall
        # handles the stateless one-shot path and ignores temperature/max_tokens.
        $buildMessages = $chatHistory
        if ($jsonMode -and -not ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli')) {
            # Attach response_format for http providers only: pass via a wrapper body that
            # Invoke-GenAIRestCall receives when we are NOT in cli mode.
            $httpBody = @{ model = $Model; messages = $buildMessages; temperature = $buildTemperature; max_tokens = $buildMaxTokens; response_format = @{ type = 'json_object' } }
        }

        Write-Host "`n• Generating with the model (this can take a few seconds)..." -ForegroundColor DarkGray

        # Transport failures are distinct from "the model wrote bad code": they must not
        # silently consume a validation attempt.
        $aiText = $null
        $gatewayHint = $null
        try {
            if ($jsonMode -and -not ($script:genAIProvider -and $script:genAIProvider.Kind -eq 'cli')) {
                $response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Method 'Post' -Body $httpBody
                $aiText = [string]$response.choices[0].message.content
            } else {
                $aiText = Invoke-GenAIBuildCall -Messages $buildMessages -Model $Model -Temperature $buildTemperature -MaxTokens $buildMaxTokens
            }
        } catch {
            $aiText = $null
            $errMsg = $_.Exception.Message
            try { $gatewayHint = Get-GenAIGatewayErrorHint -ErrorRecord $_ } catch { $gatewayHint = $null }
            if ($gatewayHint) { $errMsg = $gatewayHint.Hint }
            Write-Host ("`n• Gateway error: " + $errMsg) -ForegroundColor Red
        }

        if ($null -eq $aiText) {
            $apiFailures++
            $attempt--
            Write-Host ("• Gateway call failed (transport/proxy), not a code problem. ($apiFailures/$maxApiFailures)") -ForegroundColor Red
            if ($apiFailures -ge $maxApiFailures) {
                Write-Host "• Giving up after repeated gateway failures.`n" -ForegroundColor Red
                break
            }
            $waitSeconds = [Math]::Min(8, 2 * $apiFailures)
            if ($gatewayHint -and $gatewayHint.RetryAfterSeconds -gt 0) { $waitSeconds = $gatewayHint.RetryAfterSeconds }
            Start-Sleep -Seconds $waitSeconds
            continue
        }
        $chatHistory += @{ role = 'assistant'; content = $aiText }

        # --- Parse + validate the model output (extracted, unit-tested helper) ---
        $existing = @()
        if ($script:GenAISlashCommands) { $existing = @($script:GenAISlashCommands.Keys) }
        $v = Test-GenAIFeatureBody -AiText $aiText -FeatureName $FeatureName -Description $Description -ExistingCommands $existing

        $command       = $v.Command
        $description   = $v.Description
        $fullCode      = $v.FullCode
        $issues        = @($v.Issues)
        $warnings      = @($v.Warnings)
        $willOverwrite = $v.WillOverwrite
        $commandType   = $v.CommandType
        $testHint      = $v.TestHint
        if ($issues.Count -gt 0) { $lastIssues = $issues }

        if ($issues.Count -gt 0) {
            Write-Host ("• Validation found $($issues.Count) issue(s). Asking the model to revise...") -ForegroundColor Yellow
            $issueText = (($issues | ForEach-Object { "- " + $_ }) -join "`n")
            if ($jsonMode) {
                $retryPrompt = @'
Your previous attempt needs changes:
__ISSUES__

Return EXACTLY one corrected JSON object with the same fields (command, description,
commandType, body, testHint) and no other text. The body must contain ONLY the function
body statements - no function declaration, no param() block, no [CmdletBinding()].
'@
            } else {
                $retryPrompt = @'
Your previous attempt needs changes:
__ISSUES__

Return COMMAND, DESCRIPTION, COMMANDTYPE, TESTHINT, and a single ```powershell block
containing ONLY the function body. Do not include a function declaration, param() block,
[CmdletBinding()], or Register-GenAISlashCommand - the CLI supplies those.
'@
            }
            $retryPrompt = $retryPrompt.Replace('__ISSUES__', $issueText)
            $chatHistory += @{ role = 'user'; content = $retryPrompt }
            continue
        }

        # --- Advisory critique on the fast model (static review; never blocks) ---
        $lastCritique = @(Get-GenAIFeatureCritique -Code $fullCode)
        if ($lastCritique.Count -gt 0 -and $critiqueRounds -lt 1) {
            $critiqueRounds++
            $attempt--   # critique revisions do not consume generation attempts
            Write-Host ("• Critique found " + $lastCritique.Count + " concern(s). Asking for one revision...") -ForegroundColor Yellow
            $critText = (($lastCritique | ForEach-Object { "- " + $_ }) -join "`n")
            $chatHistory += @{ role = 'user'; content = ("A code reviewer flagged these runtime concerns:`n" + $critText + "`n`nRevise the body to address them. Keep the same output format as before.") }
            continue
        }

        # --- Confirm-before-save gate (human-in-the-loop; required for IL5) ---
        Write-Host "`n• Validation passed. Review the generated feature:" -ForegroundColor Green
        Write-Host ("-" * 60) -ForegroundColor DarkGray
        $lineNo = 1
        foreach ($line in ($fullCode -split "`n")) {
            Write-Host ("{0,4}: {1}" -f $lineNo, ($line -replace "`r", '')) -ForegroundColor Gray
            $lineNo++
        }
        Write-Host ("-" * 60) -ForegroundColor DarkGray
        Write-Host ("• Command : /$command") -ForegroundColor Cyan
        Write-Host ("• File    : " + (Join-Path -Path $publicPath -ChildPath ($FeatureName + '.ps1'))) -ForegroundColor Cyan
        if ($willOverwrite) { Write-Host ("• WARNING : /$command already exists and WILL be overwritten.") -ForegroundColor Yellow }
        foreach ($w in $warnings) { Write-Host ("• NOTE    : " + $w) -ForegroundColor Yellow }

        foreach ($ci in $lastCritique) { Write-Host ("• REVIEW  : " + $ci) -ForegroundColor Yellow }
        $targetPreview = Join-Path -Path $publicPath -ChildPath ($FeatureName + '.ps1')
        if (Test-Path -LiteralPath $targetPreview) {
            $oldContent = Get-Content -LiteralPath $targetPreview -Raw
            Write-Host "• Overwrite diff (old - / new +):" -ForegroundColor Yellow
            foreach ($dl in @(Get-GenAIDiffPreview -OldText $oldContent -NewText $fullCode)) {
                $col = 'DarkGray'
                if ($dl.StartsWith('+')) { $col = 'Green' } elseif ($dl.StartsWith('-')) { $col = 'Red' }
                Write-Host ("    " + $dl) -ForegroundColor $col
            }
        }

        $confirm = Read-GenAIPrompt -Prompt "Save and register this feature? (y/N)"
        if ($confirm -match '^(?i)(y|yes)$') {
            $targetPath = Join-Path -Path $publicPath -ChildPath ($FeatureName + '.ps1')
            Set-Content -Path $targetPath -Value $fullCode -Encoding UTF8
            $savedPath = $targetPath
            $decision = 'saved'
            Write-Host ("`n• Saved to: " + $targetPath) -ForegroundColor Green
            Write-Host "• Type /reload to activate it.`n" -ForegroundColor Yellow
            if (-not [string]::IsNullOrWhiteSpace($testHint)) {
                Write-Host ("• Try     : " + $testHint + "   (type it yourself - nothing runs automatically)") -ForegroundColor Cyan
            }
        } else {
            $decision = 'aborted'
            Write-Host "`n• Aborted. Nothing was written.`n" -ForegroundColor Yellow
        }
        $done = $true
    }

    if (-not $done -and $decision -ne 'aborted' -and $decision -ne 'saved') {
        $decision = 'failed'
        Write-Host "`n• Validation did not pass after $maxAttempts attempts - nothing was saved. Last issues:" -ForegroundColor Red
        foreach ($i in @($lastIssues | Select-Object -First 5)) { Write-Host ("    - " + $i) -ForegroundColor Red }
    }

    # --- Audit log: append-only JSONL of (prompt, output, decision). Required for IL5 traceability. ---
    try {
        if (-not (Test-Path -Path $logPath)) { New-Item -ItemType Directory -Path $logPath -Force | Out-Null }
        $auditFile = Join-Path -Path $logPath -ChildPath 'buildfeature-audit.jsonl'
        $record = [pscustomobject][ordered]@{
            timestampUtc = (Get-Date).ToUniversalTime().ToString('o')
            user         = $env:USERNAME
            featureName  = $FeatureName
            command      = $command
            description  = $description
            request      = $Description
            model        = $Model
            provider     = $(if ($script:genAIProvider) { $script:genAIProvider.Name } else { 'stark' })
            attempts     = $attempt
            decision     = $decision
            savedPath    = $savedPath
            issues       = $issues
            warnings     = $warnings
            commandType    = $commandType
            jsonMode       = [bool]$jsonMode
            testHint       = $testHint
            critiqueIssues = @($lastCritique)
            exampleUsed    = $exampleUsed
            generated      = $fullCode
        }
        Add-Content -Path $auditFile -Value ($record | ConvertTo-Json -Depth 6 -Compress) -Encoding UTF8
    } catch {
        Write-Host ("• (Audit log write failed: " + $_.Exception.Message + ")") -ForegroundColor DarkYellow
    }
}

Register-GenAISlashCommand -Name 'buildfeature' -Description 'Generate, validate, and register a new CLI feature' -Type 'Action' -Action {
    param($CommandInput)
    New-GenAIFeature -Description $CommandInput
}
