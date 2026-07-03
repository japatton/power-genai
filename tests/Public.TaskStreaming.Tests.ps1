BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}
Describe 'The /task family streams via Write-GenAIOutput (no raw Write-Host)' {
    It 'Public/Set-GenAITask.ps1 contains no Write-Host' {
        $f = Join-Path $PSScriptRoot '..\Public\Set-GenAITask.ps1'
        @(Select-String -Path $f -Pattern 'Write-Host' -SimpleMatch).Count | Should -Be 0
    }
    It 'Private/Invoke-GenAIApplyFromInstruction.ps1 contains no Write-Host' {
        $f = Join-Path $PSScriptRoot '..\Private\Invoke-GenAIApplyFromInstruction.ps1'
        @(Select-String -Path $f -Pattern 'Write-Host' -SimpleMatch).Count | Should -Be 0
    }
}
