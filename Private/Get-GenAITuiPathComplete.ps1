function Get-GenAITuiPathComplete {
    <#
    .SYNOPSIS
        Computes the @-file autocomplete popup from the @path token at the cursor (filesystem-backed).
    .DESCRIPTION
        The @-mention sibling of Get-GenAITuiAutocomplete. When the text immediately before the cursor
        is an `@<partial-path>` token (at line start or after whitespace), it lists matching files and
        directories under BaseDir and returns the popup descriptor in the SAME shape the slash-command
        matcher uses, plus Kind='path' and TokenStart (the buffer index of the '@'). Each candidate
        carries an Insert string - the exact replacement text for the token span (a trailing '/' for
        directories so completion can drill in, a trailing space for files). Directories sort first.

        This is the one autocomplete path that touches the filesystem (Get-ChildItem under BaseDir);
        it is kept separate from the pure slash-command matcher for that reason. Returns a hidden
        descriptor when there is no @token, the directory does not exist, or nothing matches.
    .PARAMETER Buffer
        The current input line buffer.
    .PARAMETER Cursor
        The 0-based cursor position; the @token must end here.
    .PARAMETER BaseDir
        The directory @paths are resolved against (the session's working directory).
    .PARAMETER Max
        Maximum candidates to return (default 20).
    .EXAMPLE
        Get-GenAITuiPathComplete -Buffer 'see @Pub' -Cursor 8 -BaseDir (Get-Location).Path
    .NOTES
        PowerShell 7.6+. Private (not exported). Filesystem-backed (impure); test against a TestDrive.
    #>
    [CmdletBinding()]
    param(
        [string]$Buffer = '',
        [int]$Cursor = 0,
        [string]$BaseDir = '',
        [int]$Max = 20
    )

    $hidden = @{ Visible = $false; Candidates = @(); Selected = 0; Kind = 'path'; TokenStart = -1 }
    if ([string]::IsNullOrEmpty($BaseDir)) { return $hidden }

    $cur = [Math]::Max(0, [Math]::Min([int]$Cursor, $Buffer.Length))
    $head = $Buffer.Substring(0, $cur)
    $m = [regex]::Match($head, '(?:^|\s)@(\S*)$')
    if (-not $m.Success) { return $hidden }

    $partial = $m.Groups[1].Value -replace '\\', '/'
    $tokenStart = $cur - $m.Groups[1].Value.Length - 1   # index of the '@'

    # Split the partial into a directory part and a leaf prefix.
    if ($partial.EndsWith('/')) {
        $dirRel = $partial.TrimEnd('/')
        $leaf = ''
    }
    else {
        $slash = $partial.LastIndexOf('/')
        if ($slash -lt 0) { $dirRel = ''; $leaf = $partial }
        else { $dirRel = $partial.Substring(0, $slash); $leaf = $partial.Substring($slash + 1) }
    }

    $scanDir = if ([string]::IsNullOrEmpty($dirRel)) { $BaseDir } else { Join-Path $BaseDir $dirRel }
    if (-not (Test-Path -LiteralPath $scanDir -PathType Container)) { return $hidden }

    $entries = @(Get-ChildItem -LiteralPath $scanDir -ErrorAction SilentlyContinue |
        Where-Object { $_.Name.StartsWith($leaf, [System.StringComparison]::OrdinalIgnoreCase) } |
        Sort-Object @{ Expression = { -not $_.PSIsContainer } }, Name |
        Select-Object -First $Max)

    if ($entries.Count -eq 0) { return $hidden }

    $candidates = @($entries | ForEach-Object {
        $rel = if ([string]::IsNullOrEmpty($dirRel)) { $_.Name } else { $dirRel + '/' + $_.Name }
        if ($_.PSIsContainer) {
            @{ Name = $_.Name + '/'; Description = 'dir';  Type = 'File'; Insert = '@' + $rel + '/' }
        } else {
            @{ Name = $_.Name;       Description = 'file'; Type = 'File'; Insert = '@' + $rel + ' ' }
        }
    })

    return @{ Visible = $true; Candidates = $candidates; Selected = 0; Kind = 'path'; TokenStart = $tokenStart }
}
