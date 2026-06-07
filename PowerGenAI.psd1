#
# PowerGenAI module manifest.
# Modular Windows PowerShell 5.1 CLI for the DoD genai.mil OpenAI-compatible gateway.
# Import with:  Import-Module PowerGenAI   then run:  Start-GenAIChat
# See README.md for full documentation.
#
@{
    RootModule = 'PowerGenAI.psm1'
    ModuleVersion = '1.1.0'
    GUID = '31feb4ed-c628-4ded-8930-0698ce05305f'
    Author = 'GenAI Enterprise (genai.mil optimized)'
    Description = 'Modular PowerShell 5.1 CLI for GenAI.mil'
    PowerShellVersion = '5.1'
    # '*' = don't filter here; PowerGenAI.psm1's `Export-ModuleMember -Function $public.BaseName`
    # is the single source of truth, so every Public/*.ps1 (including features added later) is
    # exported without having to maintain a duplicate list in two places.
    FunctionsToExport = '*'
}
