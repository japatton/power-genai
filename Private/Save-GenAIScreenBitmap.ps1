function Save-GenAIScreenBitmap {
    <#
    .SYNOPSIS
        Captures the primary monitor to a PNG file (CI-untested GUI glue for /screenshot).
    .DESCRIPTION
        Uses System.Drawing + System.Windows.Forms (Windows). Throws on failure; the /screenshot
        orchestrator catches and reports. Intentionally untested, like Convert-PDFtoMD.
    .PARAMETER Path
        Destination PNG path. The caller ensures the parent directory exists.
    .NOTES
        PowerShell 7.6+ on Windows.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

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
        $bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $bmp.Dispose()
    }
}
