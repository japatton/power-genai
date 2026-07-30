function Test-GenAIApplyPowerShell {
    <# .SYNOPSIS AST-parse a .ps1/.psm1/.psd1 change for syntax errors; non-PS files always pass. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path, [AllowEmptyString()][string]$Content = '')
    $ext = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
    if ($ext -notin '.ps1', '.psm1', '.psd1') { return @{ Ok = $true; Errors = @(); Warnings = @() } }
    $tokens = $null; $perrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($Content, [ref]$tokens, [ref]$perrors)
    if ($perrors -and $perrors.Count -gt 0) {
        return @{ Ok = $false; Errors = @($perrors | ForEach-Object { [string]$_.Message }); Warnings = @() }
    }
    # Parsing clean is not the same as being right. These traps all parse, so this gate would
    # otherwise wave through a script that hangs, exits with the wrong code, or silently loses a
    # column. Warnings only - the write stays human-gated and the reviewer decides.
    return @{ Ok = $true; Errors = @(); Warnings = @(Get-GenAIPowerShellTrap -Source $Content) }
}
