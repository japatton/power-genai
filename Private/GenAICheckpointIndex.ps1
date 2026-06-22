function Get-GenAICheckpointIndexPath {
    <# .SYNOPSIS Path to a checkpoint dir's index.json. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$CheckpointDir)
    return (Join-Path $CheckpointDir 'index.json')
}

function Get-GenAICheckpointList {
    <# .SYNOPSIS Read all checkpoint records (ascending Id); @() when no index exists. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$CheckpointDir)
    $file = Get-GenAICheckpointIndexPath -CheckpointDir $CheckpointDir
    if (-not (Test-Path -LiteralPath $file)) { return @() }
    try {
        $data = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
    } catch { return @() }
    return @($data | Sort-Object { [int]$_.Id })
}

function Add-GenAICheckpointRecord {
    <# .SYNOPSIS Append a checkpoint record (Id = max+1) to index.json; returns the record. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CheckpointDir,
        [string]$Label = '',
        [Parameter(Mandatory)][string]$Commit,
        [int]$FileCount = 0,
        [object[]]$Messages = @(),
        [Parameter(Mandatory)][string]$Now
    )
    if (-not (Test-Path -LiteralPath $CheckpointDir)) { New-Item -ItemType Directory -Path $CheckpointDir -Force | Out-Null }
    $list = @(Get-GenAICheckpointList -CheckpointDir $CheckpointDir)
    $nextId = 1
    if ($list.Count -gt 0) { $nextId = (($list | ForEach-Object { [int]$_.Id }) | Measure-Object -Maximum).Maximum + 1 }
    $record = [pscustomobject]@{
        Id = $nextId; Label = $Label; Created = $Now; Commit = $Commit; FileCount = $FileCount; Messages = @($Messages)
    }
    $all = @($list) + @($record)
    Set-Content -Path (Get-GenAICheckpointIndexPath -CheckpointDir $CheckpointDir) -Value ($all | ConvertTo-Json -Depth 12) -Encoding utf8
    return $record
}

function Get-GenAICheckpointRecord {
    <# .SYNOPSIS One checkpoint record by Id, or $null. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$CheckpointDir, [Parameter(Mandatory)][int]$Id)
    return (Get-GenAICheckpointList -CheckpointDir $CheckpointDir | Where-Object { [int]$_.Id -eq $Id } | Select-Object -First 1)
}

function Remove-GenAICheckpointRecord {
    <# .SYNOPSIS Remove a checkpoint record by Id; returns $true if one was removed. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$CheckpointDir, [Parameter(Mandatory)][int]$Id)
    $list = @(Get-GenAICheckpointList -CheckpointDir $CheckpointDir)
    $kept = @($list | Where-Object { [int]$_.Id -ne $Id })
    if ($kept.Count -eq $list.Count) { return $false }
    Set-Content -Path (Get-GenAICheckpointIndexPath -CheckpointDir $CheckpointDir) -Value ($kept | ConvertTo-Json -Depth 12) -Encoding utf8
    return $true
}
