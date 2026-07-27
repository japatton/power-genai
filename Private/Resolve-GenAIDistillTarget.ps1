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

        Returns @{ Disposition; Target; Score; Reason; Name; Type; Scope } where Name/Type/Scope are
        the WRITE COORDINATES - what the caller must pass to Save-GenAIMemory and record in the audit.
        Never re-derive them at the call site; that is exactly the drift this function exists to
        remove. Reason is 'none' | 'score' | 'collision' | 'stored-name' - which check ruled, recorded
        in the audit so a discarded candidate says WHY it was refused.

        Three checks run, in this order:

        1. SCORE (the spec's mechanism). Scores every existing memory against the candidate's own text
           using Sub-project B's Get-GenAIMemoryScore, and takes the highest scorer above -Threshold.
           Name matching alone was rejected for this job: a duplicate the model phrases differently
           derives a different name and would slip through as new - exactly the case dedupe exists to
           catch.

           The threshold defaults to 12, deliberately stricter than recall's 6: recall's false positive
           costs some prompt tokens, but a false dedupe match either silently discards a real candidate
           or overwrites the wrong memory.

           A score match on a 'human' fact discards IMMEDIATELY and is never revisited below - the
           governance gate is one-way.

        2. THE OCCUPANT OF THE WRITE PATH (-CollisionTarget), the safety net the score check cannot
           provide. Below the threshold the scorer says "different fact" - but Save-GenAIMemory writes
           by NAME within a scope, so whatever fact already sits in the file these coordinates resolve
           to gets OVERWRITTEN regardless of what the scorer concluded:

             occupied by a 'human' fact     -> 'discard'  (never offered; see Governance below)
             occupied by a 'distilled' fact -> 'update'   (so the user sees the 'replaces:' line)
             vacant / not supplied          -> whatever the score check decided

           This check is DATA, not a name comparison, and that is the whole point. The write path is
           not a pure function of the name: Resolve-GenAISafeNamePath falls back to the pre-Unicode
           ASCII spelling when only that file exists on disk, so a candidate named with an accent can
           resolve onto 'caf-notes.md'. No in-memory comparison of sanitized names can see that
           fallback - the earlier versions of this guard compared stored names, then sanitized names,
           and BOTH could still disagree with the write. So the caller (the orchestrator, where IO
           already lives) resolves the file through Resolve-GenAIMemoryFilePath - the same call
           Save-GenAIMemory makes - reads its occupant with Get-GenAIMemoryOccupant, and hands it in
           here. This function stays pure and its unit tests stay cheap, while the file inspected is
           provably the file written.

           The occupant is resolved FOR THESE COORDINATES, so the caller must ask this function first
           (without -CollisionTarget) to learn them. A second call with the same Candidate/Memories
           yields the same coordinates - it is pure - so the gate only ever overrides the DISPOSITION
           and the TARGET, never the coordinates. Omitting -CollisionTarget is not an error (a vacant
           path is indistinguishable from an un-asked one), but the single IO caller must always pass
           it: no in-memory data can substitute for looking at the file.

           A same-name fact in the OTHER scope is not a collision: scopes are separate directories, so
           a workspace write cannot clobber a global file. Get-GenAIMemoryOccupant is scope-qualified
           for that reason, mirroring /remember's own refusal (New-GenAIMemory guard 2).

        3. A HUMAN RECORD ALREADY CLAIMING THIS NAME (-Memories, in-memory), which check 2
           structurally cannot see. Check 2 inspects the FILE the write opens; it says nothing about a
           human fact whose frontmatter 'name:' sanitizes to the write name while LIVING IN A
           DIFFERENTLY NAMED FILE ('name: coffee-preference' inside notes-a.md - the store is
           documented as hand-editable). Nothing is overwritten there, so it is not a governance
           breach, but accepting it leaves TWO facts named coffee-preference - one 'human', one
           'distilled' - both listed by /memory list and both riding into the standing prompt index,
           where the model sees one name with two meanings.

           DISCARD-ONLY, BY CONSTRUCTION. This check can produce 'discard' and nothing else: never a
           write, never an 'update', and never a change to the resolved coordinates. That is what keeps
           it compatible with the one-shared-value rule - the coordinates still come only from the
           single shared path function, and this check merely vetoes. It skips 'distilled' records
           unconditionally (not merely "before comparing" - the skip's PRESENCE is what matters, not
           its position among the loop's filters), so it can never veto a legitimate update.

           /remember keeps exactly this check alongside its own occupant check (guard 2's union), for
           exactly this shape, but the two are not a strict-superset relationship. Distillation is
           STRONGER on the shared human-fact check: it matches SANITIZED names case-insensitively
           (catching 'Coffee Preference' vs 'coffee-preference', which /remember's raw stored-name
           comparison does not) and discards unconditionally rather than only when the body differs.
           It is deliberately WEAKER for a 'distilled' claimant living in another file, though - the
           same unconditional 'distilled' skip that protects a legitimate update also lets a
           non-occupant/non-target distilled claimant through unchallenged (a known non-governance
           residual: no 'human' fact can be involved there, since a human claimant vetoes even a
           distilled-occupant update). So the accurate framing is that distillation's human-fact
           protection is stronger, not that its guards are a superset.

        Governance:
          match is source 'human'     -> 'discard'  (a model may never alter a human-authored fact)
          match is source 'distilled' -> 'update'
          nothing matched at all      -> 'new'

        A record with NO Source is treated as 'human' - the safer default, since mislabelling a human
        fact as distilled would let a model overwrite it. Get-GenAIMemoryOccupant applies the same
        default to a file it cannot parse.

        Every check after the first is one-way: it can turn 'new' into 'update' or 'discard', and
        'update' into 'discard', but nothing can turn a 'discard' back into a write.

        UPDATE COORDINATES ARE THE SCORE TARGET'S, NOT THE CANDIDATE'S. For a score match, Name, Type
        and Scope all come from the matched record. Per the spec an update rewrites only description,
        body and triggers; the target's identity (its name) and its classification (its type, and
        therefore its scope) are preserved. Taking Name from the candidate created a second file and
        left the target intact; taking Type from the candidate could move the fact to the other scope,
        producing two files under one name. Keeping Type with Scope also keeps the written file
        self-consistent - a 'user'-typed fact can never end up sitting in a workspace directory.

        An occupant-driven update keeps the coordinates it was queried with, whatever the occupant's
        own stored 'name:' says. A hand-edited file's frontmatter need not be its own slug ('Coffee
        Preference' living in coffee-preference.md), and adopting that stored name as the write
        coordinates would resolve to a DIFFERENT file - reintroducing the drift on the update path.

        A record's scope is read from its Scope key (Get-GenAIMemoryList tags every record it loads).
        Hand-built records without one fall back to Resolve-GenAIMemoryScope over their Type, which is
        where that record would live by default.
    .PARAMETER Candidate
        A candidate from ConvertFrom-GenAIDistillResponse.
    .PARAMETER Memories
        Existing records (typically $script:GenAIMemory).
    .PARAMETER Threshold
        Minimum score to count as the same fact (default 12).
    .PARAMETER CollisionTarget
        The record occupying the file this candidate's write coordinates resolve to, from
        Get-GenAIMemoryOccupant; $null when that file is vacant. Data only - this function performs no
        I/O of its own.
    .EXAMPLE
        $r = Resolve-GenAIDistillTarget -Candidate $c -Memories @($script:GenAIMemory)
        $o = Get-GenAIMemoryOccupant -Name $r.Name -Scope $r.Scope -WorkingDir $wd
        $r = Resolve-GenAIDistillTarget -Candidate $c -Memories @($script:GenAIMemory) -CollisionTarget $o
        Save-GenAIMemory -Memory @{ Name = $r.Name; Type = $r.Type; ... } -Scope $r.Scope
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Candidate,
        [AllowEmptyCollection()][object[]]$Memories = @(),
        [int]$Threshold = 12,
        [AllowNull()][object]$CollisionTarget = $null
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

    $result = @{ Disposition = 'new'; Target = $null; Score = $score; Reason = 'none'; Name = $candName; Type = $candType; Scope = $candScope }
    if ($null -ne $best -and $bestScore -ge $Threshold) {
        $bh = & $toHashtable $best
        if (([string]$bh.Source).Trim() -ieq 'distilled') {
            $co = & $coordsOf $bh
            $result = @{ Disposition = 'update'; Target = $best; Score = $score; Reason = 'score'; Name = $co.Name; Type = $co.Type; Scope = $co.Scope }
        } else {
            # 'human', or absent/unknown - treat as human and refuse to touch it. Returned right here:
            # the governance gate is one-way, so no later check may promote this back into a write.
            return @{ Disposition = 'discard'; Target = $best; Score = $score; Reason = 'score'; Name = $candName; Type = $candType; Scope = $candScope }
        }
    }

    # 2. Whatever occupies the file $result's coordinates resolve to wins, because that is the file
    #    the write opens. See .DESCRIPTION: this is the only check that can see the legacy-name
    #    fallback, and it is handed in as data so this function stays pure.
    if ($null -ne $CollisionTarget) {
        $ch = & $toHashtable $CollisionTarget
        if (([string]$ch.Source).Trim() -ine 'distilled') {
            # The coordinates are kept as-is: the audit should name the file that was REFUSED.
            return @{ Disposition = 'discard'; Target = $CollisionTarget; Score = $score; Reason = 'collision'
                      Name = $result.Name; Type = $result.Type; Scope = $result.Scope }
        }
        # A distilled occupant IS what an accepted write would replace, so it becomes the target -
        # including when the score check already chose one, so the 'replaces:' line shows the body
        # actually on disk at the write path rather than a same-named record read from elsewhere.
        $result.Disposition = 'update'
        $result.Target = $CollisionTarget
        if ($result.Reason -eq 'none') { $result.Reason = 'collision' }
    }

    # 3. A human record already CLAIMING the write name, wherever its own file happens to be. Check 2
    #    looks at one file and so cannot see this; see .DESCRIPTION check 3 for why two facts under one
    #    name matters even though nothing is overwritten. DISCARD-ONLY: the sole outcome is a veto, so
    #    the coordinates above are never rewritten here and no write can originate from this block.
    if (-not [string]::IsNullOrWhiteSpace([string]$result.Name)) {
        # Sanitized on BOTH sides, matching check 2's namespace: the stored 'name:' is not necessarily
        # its own slug, and the slug is what two records would collide on. Case-INsensitive for the
        # same reason as elsewhere - the store's filesystems (Windows/IL5, macOS) treat
        # 'Coffee-Preference.md' and 'coffee-preference.md' as one file.
        $writeSafe = ConvertTo-GenAISessionSafeName -Name ([string]$result.Name)
        foreach ($m in @($Memories)) {
            if (-not $m) { continue }
            $h = & $toHashtable $m
            # Skipped at all - not merely first - so this check can never veto a legitimate update of
            # a distilled fact. The skip's presence is load-bearing; its position among these two
            # independent filters is not (swapping them changes nothing).
            if (([string]$h.Source).Trim() -ieq 'distilled') { continue }
            if ((ConvertTo-GenAISessionSafeName -Name ([string]$h.Name)) -ine $writeSafe) { continue }
            if ((& $scopeOf $h) -ne $result.Scope) { continue }
            return @{ Disposition = 'discard'; Target = $m; Score = $score; Reason = 'stored-name'
                      Name = $result.Name; Type = $result.Type; Scope = $result.Scope }
        }
    }

    return $result
}
