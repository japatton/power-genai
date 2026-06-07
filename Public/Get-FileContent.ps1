function global:Get-FileContent {
    <#
    .SYNOPSIS
        Aggregates content from all files within a specified directory into a single structured text document.
    .DESCRIPTION
        This function recursively searches a target folder, reads the contents of each file (handling text-based files),
        and appends the content to an output file. It includes error handling for locked files, permission issues,
        and skips binary files based on basic extension filtering to avoid unreadable output.
    .PARAMETER SourceFolder
        Root folder to scan recursively. Must exist (validated).
    .PARAMETER OutputFile
        Output text file path (default .\AggregatedOutput.txt). Overwritten if it exists.
    .PARAMETER IncludeExtensions
        Wildcards to include (default '*.*').
    .PARAMETER ExcludeExtensions
        Wildcards to exclude (default common binaries: *.exe, *.dll, *.png, *.jpg, *.zip, *.pdf).
    .EXAMPLE
        Get-FileContent -SourceFolder .\src -OutputFile .\dump.txt
    .NOTES
        Windows PowerShell 5.1. Registered as the /getfilecontent slash command. Uses a single
        StreamWriter; the output path is resolved to an absolute path first (.NET CWD != $PWD).
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory = $true, HelpMessage="The path to the source folder.")]
        [ValidateScript({Test-Path $_ -PathType Container})]
        [string]$SourceFolder,

        [Parameter(Mandatory = $false, HelpMessage="The path to the output text file.")]
        [string]$OutputFile = ".\AggregatedOutput.txt",

        [Parameter(Mandatory = $false, HelpMessage="File extensions to include. Default is all files.")]
        [string[]]$IncludeExtensions = @('*.*'),

        [Parameter(Mandatory = $false, HelpMessage="File extensions to exclude (e.g., binaries).")]
        [string[]]$ExcludeExtensions = @('*.exe', '*.dll', '*.png', '*.jpg', '*.zip', '*.pdf')
    )

    # Resolve to a full filesystem path: a .NET StreamWriter uses the process working directory,
    # which is NOT PowerShell's $PWD. The Unresolved variant works even though the file may not
    # exist yet.
    $resolvedOut = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputFile)

    $writer = $null
    try {
        # One StreamWriter for the whole run (append = $false overwrites any existing file).
        # Replaces the per-line Set-Content/Add-Content calls, each of which reopened and
        # reclosed the file. UTF-8 with BOM matches the previous `-Encoding UTF8` output.
        $writer = New-Object System.IO.StreamWriter($resolvedOut, $false, (New-Object System.Text.UTF8Encoding($true)))

        $Header = "========================================================================`n"
        $Header += " Directory Content Aggregation Report`n"
        $Header += " Source Folder: $SourceFolder`n"
        $Header += " Generated On: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')`n"
        $Header += "========================================================================`n`n"
        $writer.WriteLine($Header)

        # Get all files recursively, applying inclusion/exclusion filters
        $files = Get-ChildItem -Path $SourceFolder -Recurse -Include $IncludeExtensions -Exclude $ExcludeExtensions -File -ErrorAction SilentlyContinue

        if (@($files).Count -eq 0) {
            Write-Warning "No files found matching the criteria in the specified folder."
            $writer.WriteLine("No files found matching criteria.")
            return
        }

        foreach ($file in $files) {
            $FileHeader = "`n`n------------------------------------------------------------------------`n"
            $FileHeader += " FILE: $($file.FullName)`n"
            $FileHeader += " SIZE: $($file.Length) bytes`n"
            $FileHeader += " LAST MODIFIED: $($file.LastWriteTime)`n"
            $FileHeader += "------------------------------------------------------------------------`n"

            $writer.WriteLine($FileHeader)

            try {
                # Attempt to read the file content
                $content = Get-Content -Path $file.FullName -ErrorAction Stop -Raw
                if ([string]::IsNullOrWhiteSpace($content)) {
                    $content = "[File is empty or contains only whitespace]"
                }
                $writer.WriteLine($content)
            }
            catch {
                # Handle access issues or locked files
                $ErrorMessage = "[ERROR READING FILE: $($_.Exception.Message)]"
                $writer.WriteLine($ErrorMessage)
                Write-Warning "Failed to read $($file.FullName): $($_.Exception.Message)"
            }
        }

        Write-Host "Aggregation complete. Output saved to: $resolvedOut" -ForegroundColor Green
    }
    catch {
        Write-Error "An unexpected error occurred: $($_.Exception.Message)"
    }
    finally {
        if ($writer) { $writer.Dispose() }
    }
}

Register-GenAISlashCommand -Name 'getfilecontent' -Description 'Extract and output contents from all files in a folder into a single structured text file' -Type 'Action' -Action {
    param($CommandInput)
    global:Get-FileContent -SourceFolder $CommandInput
}
