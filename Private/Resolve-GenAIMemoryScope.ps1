function Resolve-GenAIMemoryScope {
    <#
    .SYNOPSIS
        Decides whether a memory belongs in the global or the workspace scope.
    .DESCRIPTION
        Type-driven default (the maintainer's decision, 2026-07-25): facts about the human follow
        them between projects, facts about a repo do not leak out of it. So 'user' and 'feedback'
        resolve to 'global'; 'project', 'reference', and anything unrecognized resolve to
        'workspace'. An explicit -Override of 'global' or 'workspace' always wins; any other
        override value is ignored.
    .PARAMETER Type
        The memory's type: user | project | feedback | reference.
    .PARAMETER Override
        An explicit scope from the user (e.g. --global), or empty.
    .EXAMPLE
        Resolve-GenAIMemoryScope -Type 'feedback'      # -> global
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [string]$Type = 'project',
        [string]$Override
    )

    $ov = ([string]$Override).Trim().ToLower()
    if ($ov -eq 'global' -or $ov -eq 'workspace') { return $ov }

    switch (([string]$Type).Trim().ToLower()) {
        'user'     { return 'global' }
        'feedback' { return 'global' }
        default    { return 'workspace' }
    }
}
