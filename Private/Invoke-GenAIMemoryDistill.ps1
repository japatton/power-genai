function Invoke-GenAIMemoryDistill {
    <#
    .SYNOPSIS
        Asks the fast model for candidate memories and writes the ones the user confirms.
    .DESCRIPTION
        The model proposes, the human ratifies, everything is logged - the same shape as
        /buildfeature. Steps: build a redacted prompt, call the fast model through
        Invoke-GenAIBuildCall, parse and validate the envelope, resolve each candidate to
        new/update/discard, then ask per item and write only on 'y'.

        Governance properties enforced here:
        - Source is written as 'distilled' unconditionally and is never taken from the model.
        - A candidate that duplicates a source 'human' fact is discarded WITHOUT being shown, so the
          user is never invited to approve a model edit of their own writing.
        - There is no bulk-accept path. Every written memory required its own keystroke.
        - accepted, declined and error are all audited. Errors never throw to the caller, so a
          session-close trigger can never block exit.

        An 'update' preserves the target's Created and refreshes Updated, and its prompt shows the
        existing body next to the proposed one - 'replace this with that' is not judgeable from the
        new text alone.
    .PARAMETER Trigger
        'distill', 'compact', or 'close' - recorded in the audit so the log shows what prompted it.
    .PARAMETER Root
        Override for the memory store base dir (tests pass a TestDrive path).
    .PARAMETER AuditPath
        Override for the audit log path (tests pass a TestDrive path).
    .EXAMPLE
        Invoke-GenAIMemoryDistill -Trigger 'distill'
    .NOTES
        PowerShell 7.6+. Private (not exported). Makes ONE fast-model call; writes only confirmed
        memories; never throws.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory = $true)][ValidateSet('distill', 'compact', 'close')][string]$Trigger,
        [string]$Root,
        [string]$AuditPath
    )

    $wd = [string]$script:genAISessionWorkingDir
    $model = Get-GenAIFastModel
    $written = 0

    $audit = {
        param($decision, $cand, $disposition, $scope, $detail, $trig, $path)
        Add-GenAIMemoryAuditRecord -Path $path -Record @{
            timestampUtc = (Get-Date).ToUniversalTime().ToString('o')
            user         = $env:USERNAME
            model        = $model
            trigger      = $trig
            name         = [string]$cand.Name
            type         = [string]$cand.Type
            scope        = [string]$scope
            disposition  = [string]$disposition
            decision     = [string]$decision
            description  = [string]$cand.Description
            detail       = [string]$detail
        }
    }

    # 1. Ask the model.
    try {
        $messages = @(ConvertTo-GenAIDistillPrompt -History @($script:genAIChatHistory) -Index ([string]$script:GenAIMemoryIndex))
        $reply = [string](Invoke-GenAIBuildCall -Messages $messages -Model $model -Temperature 0.2 -MaxTokens 2000)
    } catch {
        Write-GenAIOutput -Text ("  Distillation failed: " + $_.Exception.Message) -Color 'Yellow'
        & $audit 'error' @{} '' '' $_.Exception.Message $Trigger $AuditPath
        return 0
    }

    # 2. Parse and validate.
    $parsed = ConvertFrom-GenAIDistillResponse -Text $reply
    if (-not [string]::IsNullOrWhiteSpace([string]$parsed.Error)) {
        Write-GenAIOutput -Text ("  Distillation returned nothing usable: " + [string]$parsed.Error) -Color 'Yellow'
        & $audit 'error' @{} '' '' ([string]$parsed.Error) $Trigger $AuditPath
        return 0
    }

    # 3. Resolve dispositions; human duplicates are dropped before the user ever sees them.
    $offers = [System.Collections.Generic.List[object]]::new()
    foreach ($c in @($parsed.Candidates)) {
        $r = Resolve-GenAIDistillTarget -Candidate $c -Memories @($script:GenAIMemory)
        if ([string]$r.Disposition -eq 'discard') { continue }
        $offers.Add([pscustomobject]@{ Candidate = $c; Disposition = [string]$r.Disposition; Target = $r.Target })
    }
    if ($offers.Count -eq 0) {
        Write-GenAIOutput -Text '  Nothing new worth remembering from this conversation.' -Color 'DarkGray'
        return 0
    }

    # 4. Per item, one keystroke each. No bulk accept.
    $i = 0
    foreach ($o in $offers) {
        $i++
        $c = $o.Candidate
        $scope = Resolve-GenAIMemoryScope -Type ([string]$c.Type)
        $verb = if ($o.Disposition -eq 'update') { 'Update' } else { 'Write' }
        Write-GenAIOutput -Text ("`n  Candidate $i/$($offers.Count)  ($([string]$c.Type), $scope scope, $($o.Disposition))") -Color 'Cyan'
        Write-GenAIOutput -Text ("    name: " + [string]$c.Name) -Color 'Gray'
        Write-GenAIOutput -Text ("    " + [string]$c.Body) -Color 'Gray'
        if ($o.Disposition -eq 'update') {
            Write-GenAIOutput -Text ("    replaces: " + [string]$o.Target.Body) -Color 'DarkGray'
        }
        $ans = Read-GenAIPrompt -Prompt "$verb this memory? (y/N) "
        if ([string]$ans -notmatch '^(y|yes)$') {
            & $audit 'declined' $c $o.Disposition $scope '' $Trigger $AuditPath
            continue
        }

        $now = (Get-Date).ToString('s')
        $created = if ($o.Disposition -eq 'update' -and $o.Target) { [string]$o.Target.Created } else { $now }
        $memory = @{
            Name = [string]$c.Name; Description = [string]$c.Description; Type = [string]$c.Type
            Triggers = @($c.Triggers)
            Source = 'distilled'   # NEVER from the model - see .DESCRIPTION
            Created = $created; Updated = $now; Body = [string]$c.Body
        }
        try {
            Save-GenAIMemory -Memory $memory -Scope $scope -WorkingDir $wd -Root $Root | Out-Null
            $written++
            & $audit 'accepted' $c $o.Disposition $scope '' $Trigger $AuditPath
        } catch {
            & $audit 'error' $c $o.Disposition $scope $_.Exception.Message $Trigger $AuditPath
        }
    }

    if ($written -gt 0) {
        Import-GenAIMemoryStore -WorkingDir $wd -Root $Root
        Write-GenAIOutput -Text ("`n  Remembered $written new fact(s) (source: distilled).`n") -Color 'Green'
    }
    return [int]$written
}
