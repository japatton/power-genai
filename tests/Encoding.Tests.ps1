# Guards against the class of bug where a module script is saved UTF-8 *without* a BOM and
# contains non-ASCII characters: Windows PowerShell 5.1 then reads it as ANSI and mis-parses
# (e.g. an em-dash becomes a smart-quote that terminates a string), breaking module import.
# Any .ps1/.psm1 that contains non-ASCII bytes MUST start with a UTF-8 BOM.

Describe 'Source file encoding is Windows PowerShell 5.1 safe' {
    It 'every .ps1/.psm1 with non-ASCII bytes starts with a UTF-8 BOM' {
        $root  = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
        $files = @(Get-ChildItem -Path (Join-Path $root 'Public'), (Join-Path $root 'Private') -Filter *.ps1 -Recurse)
        $files += Get-Item (Join-Path $root 'PowerGenAI.psm1')

        $offenders = @()
        foreach ($f in $files) {
            $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
            $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
            $hasNonAscii = $false
            foreach ($b in $bytes) { if ($b -gt 127) { $hasNonAscii = $true; break } }
            if ($hasNonAscii -and -not $hasBom) { $offenders += $f.Name }
        }

        $offenders.Count | Should -Be 0 -Because "these files have non-ASCII bytes but no UTF-8 BOM, so PS 5.1 will mis-parse them: $($offenders -join ', ')"
    }
}
