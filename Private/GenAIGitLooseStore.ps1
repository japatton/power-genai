function Write-GenAIGitObject {
    <# .SYNOPSIS Write a loose, zlib-compressed git object; returns its id (idempotent). #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$Type,
        [byte[]]$Content = @()
    )
    $framed = Format-GenAIGitFramedObject -Type $Type -Content $Content
    $id = Get-GenAIGitObjectId -Type $Type -Content $Content
    $dir = Join-Path $RepoPath ".git\objects\$($id.Substring(0,2))"
    $file = Join-Path $dir $id.Substring(2)
    if (Test-Path -LiteralPath $file) { return $id }
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $ms = [System.IO.MemoryStream]::new()
    $z = [System.IO.Compression.ZLibStream]::new($ms, [System.IO.Compression.CompressionLevel]::Optimal, $true)
    try { $z.Write($framed, 0, $framed.Length) } finally { $z.Dispose() }
    $bytes = $ms.ToArray(); $ms.Dispose()
    [System.IO.File]::WriteAllBytes($file, $bytes)
    return $id
}

function Read-GenAIGitLooseObject {
    <# .SYNOPSIS Read a loose git object by id; returns @{ Type; Content } or $null if absent. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath, [Parameter(Mandatory)][string]$Id)
    $file = Join-Path $RepoPath ".git\objects\$($Id.Substring(0,2))\$($Id.Substring(2))"
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    $bytes = [System.IO.File]::ReadAllBytes($file)
    $in = [System.IO.MemoryStream]::new($bytes)
    $z = [System.IO.Compression.ZLibStream]::new($in, [System.IO.Compression.CompressionMode]::Decompress)
    $out = [System.IO.MemoryStream]::new()
    try { $z.CopyTo($out) } finally { $z.Dispose(); $in.Dispose() }
    $parsed = ConvertFrom-GenAIGitFramed -Raw $out.ToArray()
    $out.Dispose()
    return [pscustomobject]@{ Type = $parsed.Type; Content = $parsed.Content }
}
