function Get-GenAIBatteryStatus {
    <#
    .SYNOPSIS
        Reads the system's combined battery status from Windows.
    .DESCRIPTION
        Returns @{ Present; Percent; Charging }. Uses [System.Windows.Forms.SystemInformation]::PowerStatus,
        which reports the SAME combined, capacity-weighted figure Windows shows in the taskbar - so a
        machine with two batteries (e.g. a Surface Book 2 tablet + base) is aggregated by the OS, not by
        per-instance math. Percent = round(BatteryLifePercent * 100) clamped 0..100; Charging =
        PowerLineStatus is Online. No battery (NoSystemBattery) or any failure (assembly unavailable on
        non-Windows / Server Core) yields Present=$false; never throws.

        Intentionally NOT unit-tested: it only reads a .NET static (not cleanly mockable), like
        Invoke-LatencyTest. All display logic lives in the pure Format-GenAIBattery.
    .EXAMPLE
        $b = Get-GenAIBatteryStatus
    .NOTES
        PowerShell 7.6+. Private (not exported). Windows-only; degrades to Present=$false elsewhere.
    #>
    [CmdletBinding()]
    param()
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        $ps = [System.Windows.Forms.SystemInformation]::PowerStatus
        if ($ps.BatteryChargeStatus.HasFlag([System.Windows.Forms.BatteryChargeStatus]::NoSystemBattery)) {
            return @{ Present = $false; Percent = 0; Charging = $false }
        }
        $pct = [int][Math]::Round([double]$ps.BatteryLifePercent * 100)
        $pct = [Math]::Max(0, [Math]::Min(100, $pct))
        $charging = ($ps.PowerLineStatus -eq [System.Windows.Forms.PowerLineStatus]::Online)
        return @{ Present = $true; Percent = $pct; Charging = $charging }
    } catch {
        return @{ Present = $false; Percent = 0; Charging = $false }
    }
}
