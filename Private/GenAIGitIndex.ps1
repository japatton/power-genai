function Read-GenAIGitIndex {
    <# .SYNOPSIS Parse the git index (DIRC v2/v3) into @{ Path; Mode; Id; Size; Stage } entries. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$RepoPath)
    $file = Join-Path $RepoPath '.git\index'
    if (-not (Test-Path -LiteralPath $file)) { return @() }
    $b = [System.IO.File]::ReadAllBytes($file)
    if (-not ($b[0] -eq 0x44 -and $b[1] -eq 0x49 -and $b[2] -eq 0x52 -and $b[3] -eq 0x43)) {
        throw "Not a git index (missing DIRC signature): $file"
    }
    $version = Read-GenAIGitUInt32BE -Bytes $b -Offset 4
    if ($version -ne 2 -and $version -ne 3) { throw "Unsupported index version $version (only v2/v3)." }
    $count = Read-GenAIGitUInt32BE -Bytes $b -Offset 8
    $p = 12
    $entries = [System.Collections.Generic.List[object]]::new()
    for ($e = 0; $e -lt $count; $e++) {
        $start = $p
        $mode = Read-GenAIGitUInt32BE -Bytes $b -Offset ($p + 24)
        $size = Read-GenAIGitUInt32BE -Bytes $b -Offset ($p + 36)
        $id = ([System.BitConverter]::ToString($b, $p + 40, 20) -replace '-', '').ToLowerInvariant()
        $flags = ([int]$b[$p + 60] -shl 8) -bor [int]$b[$p + 61]
        $stage = ($flags -shr 12) -band 3
        $pathStart = $p + 62
        if ($version -ge 3 -and ($flags -band 0x4000)) { $pathStart += 2 }   # extended flags (v3)
        $nul = $pathStart
        while ($nul -lt $b.Length -and $b[$nul] -ne 0) { $nul++ }
        $path = [System.Text.Encoding]::UTF8.GetString($b, $pathStart, $nul - $pathStart)
        $contentLen = $nul - $start
        $p = $start + $contentLen + (8 - ($contentLen % 8))   # 8-byte align (>=1 NUL pad)
        $entries.Add([pscustomobject]@{
            Path = $path; Mode = [System.Convert]::ToString($mode, 8); Id = $id; Size = [int]$size; Stage = $stage
        })
    }
    return $entries.ToArray()
}
