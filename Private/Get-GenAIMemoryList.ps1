function Get-GenAIMemoryList {
    <#
    .SYNOPSIS
        Enumerates every valid memory in the global scope plus one workspace scope.
    .DESCRIPTION
        Reads <root>\global\*.md and <root>\workspaces\<safe(WorkingDir)>\*.md, parsing each via
        Import-GenAIMemory and tagging it with a Scope key. Malformed files are skipped so one bad
        hand-edit cannot break the listing or the per-turn index. Sorted by Name. Emits its records
        normally, so callers MUST wrap the call in @() to get a reliable array - deliberately NOT the
        leading-comma idiom, which would return one wrapped object and make every @() call site
        report a count of 1.
    .PARAMETER WorkingDir
        The workspace whose scope to include alongside global.
    .PARAMETER Root
        Override for the Memory base dir (tests pass a TestDrive path).
    .EXAMPLE
        $all = @(Get-GenAIMemoryList -WorkingDir $script:genAISessionWorkingDir)
    .NOTES
        PowerShell 7.6+. Private (not exported). Reads the memory store only.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [string]$WorkingDir,
        [string]$Root
    )

    $out = [System.Collections.Generic.List[object]]::new()
    $scopes = @(
        @{ Scope = 'global';    Dir = (Get-GenAIMemoryPath -Scope global -Root $Root) }
        @{ Scope = 'workspace'; Dir = (Get-GenAIMemoryPath -Scope workspace -WorkingDir $WorkingDir -Root $Root) }
    )
    foreach ($s in $scopes) {
        if (-not (Test-Path -LiteralPath $s.Dir)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $s.Dir -Filter '*.md' -File -ErrorAction SilentlyContinue)) {
            $m = Import-GenAIMemory -Path $f.FullName
            if ($null -eq $m) { continue }
            $m['Scope'] = $s.Scope
            $out.Add($m)
        }
    }
    return @($out | Sort-Object { [string]$_.Name })
}
