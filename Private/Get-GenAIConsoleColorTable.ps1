function Get-GenAIConsoleColorTable {
    <#
    .SYNOPSIS
        The 16 ConsoleColors with their canonical RGB and 4-bit SGR code.
    .DESCRIPTION
        Pure reference table shared by the nearest-16 quantizer and the theme color-map builder.
        RGB values are the classic Windows console palette; SGR codes match the TUI's existing map.
        Built once and cached as immutable reference data (callers read only); the cache persists
        for the process (like the TUI logo/battery caches), so editing these values needs a restart.
    .EXAMPLE
        Get-GenAIConsoleColorTable
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure reference data.
    #>
    [CmdletBinding()]
    param()
    if ($null -eq $script:genAIConsoleColorTable) {
        $script:genAIConsoleColorTable = @(
            @{ Name = 'Black';       Rgb = @(0,0,0);       Sgr = 30 }
            @{ Name = 'DarkBlue';    Rgb = @(0,0,128);     Sgr = 34 }
            @{ Name = 'DarkGreen';   Rgb = @(0,128,0);     Sgr = 32 }
            @{ Name = 'DarkCyan';    Rgb = @(0,128,128);   Sgr = 36 }
            @{ Name = 'DarkRed';     Rgb = @(128,0,0);     Sgr = 31 }
            @{ Name = 'DarkMagenta'; Rgb = @(128,0,128);   Sgr = 35 }
            @{ Name = 'DarkYellow';  Rgb = @(128,128,0);   Sgr = 33 }
            @{ Name = 'Gray';        Rgb = @(192,192,192); Sgr = 37 }
            @{ Name = 'DarkGray';    Rgb = @(128,128,128); Sgr = 90 }
            @{ Name = 'Blue';        Rgb = @(0,0,255);     Sgr = 94 }
            @{ Name = 'Green';       Rgb = @(0,255,0);     Sgr = 92 }
            @{ Name = 'Cyan';        Rgb = @(0,255,255);   Sgr = 96 }
            @{ Name = 'Red';         Rgb = @(255,0,0);     Sgr = 91 }
            @{ Name = 'Magenta';     Rgb = @(255,0,255);   Sgr = 95 }
            @{ Name = 'Yellow';      Rgb = @(255,255,0);   Sgr = 93 }
            @{ Name = 'White';       Rgb = @(255,255,255); Sgr = 97 }
        )
    }
    return $script:genAIConsoleColorTable
}
