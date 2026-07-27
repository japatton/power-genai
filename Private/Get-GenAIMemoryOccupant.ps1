function Get-GenAIMemoryOccupant {
    <#
    .SYNOPSIS
        Reads the fact that already occupies the file a memory of this name and scope would be
        written to; $null when that file does not exist.
    .DESCRIPTION
        The IO half of the stored-vs-derived name fix. Resolves the write path through
        Resolve-GenAIMemoryFilePath - the SAME call Save-GenAIMemory makes, legacy-ASCII fallback
        included - and parses whatever is there, so a caller can decide whether writing is allowed
        while looking at the actual file at stake rather than at a name comparison that may resolve
        elsewhere.

        This is what lets Resolve-GenAIDistillTarget stay pure: the filesystem knowledge lives here,
        where IO already lives, and is handed to the resolver as DATA (-CollisionTarget).

        A PRESENT BUT UNPARSEABLE file returns a synthetic record marked `Source = 'human'` and
        `Unreadable = $true` rather than $null. Get-GenAIMemoryList skips malformed files, so without
        this an unreadable file would look vacant and be overwritten - and "I cannot tell what is in
        this file" is not a licence to destroy it. Treating it as human-authored is the same safer
        default Resolve-GenAIDistillTarget applies to a record with no Source at all: mislabelling a
        human fact as distilled is the error that loses data.

        Returns a hashtable (never an array), carrying the parsed record plus Scope and Path.
    .PARAMETER Name
        The memory name whose write path to inspect (the derived/candidate name, not a stored one).
    .PARAMETER Scope
        'global' or 'workspace'. Scope-qualified deliberately: separate directories mean a workspace
        write cannot clobber a global file, so a same-named fact in the other scope is not a collision.
    .PARAMETER WorkingDir
        The workspace's working directory (workspace scope only).
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .EXAMPLE
        $occupant = Get-GenAIMemoryOccupant -Name $c.Name -Scope 'workspace' -WorkingDir $wd
    .NOTES
        PowerShell 7.6+. Private (not exported). Reads one file from the memory store; writes nothing.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Name,
        [Parameter(Mandatory = $true)][ValidateSet('global', 'workspace')][string]$Scope,
        [string]$WorkingDir,
        [string]$Root
    )

    $path = Resolve-GenAIMemoryFilePath -Name $Name -Scope $Scope -WorkingDir $WorkingDir -Root $Root
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }

    $m = Import-GenAIMemory -Path $path
    if ($null -eq $m) {
        # Occupied by something this module cannot parse - guard it as human-authored (see .DESCRIPTION).
        return @{
            Name = [IO.Path]::GetFileNameWithoutExtension($path)
            Description = ''; Type = ''; Triggers = @(); Body = ''
            Source = 'human'; Created = ''; Updated = ''
            Scope = $Scope; Path = $path; Unreadable = $true
        }
    }
    $m['Scope'] = $Scope
    return $m
}
