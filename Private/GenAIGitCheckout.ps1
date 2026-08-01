function Restore-GenAIGitTree {
    <# .SYNOPSIS Write a commit/tree's blobs into the working tree and rewrite the index to match. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Id)
    $obj = Get-GenAIGitObject -RepoPath $RepoPath -Id $Id
    $treeId = if ($obj.Type -eq 'commit') { (ConvertFrom-GenAIGitCommit -Content $obj.Content).Tree }
              elseif ($obj.Type -eq 'tree') { $Id }
              else { throw "Object $Id is a '$($obj.Type)'; expected commit or tree." }
    $entries = Expand-GenAIGitTree -RepoPath $RepoPath -TreeId $treeId
    $indexEntries = [System.Collections.Generic.List[object]]::new()
    foreach ($e in $entries) {
        $blob = Get-GenAIGitObject -RepoPath $RepoPath -Id $e.Id
        $abs = Join-Path $RepoPath (ConvertTo-GenAINativePath $e.Path)
        $dir = Split-Path -Path $abs -Parent
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [System.IO.File]::WriteAllBytes($abs, $blob.Content)
        $indexEntries.Add([pscustomobject]@{ Path = $e.Path; Mode = $e.Mode; Id = $e.Id; Size = $blob.Content.Length })
    }
    Write-GenAIGitIndex -RepoPath $RepoPath -Entries @($indexEntries)
}
