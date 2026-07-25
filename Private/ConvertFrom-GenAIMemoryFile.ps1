function ConvertFrom-GenAIMemoryFile {
    <#
    .SYNOPSIS
        Parses a memory markdown file (YAML-ish frontmatter + fact body) into a hashtable.
    .DESCRIPTION
        Pure helper (no I/O), mirroring ConvertFrom-GenAISkillFile: the frontmatter is a '---'
        fenced block of simple key:value lines, so a light line parser suffices (no YAML module).
        Recognized keys: name (required), description, type, triggers (comma separated), source,
        created, updated. Type must be user|project|feedback|reference and source must be
        human|distilled - an unrecognized value is an error rather than a silent coercion, because
        provenance drives what the user is asked to trust. Returns
        @{ Name; Description; Type; Triggers; Source; Created; Updated; Body; IsValid; Error }
        and never throws.
    .PARAMETER Content
        The full text of a memory .md file.
    .EXAMPLE
        $m = ConvertFrom-GenAIMemoryFile -Content (Get-Content $p -Raw)
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure: same input -> same result.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Content)

    $result = @{
        Name = ''; Description = ''; Type = 'project'; Triggers = @(); Source = 'human'
        Created = ''; Updated = ''; Body = ''; IsValid = $false; Error = ''
    }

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
                'created'     { $result.Created = $val }
                'updated'     { $result.Updated = $val }
                'type'        { if (-not [string]::IsNullOrWhiteSpace($val)) { $result.Type = $val.ToLower() } }
                'source'      { if (-not [string]::IsNullOrWhiteSpace($val)) { $result.Source = $val.ToLower() } }
                'triggers'    {
                    $result.Triggers = @($val -split ',' |
                        ForEach-Object { $_.Trim().ToLower() } |
                        Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
                }
            }
        }
    }

    if ($end -lt ($lines.Count - 1)) {
        $result.Body = (($lines[($end + 1)..($lines.Count - 1)]) -join "`n").Trim()
    }

    if ([string]::IsNullOrWhiteSpace($result.Name)) {
        $result.Error = 'Frontmatter is missing a name.'
        return $result
    }
    if ($result.Type -notin @('user', 'project', 'feedback', 'reference')) {
        $result.Error = "Unknown type '$($result.Type)' (expected user|project|feedback|reference)."
        return $result
    }
    if ($result.Source -notin @('human', 'distilled')) {
        $result.Error = "Unknown source '$($result.Source)' (expected human|distilled)."
        return $result
    }

    $result.IsValid = $true
    return $result
}
