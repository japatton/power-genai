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
