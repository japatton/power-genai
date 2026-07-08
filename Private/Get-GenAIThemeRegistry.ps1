# Private/Get-GenAIThemeRegistry.ps1
function Get-GenAIThemeRegistry {
    <#
    .SYNOPSIS
        The built-in theme definitions (role -> RGB), default first.
    .DESCRIPTION
        Pure. 'default' defines every role with canonical RGBs that reproduce today's colors exactly.
        Other built-ins override a subset; missing roles inherit 'default' (see Resolve-GenAITheme).
    .EXAMPLE
        (Get-GenAIThemeRegistry)['nord']
    .NOTES
        PowerShell 7.6+. Private (not exported). Pure.
    #>
    [CmdletBinding()]
    param()
    $default = @{
        Name = 'default'; Description = "PowerGenAI's standard palette"
        Roles = @{
            'text' = @(192,192,192); 'heading' = @(255,255,0); 'code' = @(0,255,255)
            'fence' = @(128,128,128); 'bold' = @(255,255,255); 'glyph-ok' = @(0,255,0)
            'glyph-warn' = @(255,255,0); 'glyph-err' = @(255,0,0); 'table-border' = @(128,128,128)
            'table-header' = @(255,255,255); 'header-title' = @(0,255,255); 'header-meta' = @(128,128,128)
            'separator' = @(128,128,128); 'status' = @(128,128,128); 'input' = @(255,255,255)
            'user-echo' = @(128,128,128); 'notice-info' = @(0,255,255); 'notice-warn' = @(255,255,0)
            'notice-error' = @(255,0,0); 'notice-dim' = @(128,128,128)
            'emphasis' = @(198,160,246); 'link' = @(96,165,250)
            'gradient-from' = @(59,194,212); 'gradient-to' = @(212,59,180)
            'panel-bg' = @(14,59,59)
        }
    }
    $mono = @{
        Name = 'mono'; Description = 'Grayscale only'
        Roles = @{
            'text' = @(192,192,192); 'heading' = @(255,255,255); 'code' = @(192,192,192)
            'fence' = @(128,128,128); 'bold' = @(255,255,255); 'glyph-ok' = @(255,255,255)
            'glyph-warn' = @(192,192,192); 'glyph-err' = @(255,255,255); 'table-border' = @(128,128,128)
            'table-header' = @(255,255,255); 'header-title' = @(255,255,255); 'header-meta' = @(128,128,128)
            'separator' = @(128,128,128); 'status' = @(128,128,128); 'input' = @(255,255,255)
            'user-echo' = @(128,128,128); 'notice-info' = @(192,192,192); 'notice-warn' = @(192,192,192)
            'notice-error' = @(255,255,255); 'notice-dim' = @(128,128,128)
            'panel-bg' = @(0,0,0)
        }
    }
    $hc = @{
        Name = 'high-contrast'; Description = 'Maximum-contrast bright palette'
        Roles = @{
            'text' = @(255,255,255); 'heading' = @(255,255,0); 'code' = @(0,255,255)
            'bold' = @(255,255,255); 'glyph-ok' = @(0,255,0); 'glyph-warn' = @(255,255,0)
            'glyph-err' = @(255,0,0); 'table-border' = @(192,192,192); 'table-header' = @(255,255,0)
            'header-title' = @(0,255,255); 'header-meta' = @(192,192,192); 'separator' = @(192,192,192)
            'status' = @(192,192,192); 'input' = @(255,255,255); 'user-echo' = @(192,192,192)
            'notice-info' = @(0,255,255); 'notice-warn' = @(255,255,0); 'notice-error' = @(255,0,0)
            'notice-dim' = @(192,192,192)
            'panel-bg' = @(0,0,0)
        }
    }
    $nord = @{
        Name = 'nord'; Description = 'Nord (arctic) palette'
        Roles = @{
            'text' = @(216,222,233); 'heading' = @(136,192,208); 'code' = @(163,190,140)
            'fence' = @(76,86,106); 'bold' = @(236,239,244); 'glyph-ok' = @(163,190,140)
            'glyph-warn' = @(235,203,139); 'glyph-err' = @(191,97,106); 'table-border' = @(76,86,106)
            'table-header' = @(136,192,208); 'header-title' = @(136,192,208); 'header-meta' = @(97,110,136)
            'separator' = @(76,86,106); 'status' = @(97,110,136); 'input' = @(236,239,244)
            'user-echo' = @(97,110,136); 'notice-info' = @(136,192,208); 'notice-warn' = @(235,203,139)
            'notice-error' = @(191,97,106); 'notice-dim' = @(97,110,136)
        }
    }
    $sol = @{
        Name = 'solarized-dark'; Description = 'Solarized Dark palette'
        Roles = @{
            'text' = @(131,148,150); 'heading' = @(181,137,0); 'code' = @(42,161,152)
            'fence' = @(88,110,117); 'bold' = @(147,161,161); 'glyph-ok' = @(133,153,0)
            'glyph-warn' = @(181,137,0); 'glyph-err' = @(220,50,47); 'table-border' = @(88,110,117)
            'table-header' = @(38,139,210); 'header-title' = @(38,139,210); 'header-meta' = @(88,110,117)
            'separator' = @(88,110,117); 'status' = @(88,110,117); 'input' = @(147,161,161)
            'user-echo' = @(88,110,117); 'notice-info' = @(38,139,210); 'notice-warn' = @(181,137,0)
            'notice-error' = @(220,50,47); 'notice-dim' = @(88,110,117)
        }
    }
    @{ 'default' = $default; 'mono' = $mono; 'high-contrast' = $hc; 'nord' = $nord; 'solarized-dark' = $sol }
}
