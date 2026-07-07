# Private/Format-GenAIFooter.ps1
function Format-GenAIFooter {
    <# .SYNOPSIS The footer strip under the input box: ' session . provider:model . git . task d/t'.
       .DESCRIPTION Pure. Segments included only when present: session; model (prefixed
       '<provider>:' when Provider is non-empty and not 'stark'); the git span; 'task d/t' when
       TaskTotal > 0. Joined with middle dots, one-space left pad, ellipsis-fit to Width.
       .NOTES PowerShell 7.6+. Private (not exported). Pure. #>
    [CmdletBinding()]
    param([string]$Session = '', [string]$Model = '', [string]$Provider = '', [string]$GitSpan = '',
          [int]$TaskDone = 0, [int]$TaskTotal = 0, [Parameter(Mandatory = $true)][int]$Width)
    $mid = [char]0x00B7
    $segs = [System.Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrWhiteSpace($Session)) { $segs.Add($Session) }
    $modelSeg = $Model
    if (-not [string]::IsNullOrWhiteSpace($Provider) -and $Provider -ne 'stark' -and -not [string]::IsNullOrWhiteSpace($Model)) { $modelSeg = $Provider + ':' + $Model }
    if (-not [string]::IsNullOrWhiteSpace($modelSeg)) { $segs.Add($modelSeg) }
    if (-not [string]::IsNullOrWhiteSpace($GitSpan)) { $segs.Add($GitSpan) }
    if ($TaskTotal -gt 0) { $segs.Add('task ' + $TaskDone + '/' + $TaskTotal) }
    $line = ' ' + ($segs -join (' ' + $mid + ' '))
    if ($line.Length -gt $Width) { $line = $line.Substring(0, [Math]::Max(0, $Width - 1)) + [char]0x2026 }
    return $line
}
