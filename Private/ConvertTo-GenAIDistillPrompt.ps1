function ConvertTo-GenAIDistillPrompt {
    <#
    .SYNOPSIS
        Builds the fast-model prompt that extracts candidate memories from a conversation.
    .DESCRIPTION
        Pure helper (no I/O, no model call). Takes the last -MaxMessages messages, runs each through
        Protect-GenAISensitiveText so credentials in the transcript are redacted before leaving for
        the model, and asks for a JSON envelope of at most -MaxCandidates candidates.

        The prompt deliberately never mentions a 'source' field: provenance is forced to 'distilled'
        by the store layer, and inviting the model to express it would create a field a model could
        try to set to 'human'.

        Optionally embeds the existing memory index so the model can avoid re-proposing known facts -
        a cheap first-pass dedupe. The authoritative dedupe is Resolve-GenAIDistillTarget.
    .PARAMETER History
        Conversation messages, each with 'role' and 'content'.
    .PARAMETER Index
        The rendered memory index (Format-GenAIMemoryIndex output), or empty.
    .PARAMETER MaxMessages
        How many trailing messages to include (default 20).
    .PARAMETER MaxCandidates
        The cap stated to the model (default 5). Enforced again when parsing.
    .EXAMPLE
        ConvertTo-GenAIDistillPrompt -History $script:genAIChatHistory -Index $script:GenAIMemoryIndex
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [AllowEmptyCollection()][object[]]$History = @(),
        [AllowEmptyString()][string]$Index = '',
        [int]$MaxMessages = 20,
        [int]$MaxCandidates = 5
    )

    $sys = @(
        "You extract durable facts worth remembering from a conversation."
        "Return JSON only, no prose, shaped exactly: {""candidates"":[{""name"":"""",""description"":"""",""type"":"""",""body"":"""",""triggers"":[]}]}"
        "type must be exactly one of: user, project, feedback, reference."
        "  user      - a durable fact about the person (role, preferences)."
        "  project   - a fact about this codebase or repository."
        "  feedback  - guidance the person gave about how to work."
        "  reference - a pointer to an external URL or link."
        "name is a short kebab-case slug. description is one line. body is the fact in full."
        "triggers is a few lowercase keywords someone would use when this fact is relevant."
        "Return at most $MaxCandidates candidates, fewer is better."
        "Only include facts that will still matter in a later session. Skip anything transient,"
        "anything already listed as known, and anything you are not confident about."
        "If nothing qualifies, return {""candidates"":[]}."
    ) -join "`n"

    $lines = [System.Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrWhiteSpace($Index)) {
        $lines.Add("Already known (do not re-propose these):")
        $lines.Add((Protect-GenAISensitiveText -Text $Index))
        $lines.Add('')
    }
    $lines.Add("Conversation:")
    $recent = @($History)
    if ($recent.Count -gt $MaxMessages) { $recent = @($recent[($recent.Count - $MaxMessages)..($recent.Count - 1)]) }
    foreach ($m in $recent) {
        $role = [string]$m.role
        $text = Protect-GenAISensitiveText -Text ([string]$m.content)
        $lines.Add("[$role] $text")
    }

    return @(
        @{ role = 'system'; content = $sys }
        @{ role = 'user'; content = ($lines -join "`n") }
    )
}
