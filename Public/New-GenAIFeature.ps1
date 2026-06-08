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
        Windows PowerShell 5.1. Registered as the /buildfeature slash command. IL5 governance: keeps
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
    $FeatureName = Read-Host "• Enter a function name (e.g., Invoke-ServerPing)"
    if ([string]::IsNullOrWhiteSpace($FeatureName)) { $FeatureName = "Invoke-NewFeature" }
    $FeatureName = $FeatureName -replace '[^a-zA-Z0-9\-]', ''
    if (-not ($FeatureName -match '-')) { $FeatureName = "Invoke-$FeatureName" }

    Write-Host "`n• Designing feature [$FeatureName]..." -ForegroundColor DarkGray

    # Positive, example-driven prompt. The model writes ONLY the function body; the tool emits
    # the wrapper, param block, and Register-GenAISlashCommand deterministically.
    $systemPrompt = @'
You are a Windows PowerShell 5.1 engineer writing ONE feature for an existing CLI.

You write ONLY the BODY of a function. The CLI supplies the function wrapper, the parameter
block, and the slash-command registration. Do NOT write a function declaration, a param()
block, [CmdletBinding()], or Register-GenAISlashCommand. Write only the statements that go
inside the function.

Contract:
- Your code runs inside a function that already declares:  param([string]$CommandInput)
- $CommandInput is the user's argument string and may be empty. Handle the empty case.
- Show results by writing them (Write-Host, or just emit a string/object). Output is shown.
- Windows PowerShell 5.1 only.
- If you need the AI gateway, call it EXACTLY as in the example: pass a hashtable to -Body.
  Do NOT use ConvertTo-Json (the gateway serializes). Do NOT call any external URL.
- For the model, call (Get-GenAIDefaultModel) exactly as in the example. Do NOT hardcode a model name.
- Do NOT write comment-based help (a <# ... #> block) or function header comments; the CLI adds help.

Return EXACTLY this, and nothing else:
COMMAND: <one lowercase word, the slash-command name>
DESCRIPTION: <one short line>

```powershell
<the function body only>
```

Worked example for "ask the AI a one-off question":
COMMAND: ask
DESCRIPTION: Ask the AI a one-off question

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

    while (-not $done -and $attempt -lt $maxAttempts) {
        $attempt++
        if ($attempt -gt 1) { Write-Host ("`n• Attempt $attempt of $maxAttempts...") -ForegroundColor DarkGray }

        $body = @{ model = $Model; messages = $chatHistory }

        # Transport failures are distinct from "the model wrote bad code": they must not
        # silently consume a validation attempt.
        $response = $null
        try {
            $response = Invoke-GenAIRestCall -Endpoint 'chat/completions' -Method 'Post' -Body $body
        } catch {
            $response = $null
            Write-Host ("`n• Gateway error: " + $_.Exception.Message) -ForegroundColor Red
        }

        if ($null -eq $response -or $null -eq $response.choices) {
            $apiFailures++
            $attempt--
            Write-Host ("• Gateway call failed (transport/proxy), not a code problem. ($apiFailures/$maxApiFailures)") -ForegroundColor Red
            if ($apiFailures -ge $maxApiFailures) {
                Write-Host "• Giving up after repeated gateway failures.`n" -ForegroundColor Red
                break
            }
            Start-Sleep -Seconds ([Math]::Min(8, 2 * $apiFailures))
            continue
        }

        $aiText = $response.choices[0].message.content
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

        if ($issues.Count -gt 0) {
            Write-Host ("• Validation found $($issues.Count) issue(s). Asking the model to revise...") -ForegroundColor Yellow
            $issueText = (($issues | ForEach-Object { "- " + $_ }) -join "`n")
            $retryPrompt = @'
Your previous attempt needs changes:
__ISSUES__

Return COMMAND, DESCRIPTION, and a single ```powershell block containing ONLY the function
body. Do not include a function declaration, param() block, [CmdletBinding()], or
Register-GenAISlashCommand — the CLI supplies those.
'@
            $retryPrompt = $retryPrompt.Replace('__ISSUES__', $issueText)
            $chatHistory += @{ role = 'user'; content = $retryPrompt }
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

        $confirm = Read-Host "`n• Save and register this feature? (y/N)"
        if ($confirm -match '^(?i)(y|yes)$') {
            $targetPath = Join-Path -Path $publicPath -ChildPath ($FeatureName + '.ps1')
            Set-Content -Path $targetPath -Value $fullCode -Encoding UTF8
            $savedPath = $targetPath
            $decision = 'saved'
            Write-Host ("`n• Saved to: " + $targetPath) -ForegroundColor Green
            Write-Host "• Type /reload to activate it.`n" -ForegroundColor Yellow
        } else {
            $decision = 'aborted'
            Write-Host "`n• Aborted. Nothing was written.`n" -ForegroundColor Yellow
        }
        $done = $true
    }

    if (-not $done -and $decision -ne 'aborted' -and $decision -ne 'saved') {
        $decision = 'failed'
        Write-Host "`n• Could not produce a valid feature. Try rephrasing your request.`n" -ForegroundColor Red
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
            attempts     = $attempt
            decision     = $decision
            savedPath    = $savedPath
            issues       = $issues
            warnings     = $warnings
            generated    = $fullCode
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
