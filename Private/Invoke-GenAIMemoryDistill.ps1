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
        - accepted, declined, discarded and error are all audited. 'discarded' is its own literal,
          not a reuse of 'declined', so "the machine refused on the human's behalf" stays
          distinguishable from "the human said no"; without it an empty run and an
          all-human-duplicates run looked identical in the log and the never-touch-a-human-fact
          invariant could not be audited at all. The audit record's 'description' is a one-line
          summary; a candidate's full Body is NEVER written to the audit log - an accepted body
          already lives in its memory file, and logging a declined or discarded one would copy
          rejected model text into a second location.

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
    .PARAMETER TimeoutSec
        Optional wall-clock bound on the model call, in seconds. 0 (the default) waits indefinitely,
        which is right for an explicit /memory distill - the user asked for it and can interrupt. The
        AUTOMATIC triggers pass a bound instead, because the spec requires that a slow call never
        block a compaction or an exit. http providers only; the claude CLI shell-out cannot be bounded.
    .EXAMPLE
        Invoke-GenAIMemoryDistill -Trigger 'distill'
    .NOTES
        PowerShell 7.6+. Private (not exported). Makes ONE fast-model call; writes only confirmed
        memories; the whole body runs under an outer try/catch backstop (plus a narrower inner catch
        around the model call), so this function never throws to its caller under any failure.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingEmptyCatchBlock', '',
        Justification = 'The two empty catches are inside the outer backstop, whose whole contract is that this function never throws. One guards the post-failure cache refresh, the other guards the warning itself - and Write-GenAIOutput throwing is one of the failures that reaches this catch. Re-throwing or Write-Error-ing from either would defeat the backstop and let a session-close distillation block an exit.')]
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory = $true)][ValidateSet('distill', 'compact', 'close')][string]$Trigger,
        [string]$Root,
        [string]$AuditPath,
        [int]$TimeoutSec = 0
    )

    $written = 0
    $updated = 0

    # Defined once, invoked from every decision point and from both catches.
    # $rec carries the RESOLVED write coordinates (@{ Name; Type; Scope; Description }), never the
    # raw candidate: the audit must describe the file that was actually written, not the one the
    # model proposed. An 'update' whose target is named differently used to log the candidate's name,
    # recording an update to a file that was never touched.
    $audit = {
        param($decision, $rec, $disposition, $detail, $trig, $path)
        Add-GenAIMemoryAuditRecord -Path $path -Record @{
            timestampUtc = (Get-Date).ToUniversalTime().ToString('o')
            user         = $env:USERNAME
            model        = $model
            trigger      = $trig
            name         = [string]$rec.Name
            type         = [string]$rec.Type
            scope        = [string]$rec.Scope
            disposition  = [string]$disposition
            decision     = [string]$decision
            description  = [string]$rec.Description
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
            $reply = [string](Invoke-GenAIBuildCall -Messages $messages -Model $model -Temperature 0.2 -MaxTokens 2000 -TimeoutSec $TimeoutSec)
        } catch {
            Write-GenAIOutput -Text ("  Distillation failed: " + $_.Exception.Message) -Color 'Yellow'
            & $audit 'error' @{} '' $_.Exception.Message $Trigger $AuditPath
            return [int]$written
        }

        # 2. Parse and validate.
        $parsed = ConvertFrom-GenAIDistillResponse -Text $reply
        if (-not [string]::IsNullOrWhiteSpace([string]$parsed.Error)) {
            Write-GenAIOutput -Text ("  Distillation returned nothing usable: " + [string]$parsed.Error) -Color 'Yellow'
            & $audit 'error' @{} '' ([string]$parsed.Error) $Trigger $AuditPath
            return [int]$written
        }

        # 3. Resolve dispositions AND write coordinates in one step; human duplicates are dropped
        #    before the user ever sees them. Name/Type/Scope come from the resolver and are used
        #    verbatim below for the prompt, the write and the audit - re-deriving any of them here is
        #    what let the guard and the write disagree.
        #
        #    Two passes, because the pure resolver cannot see the filesystem and the write path is not
        #    a pure function of the name (Resolve-GenAISafeNamePath's legacy-ASCII fallback depends on
        #    what is on disk). Pass 1 asks for the write coordinates; this function - where IO already
        #    lives - then reads whoever occupies the file those coordinates resolve to, through the
        #    SAME Resolve-GenAIMemoryFilePath call Save-GenAIMemory makes; pass 2 rules on that
        #    occupant as data. That is what makes the file the guard inspected provably the file the
        #    write lands on. Pass 2 is skipped when the path is vacant: with -CollisionTarget $null it
        #    is by definition identical to pass 1, and the resolver rescans the whole store.
        $offers = [System.Collections.Generic.List[object]]::new()
        foreach ($c in @($parsed.Candidates)) {
            $r = Resolve-GenAIDistillTarget -Candidate $c -Memories @($script:GenAIMemory)
            $occupant = Get-GenAIMemoryOccupant -Name ([string]$r.Name) -Scope ([string]$r.Scope) -WorkingDir $wd -Root $Root
            if ($null -ne $occupant) {
                $r = Resolve-GenAIDistillTarget -Candidate $c -Memories @($script:GenAIMemory) -CollisionTarget $occupant
            }
            if ([string]$r.Disposition -eq 'discard') {
                # Audited, never silent. This is the never-touch-a-human-fact invariant firing, and it
                # is the most governance-relevant event distillation can produce - yet with only
                # accepted/declined/error in the log an empty run and an all-human-duplicates run were
                # indistinguishable, so the invariant could not be shown to have EVER fired in
                # production. 'discarded' is deliberately a new literal rather than a reuse of
                # 'declined': "the machine refused on the human's behalf" must stay distinguishable
                # from "the human said no", which is the entire point of recording it.
                #
                # detail carries the route and the fact it duplicates, so the log answers "which of my
                # facts did this protect?". The candidate's one-line description is logged and its Body
                # is NOT - the same privacy rule declines already follow: logging a refused body copies
                # rejected model text into a second location for no operational benefit.
                #
                # Candidates the PARSER rejected are not logged here and must not be: they never
                # reached a disposition, so they are parse noise, not governance events.
                # An absent Source is reported as 'human' because that is precisely how the resolver
                # treated it - the log must say what the decision was actually based on.
                $tsrc = ([string]$r.Target.Source).Trim()
                if ([string]::IsNullOrWhiteSpace($tsrc)) { $tsrc = 'human' }
                $why = "duplicate of source '" + $tsrc + "' fact '" +
                       ([string]$r.Target.Name) + "' (" + ([string]$r.Reason) + " match)"
                & $audit 'discarded' @{
                    Name = [string]$r.Name; Type = [string]$r.Type; Scope = [string]$r.Scope
                    Description = [string]$c.Description
                } $r.Disposition $why $Trigger $AuditPath
                continue
            }
            $offers.Add([pscustomobject]@{
                Candidate   = $c
                Disposition = [string]$r.Disposition
                Target      = $r.Target
                Name        = [string]$r.Name
                Type        = [string]$r.Type
                Scope       = [string]$r.Scope
            })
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
            # The one description of this write, shared by the prompt, the file, and the audit.
            $rec = @{ Name = [string]$o.Name; Type = [string]$o.Type; Scope = [string]$o.Scope; Description = [string]$c.Description }
            $verb = if ($o.Disposition -eq 'update') { 'Update' } else { 'Write' }
            Write-GenAIOutput -Text ("`n  Candidate $i/$($offers.Count)  ($($rec.Type), $($rec.Scope) scope, $($o.Disposition))") -Color 'Cyan'
            Write-GenAIOutput -Text ("    name: " + $rec.Name) -Color 'Gray'
            Write-GenAIOutput -Text ("    description: " + $rec.Description) -Color 'Gray'
            Write-GenAIOutput -Text ("    " + [string]$c.Body) -Color 'Gray'
            if ($o.Disposition -eq 'update') {
                Write-GenAIOutput -Text ("    replaces: " + [string]$o.Target.Body) -Color 'DarkGray'
            }
            $ans = Read-GenAIPrompt -Prompt "$verb this memory? (y/N) "
            if ([string]$ans -notmatch '^(y|yes)$') {
                & $audit 'declined' $rec $o.Disposition '' $Trigger $AuditPath
                continue
            }

            $now = (Get-Date).ToString('s')
            $created = if ($o.Disposition -eq 'update' -and $o.Target) { [string]$o.Target.Created } else { $now }
            $memory = @{
                # Name/Type from the resolver, NOT the candidate: for an update these are the
                # target's, so the write replaces that fact instead of forking a second file beside it.
                Name = $rec.Name; Description = $rec.Description; Type = $rec.Type
                Triggers = @($c.Triggers)
                Source = 'distilled'   # NEVER from the model - see .DESCRIPTION
                Created = $created; Updated = $now; Body = [string]$c.Body
            }
            try {
                Save-GenAIMemory -Memory $memory -Scope $rec.Scope -WorkingDir $wd -Root $Root `
                    -HistoryNote "$(if ($o.Disposition -eq 'update') { 'distill-update' } else { 'distill' }): $($memory.Name) ($($rec.Scope), distilled)" | Out-Null
                $written++
                if ($o.Disposition -eq 'update') { $updated++ }
                & $audit 'accepted' $rec $o.Disposition '' $Trigger $AuditPath
            } catch {
                # Audit FIRST (it never throws), then tell the user. On an explicit /memory distill a
                # silent failure is indistinguishable from success: they answered 'y' and would
                # otherwise see nothing at all, since $written stays 0 and suppresses the summary too.
                & $audit 'error' $rec $o.Disposition $_.Exception.Message $Trigger $AuditPath
                Write-GenAIOutput -Text ("  Could not save '" + $rec.Name + "': " + $_.Exception.Message) -Color 'Yellow'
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
        $msg = $_.Exception.Message
        & $audit 'error' @{} '' $msg $Trigger $AuditPath

        # A write that landed before the failure is ON DISK but not in the cached index, and the
        # index is injected into every later prompt - so the fact would be invisible until the next
        # /reload. Every write path owes the cache an invalidation, including this one. Guarded
        # because this is the path where Import-GenAIMemoryStore itself may be what threw.
        if ($written -gt 0) {
            try { Import-GenAIMemoryStore -WorkingDir $wd -Root $Root } catch {
                # Already in the backstop; a second cache failure cannot be reported any further.
            }
        }

        # Say something. This catch also covers a failure part-way through a review the user was
        # actively answering, where returning quietly looks exactly like "nothing to remember".
        # Its own guard: Write-GenAIOutput throwing is one of the things that lands us here.
        try { Write-GenAIOutput -Text ("  Distillation stopped: " + $msg) -Color 'Yellow' } catch {
            # No output channel available - there is nowhere left to report this.
        }
        return [int]$written
    }
}
