function Add-GenAIGitFile {
    <# .SYNOPSIS Stage working file(s): write a loose blob and upsert the index entry (mode 100644). #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string[]]$Path)
    $byPath = [ordered]@{}
    foreach ($existing in (Read-GenAIGitIndex -RepoPath $RepoPath)) { $byPath[$existing.Path] = $existing }
    foreach ($rel in $Path) {
        $full = Join-Path $RepoPath $rel
        $bytes = [System.IO.File]::ReadAllBytes($full)
        $id = Write-GenAIGitObject -RepoPath $RepoPath -Type 'blob' -Content $bytes
        $key = ($rel -replace '\\', '/')
        $byPath[$key] = [pscustomobject]@{ Path = $key; Mode = '100644'; Id = $id; Size = $bytes.Length }
    }
    Write-GenAIGitIndex -RepoPath $RepoPath -Entries @($byPath.Values)
}

function Remove-GenAIGitFile {
    <#
    .SYNOPSIS
        Unstage path(s): drop their entries from the index.
    .DESCRIPTION
        The counterpart to Add-GenAIGitFile, which cannot help here: it reads the working file to
        hash it, so it throws on a path that has just been deleted. Recording a deletion needs the
        index entry dropped instead, and nothing else in the engine could do that.

        Idempotent - a path that is not staged is silently ignored, so callers do not have to
        distinguish "never tracked" from "already removed". Paths are repo-relative; backslashes are
        normalised to the forward-slash form the index stores.
    .PARAMETER RepoPath
        Repository working-tree root.
    .PARAMETER Path
        Repo-relative path(s) to unstage.
    .EXAMPLE
        Remove-GenAIGitFile -RepoPath $repo -Path @('global/old-fact.md')
    .NOTES
        PowerShell 7.6+. Private (not exported).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Index bookkeeping mirroring Add-GenAIGitFile.')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string[]]$Path
    )
    $drop = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($p in $Path) { [void]$drop.Add(($p -replace '\\', '/')) }
    $kept = @(Read-GenAIGitIndex -RepoPath $RepoPath | Where-Object { -not $drop.Contains($_.Path) })
    Write-GenAIGitIndex -RepoPath $RepoPath -Entries $kept
}
