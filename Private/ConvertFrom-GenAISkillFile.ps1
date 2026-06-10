function ConvertFrom-GenAISkillFile {
    <#
    .SYNOPSIS
        Parses a SKILL.md skill definition (YAML-ish frontmatter + markdown body) into a hashtable.
    .DESCRIPTION
        Pure helper (no I/O). A skill file mirrors the Claude Code SKILL.md shape: a frontmatter block
        fenced by '---' lines holding 'name', 'description', and an optional 'context', followed by the
        instruction body. Returns @{ Name; Description; Context; Body; IsValid; Error }. PS 5.1 has no
        YAML parser, but the frontmatter is simple key:value lines, so a light line parser suffices.
    .PARAMETER Content
        The full text of a SKILL.md file.
    .EXAMPLE
        $skill = ConvertFrom-GenAISkillFile -Content (Get-Content .\Skills\readme\SKILL.md -Raw)
    .NOTES
        Windows PowerShell 5.1. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Content)

    $result = @{ Name = ''; Description = ''; Context = 'none'; Body = ''; IsValid = $false; Error = '' }

    $lines = ($Content -replace "`r`n", "`n") -split "`n"

    # Locate the frontmatter: the first two lines that are exactly '---'.
    $start = -1; $end = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -eq '---') {
            if ($start -lt 0) { $start = $i }
            elseif ($end -lt 0) { $end = $i; break }
        }
    }
    if ($start -lt 0 -or $end -lt 0) {
        $result.Error = 'Missing or unterminated YAML frontmatter (a "---" fenced block).'
        return $result
    }

    $fm = @()
    if ($end -gt ($start + 1)) { $fm = $lines[($start + 1)..($end - 1)] }
    foreach ($l in $fm) {
        if ($l -match '^\s*([A-Za-z][A-Za-z0-9_-]*)\s*:\s*(.*)$') {
            $key = $Matches[1].ToLower()
            $val = $Matches[2].Trim().Trim('"').Trim("'")
            switch ($key) {
                'name'        { $result.Name = $val }
                'description' { $result.Description = $val }
                'context'     { if (-not [string]::IsNullOrWhiteSpace($val)) { $result.Context = $val } }
            }
        }
    }

    $bodyLines = @()
    if (($end + 1) -le ($lines.Count - 1)) { $bodyLines = $lines[($end + 1)..($lines.Count - 1)] }
    $result.Body = ($bodyLines -join "`n").Trim()

    if ([string]::IsNullOrWhiteSpace($result.Name)) { $result.Error = 'Frontmatter is missing the required "name" field.'; return $result }
    if ([string]::IsNullOrWhiteSpace($result.Body)) { $result.Error = 'Skill body (instructions) is empty.'; return $result }

    $result.IsValid = $true
    return $result
}
