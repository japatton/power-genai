#
# PowerGenAI module manifest.
# Modular PowerShell 7.6+ CLI for the DoD genai.mil OpenAI-compatible gateway.
# Import with:  Import-Module PowerGenAI   then run:  Start-GenAIChat
# See README.md for full documentation.
#
@{
    RootModule = 'PowerGenAI.psm1'
    ModuleVersion = '2.0.0'
    GUID = '31feb4ed-c628-4ded-8930-0698ce05305f'
    Author = 'GenAI Enterprise (genai.mil optimized)'
    Description = 'Modular PowerShell 7.6+ CLI for GenAI.mil'
    PowerShellVersion = '7.6'
    CompatiblePSEditions = @('Core')
    # '*' = don't filter here; PowerGenAI.psm1's `Export-ModuleMember -Function $public.BaseName`
    # is the single source of truth, so every Public/*.ps1 (including features added later) is
    # exported without having to maintain a duplicate list in two places.
    FunctionsToExport = '*'
}
