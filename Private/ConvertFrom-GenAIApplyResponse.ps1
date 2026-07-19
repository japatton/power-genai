function ConvertFrom-GenAIApplyResponse {
    <# .SYNOPSIS Parse a model JSON change-set into @{ Path; Content } file changes (path-safe). #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Text)
    $t = $Text.Trim()
    if ($t -match '(?s)^```[a-zA-Z]*\s*(.*?)\s*```$') { $t = $Matches[1].Trim() }
    try { $obj = $t | ConvertFrom-Json } catch { throw "Apply response is not valid JSON: $($_.Exception.Message)" }
    if (-not $obj.files) { throw "Apply response is missing a 'files' array." }
    $result = [System.Collections.Generic.List[object]]::new()
    foreach ($f in @($obj.files)) {
        $path = [string]$f.path
        if ([string]::IsNullOrWhiteSpace($path)) { throw "Apply response has a file with no path." }
        $norm = ($path -replace '\\', '/').Trim()
        if ([System.IO.Path]::IsPathRooted($norm) -or $norm -match '^[A-Za-z]:' -or (@($norm -split '/') -contains '..')) {
            throw "Unsafe path in apply response: '$path'."
        }
        $result.Add([pscustomobject]@{ Path = $norm; Content = [string]$f.content })
    }
    if ($result.Count -eq 0) { throw "Apply response has no files." }
    return $result.ToArray()
}
