function Invoke-GenAIMemoryDistill {
    <#
    .SYNOPSIS
        Asks the fast model for candidate memories and writes the ones the user confirms.
    .DESCRIPTION
        The model proposes, the human ratifies, everything is logged - the same shape as
        /buildfeature. Steps: resolve the fast model, build a redacted prompt, call it through
        Invoke-GenAIBuildCall, parse and validate the envelope, resolve each candidate to
        new/update/discard, then ask per item (showing name, description, and body - and, for an
        update, the body it would replace) and write only on 'y'.

        Governance properties enforced here:
        - Source is written as 'distilled' unconditionally and is never taken from the model.
        - A candidate that duplicates a source 'human' fact is discarded WITHOUT being shown, so the
          user is never invited to approve a model edit of their own writing.
        - There is no bulk-accept path. Every written memory required its own keystroke.
        - accepted, declined and error are all audited. The audit record's 'description' is a
          one-line summary; a candidate's full Body is NEVER written to the audit log - an accepted
          body already lives in its memory file, and logging a declined one would copy rejected
          model text into a second location.

        Nothing here ever throws to the caller. Every external call this function makes - resolving
        the fast model, the model call itself, parsing its reply, scoring candidates against the
        existing store, prompting the human (Read-GenAIPrompt falls back to Read-Host outside the
        TUI, which throws when the console is redirected - exactly the headless/session-close
        context this function is built for), rendering output, saving a memory, and refreshing the
        cache afterward - runs under try/catch. A narrower catch around the model call preserves its
        own message and audit detail; an outer catch around the entire body is the backstop for
        every other step, so a caller (a session-close hook, or a slash command with no wrapper of
        its own) can call this without a guard. A failure audits 'error' and returns however many
        memories were ALREADY written before it happened - never hard-coded to 0 - so a crash during
        the post-write cache refresh still reports the write that already landed.

        An 'update' preserves the target's Created and refreshes Updated, and its prompt shows the
        existing body next to the proposed one - 'replace this with that' is not judgeable from the
        new text alone. The closing summary distinguishes new memories from updated ones so it stays
        accurate for a mixed batch.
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
        memories; the whole body runs under an outer try/catch backstop (plus a narrower inner catch
        around the model call), so this function never throws to its caller under any failure.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory = $true)][ValidateSet('distill', 'compact', 'close')][string]$Trigger,
        [string]$Root,
        [string]$AuditPath
    )

    $written = 0
    $updated = 0

    # Defined once, invoked from both the inner (model-call) catch and the outer backstop catch.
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

    try {
        $wd = [string]$script:genAISessionWorkingDir
        # Get-GenAIFastModel is inside the protected region on purpose: a broken $env:GENAI_FAST_MODEL
        # resolution or a missing default model must audit 'error' and return, not throw.
        $model = Get-GenAIFastModel

        # 1. Ask the model.
        try {
            $messages = @(ConvertTo-GenAIDistillPrompt -History @($script:genAIChatHistory) -Index ([string]$script:GenAIMemoryIndex))
            $reply = [string](Invoke-GenAIBuildCall -Messages $messages -Model $model -Temperature 0.2 -MaxTokens 2000)
        } catch {
            Write-GenAIOutput -Text ("  Distillation failed: " + $_.Exception.Message) -Color 'Yellow'
            & $audit 'error' @{} '' '' $_.Exception.Message $Trigger $AuditPath
            return [int]$written
        }

        # 2. Parse and validate.
        $parsed = ConvertFrom-GenAIDistillResponse -Text $reply
        if (-not [string]::IsNullOrWhiteSpace([string]$parsed.Error)) {
            Write-GenAIOutput -Text ("  Distillation returned nothing usable: " + [string]$parsed.Error) -Color 'Yellow'
            & $audit 'error' @{} '' '' ([string]$parsed.Error) $Trigger $AuditPath
            return [int]$written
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
            return [int]$written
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
            Write-GenAIOutput -Text ("    description: " + [string]$c.Description) -Color 'Gray'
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
                if ($o.Disposition -eq 'update') { $updated++ }
                & $audit 'accepted' $c $o.Disposition $scope '' $Trigger $AuditPath
            } catch {
                & $audit 'error' $c $o.Disposition $scope $_.Exception.Message $Trigger $AuditPath
            }
        }

        if ($written -gt 0) {
            Import-GenAIMemoryStore -WorkingDir $wd -Root $Root
            $newCount = $written - $updated
            $summary =
                if ($updated -gt 0 -and $newCount -gt 0) { "$written fact(s) ($newCount new, $updated updated)" }
                elseif ($updated -gt 0) { "$written fact(s) updated" }
                else { "$written new fact(s)" }
            Write-GenAIOutput -Text ("`n  Remembered $summary (source: distilled).`n") -Color 'Green'
        }
        return [int]$written
    } catch {
        # Backstop for everything the narrower catches above don't cover: Read-GenAIPrompt under a
        # redirected console, Resolve-GenAIDistillTarget, ConvertFrom-GenAIDistillResponse,
        # Get-GenAIFastModel, Write-GenAIOutput, or Import-GenAIMemoryStore throwing AFTER a memory
        # already landed. $written is returned as-is - never reset to 0 - so a write that already
        # succeeded is still counted even though a later step in the same call failed.
        & $audit 'error' @{} '' '' $_.Exception.Message $Trigger $AuditPath
        return [int]$written
    }
}
