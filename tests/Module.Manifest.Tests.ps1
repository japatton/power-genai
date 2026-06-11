Describe 'Module manifest floor' {
    It 'requires PowerShell 7.6 (Core) and is version 2.0.0' {
        $psd1 = Resolve-Path (Join-Path $PSScriptRoot '..\PowerGenAI.psd1')
        $m = Import-PowerShellDataFile $psd1
        $m.PowerShellVersion | Should -Be '7.6'
        $m.ModuleVersion | Should -Be '2.0.0'
        $m.CompatiblePSEditions | Should -Contain 'Core'
    }
}
