function Resolve-GenAIDistillTarget {
    <#
    .SYNOPSIS
        Decides whether a distillation candidate is new, an update, or a duplicate to discard - and
        resolves the exact file coordinates the write would land on.
    .DESCRIPTION
        Pure helper (no I/O). This is THE single place that answers both halves of the same question:
        "is this the same fact?" AND "which file would accepting it write to?". Those two answers must
        come from one step. When the guard reasoned about one file and the write targeted another, a
        model-authored write could silently destroy a source 'human' fact, and an accepted 'update'
        could duplicate instead of replacing (both found in the final branch review, 2026-07-26).

        Returns @{ Disposition; Target; Score; Name; Type; Scope } where Name/Type/Scope are the WRITE
        COORDINATES - what the caller must pass to Save-GenAIMemory and record in the audit. Never
        re-derive them at the call site; that is exactly the drift this function exists to remove.

        Two independent duplicate checks run, in this order:

        1. SCORE (the spec's mechanism). Scores every existing memory against the candidate's own text
           using Sub-project B's Get-GenAIMemoryScore, and takes the highest scorer above -Threshold.
           Name matching alone was rejected for this job: a duplicate the model phrases differently
           derives a different name and would slip through as new - exactly the case dedupe exists to
           catch.

           The threshold defaults to 12, deliberately stricter than recall's 6: recall's false positive
           costs some prompt tokens, but a false dedupe match either silently discards a real candidate
           or overwrites the wrong memory.

        2. NAME COLLISION (the safety net the score check cannot provide). Below the threshold the
           scorer says "different fact" - but Save-GenAIMemory writes by NAME within a scope, so a
           candidate whose derived name already exists in the scope it would land in OVERWRITES that
           file regardless of what the scorer concluded. A sub-threshold match is precisely where the
           two used to disagree, and the write won. So after the score check comes up empty, the
           candidate's derived name is looked up in its target scope - matched on the SANITIZED
           (safe) name both sides resolve to, since that, not the stored 'name:', is what picks the
           file Save-GenAIMemory opens:

             collision with a 'human' fact     -> 'discard'  (never offered; see below)
             collision with a 'distilled' fact -> 'update'   (so the user sees the 'replaces:' line)
             no collision                      -> 'new'

           A same-name fact in the OTHER scope is not a collision: scopes are separate directories, so
           a workspace write cannot clobber a global file. This mirrors /remember's own refusal
           (New-GenAIMemory guard 2), which is scope-qualified for the same reason. The less-trusted
           writer must not have weaker guards than the human-typed one.

        Governance:
          match is source 'human'     -> 'discard'  (a model may never alter a human-authored fact)
          match is source 'distilled' -> 'update'
          nothing matched at all      -> 'new'

        A record with NO Source is treated as 'human' - the safer default, since mislabelling a human
        fact as distilled would let a model overwrite it.

        UPDATE COORDINATES ARE THE TARGET'S, NOT THE CANDIDATE'S. Name, Type and Scope all come from
        the matched record. Per the spec an update rewrites only description, body and triggers; the
        target's identity (its name) and its classification (its type, and therefore its scope) are
        preserved. Taking Name from the candidate created a second file and left the target intact;
        taking Type from the candidate could move the fact to the other scope, producing two files
        under one name. Keeping Type with Scope also keeps the written file self-consistent - a
        'user'-typed fact can never end up sitting in a workspace directory.

        A record's scope is read from its Scope key (Get-GenAIMemoryList tags every record it loads).
        Hand-built records without one fall back to Resolve-GenAIMemoryScope over their Type, which is
        where that record would live by default.
    .PARAMETER Candidate
        A candidate from ConvertFrom-GenAIDistillResponse.
    .PARAMETER Memories
        Existing records (typically $script:GenAIMemory).
    .PARAMETER Threshold
        Minimum score to count as the same fact (default 12).
    .EXAMPLE
        $r = Resolve-GenAIDistillTarget -Candidate $c -Memories @($script:GenAIMemory)
        Save-GenAIMemory -Memory @{ Name = $r.Name; Type = $r.Type; ... } -Scope $r.Scope
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Candidate,
        [AllowEmptyCollection()][object[]]$Memories = @(),
        [int]$Threshold = 12
    )

    $text = (@(
        [string]$Candidate.Name
        [string]$Candidate.Description
        [string]$Candidate.Body
        (@($Candidate.Triggers) -join ' ')
    ) -join ' ')
    $tokens = @(Get-GenAIMemoryTokenSet -Text $text)

    $toHashtable = {
        param($r)
        if ($r -is [hashtable]) { return $r }
        $h = @{}
        foreach ($p in @($r.PSObject.Properties)) { $h[$p.Name] = $p.Value }
        return $h
    }

    # The scope a record actually lives in. Records loaded by Get-GenAIMemoryList always carry Scope;
    # the Type fallback covers hand-built records and is the scope such a record would default to.
    $scopeOf = {
        param($h)
        $s = ([string]$h.Scope).Trim().ToLowerInvariant()
        if ($s -eq 'global' -or $s -eq 'workspace') { return $s }
        return (Resolve-GenAIMemoryScope -Type ([string]$h.Type))
    }

    # The coordinates an existing record occupies, used whenever it becomes the update target.
    $coordsOf = {
        param($h)
        # A record read from disk always has a valid type (ConvertFrom-GenAIMemoryFile rejects any
        # other), so this fallback only ever fires for a hand-built record; keeping the candidate's
        # type there beats writing a file that cannot be parsed back.
        $t = ([string]$h.Type).Trim().ToLowerInvariant()
        if ($t -notin @('user', 'project', 'feedback', 'reference')) { $t = ([string]$Candidate.Type).Trim().ToLowerInvariant() }
        return @{ Name = ([string]$h.Name).Trim(); Type = $t; Scope = (& $scopeOf $h) }
    }

    $candName  = ([string]$Candidate.Name).Trim()
    $candType  = ([string]$Candidate.Type).Trim().ToLowerInvariant()
    $candScope = Resolve-GenAIMemoryScope -Type $candType

    # 1. Score every existing fact against the candidate's text.
    $bestScore = -1
    $best = $null
    foreach ($m in @($Memories)) {
        if (-not $m) { continue }
        $h = & $toHashtable $m
        $s = Get-GenAIMemoryScore -Memory $h -UserTokens $tokens -AssistantTokens @()
        if ($s -gt $bestScore) { $bestScore = [int]$s; $best = $m }
    }
    $score = [int][Math]::Max(0, $bestScore)

    if ($null -ne $best -and $bestScore -ge $Threshold) {
        $bh = & $toHashtable $best
        if (([string]$bh.Source).Trim() -ieq 'distilled') {
            $co = & $coordsOf $bh
            return @{ Disposition = 'update'; Target = $best; Score = $score; Name = $co.Name; Type = $co.Type; Scope = $co.Scope }
        }
        # 'human', or absent/unknown - treat as human and refuse to touch it.
        return @{ Disposition = 'discard'; Target = $best; Score = $score; Name = $candName; Type = $candType; Scope = $candScope }
    }

    # 2. Below the threshold, the write is still by name: check the file the candidate would land on.
    if (-not [string]::IsNullOrWhiteSpace($candName)) {
        # SAFE-NAMES on both sides, because the FILE is what is at stake. Save-GenAIMemory writes to
        # Resolve-GenAISafeNamePath over the record's Name, so two records collide exactly when their
        # sanitized names collide - not when their stored names match. A hand-edited human fact whose
        # frontmatter 'name:' is not already its own safe name ('Coffee Preference' living in
        # coffee-preference.md - the store is documented as hand-editable and /remember itself tells
        # users to go edit a file's triggers) is invisible to a stored-name comparison and yet IS the
        # file the write lands on. Comparing in any namespace but the write's own reintroduces the
        # guard-vs-write drift this function exists to remove.
        $candSafe = ConvertTo-GenAISessionSafeName -Name $candName
        foreach ($m in @($Memories)) {
            if (-not $m) { continue }
            $h = & $toHashtable $m
            # Case-INsensitive on purpose: the store's filesystems (Windows/IL5, macOS) treat
            # 'Coffee-Preference.md' and 'coffee-preference.md' as one and the same file.
            if ((ConvertTo-GenAISessionSafeName -Name ([string]$h.Name)) -ine $candSafe) { continue }
            if ((& $scopeOf $h) -ne $candScope) { continue }
            if (([string]$h.Source).Trim() -ieq 'distilled') {
                $co = & $coordsOf $h
                return @{ Disposition = 'update'; Target = $m; Score = $score; Name = $co.Name; Type = $co.Type; Scope = $co.Scope }
            }
            return @{ Disposition = 'discard'; Target = $m; Score = $score; Name = $candName; Type = $candType; Scope = $candScope }
        }
    }

    return @{ Disposition = 'new'; Target = $null; Score = $score; Name = $candName; Type = $candType; Scope = $candScope }
}
