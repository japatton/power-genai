function Copy-GenAIScreenToClipboard {
    <#
    .SYNOPSIS
        Captures the primary monitor and puts the image on the clipboard (CI-untested GUI glue).
    .DESCRIPTION
        [System.Windows.Forms.Clipboard]::SetImage requires an STA thread; pwsh runs MTA, so the
        SetImage call runs in a short-lived STA runspace. Throws on failure; the /screenshot
        orchestrator catches and reports. Intentionally untested, like Convert-PDFtoMD.
    .NOTES
        PowerShell 7.6+ on Windows.
    #>
    [CmdletBinding()]
    param()

    Add-Type -AssemblyName System.Drawing
    Add-Type -AssemblyName System.Windows.Forms

    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = [System.Drawing.Bitmap]::new($bounds.Width, $bounds.Height)
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $g.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
        } finally {
            $g.Dispose()
        }

        $rs = [runspacefactory]::CreateRunspace()
        $rs.ApartmentState = 'STA'
        $rs.ThreadOptions = 'ReuseThread'
        $rs.Open()
        try {
            $ps = [powershell]::Create()
            try {
                $ps.Runspace = $rs
                [void]$ps.AddScript({
                    param($Image)
                    Add-Type -AssemblyName System.Windows.Forms
                    [System.Windows.Forms.Clipboard]::SetImage($Image)
                }).AddArgument($bmp)
                $ps.Invoke()
                if ($ps.HadErrors) { throw $ps.Streams.Error[0].Exception }
            } finally {
                $ps.Dispose()
            }
        } finally {
            $rs.Close()
        }
    } finally {
        $bmp.Dispose()
    }
}
