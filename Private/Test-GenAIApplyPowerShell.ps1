function Test-GenAIApplyPowerShell {
    <# .SYNOPSIS AST-parse a .ps1/.psm1/.psd1 change for syntax errors; non-PS files always pass. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path, [AllowEmptyString()][string]$Content = '')
    $ext = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
    if ($ext -notin '.ps1', '.psm1', '.psd1') { return @{ Ok = $true; Errors = @() } }
    $tokens = $null; $perrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($Content, [ref]$tokens, [ref]$perrors)
    if ($perrors -and $perrors.Count -gt 0) {
        return @{ Ok = $false; Errors = @($perrors | ForEach-Object { [string]$_.Message }) }
    }
    return @{ Ok = $true; Errors = @() }
}
