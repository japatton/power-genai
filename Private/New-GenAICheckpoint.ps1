function New-GenAICheckpoint {
    <# .SYNOPSIS Snapshot the working dir + capture the conversation as a new checkpoint record. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SessionName,
        [Parameter(Mandatory)][string]$WorkingDir,
        [string]$Label = '',
        [object[]]$Messages = @(),
        [string]$Root
    )
    $cpDir = if ($Root) { Get-GenAICheckpointPath -SessionName $SessionName -Root $Root } else { Get-GenAICheckpointPath -SessionName $SessionName }
    $store = Join-Path $cpDir 'store'
    $files = @(Get-GenAIGitWorkingFile -RepoPath $WorkingDir)
    $fileCount = $files.Count
    $message = if ([string]::IsNullOrWhiteSpace($Label)) { 'checkpoint' } else { $Label }
    $commit = Save-GenAIWorkspaceSnapshot -WorkingDir $WorkingDir -StorePath $store -Message $message -Files $files
    return (Add-GenAICheckpointRecord -CheckpointDir $cpDir -Label $Label -Commit $commit -FileCount $fileCount -Messages $Messages -Now ((Get-Date).ToString('o')))
}
