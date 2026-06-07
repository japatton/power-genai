function global:Convert-PDFtoMD {
    <#
    .SYNOPSIS
        Extracts text from every PDF in a folder (via Word COM) and sends it to the AI for analysis (the /analyze-pdfs command).
    .DESCRIPTION
        Opens each *.pdf with a hidden Word.Application COM object, pulls the text, concatenates it,
        and asks the gateway for a combined summary that is written to a Markdown file. Word COM
        objects are released and GC'd in a finally block to avoid orphaned WINWORD processes.
    .PARAMETER FolderPath
        Folder containing the PDFs to analyze.
    .PARAMETER OutputMarkdown
        Path of the Markdown file to write (default .\GenAI_PDF_Analysis.md).
    .PARAMETER Model
        Model id to use; defaults to (Get-GenAIDefaultModel).
    .EXAMPLE
        Convert-PDFtoMD -FolderPath .\reports -OutputMarkdown .\summary.md
    .NOTES
        Windows PowerShell 5.1. Registered as the /analyze-pdfs slash command. Requires Microsoft Word installed.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory=$true)]
        [string]$FolderPath,

        [string]$OutputMarkdown = ".\GenAI_PDF_Analysis.md",

        [string]$Model = (Get-GenAIDefaultModel)
    )

    Write-Host "Initializing Word.Application COM Object..." -ForegroundColor Cyan
    $word = New-Object -ComObject Word.Application
    $word.Visible = $false
    # 0 = wdAlertsNone (prevents popup dialogs when converting PDF to Word)
    $word.DisplayAlerts = 0 

    $sb = [System.Text.StringBuilder]::new()

    try {
        $pdfFiles = Get-ChildItem -Path $FolderPath -Filter "*.pdf" -File
        
        if ($pdfFiles.Count -eq 0) {
            Write-Warning "No PDF files found in the specified folder."
            return
        }

        foreach ($pdf in $pdfFiles) {
            Write-Host "Extracting text from: $($pdf.Name)" -ForegroundColor Yellow
            
            # Open the PDF in Word (Word will auto-convert it to text)
            $doc = $word.Documents.Open($pdf.FullName, $false, $true, $false, "", "", $false, "", "", 0)
            
            # Extract the raw text
            $text = $doc.Content.Text
            [void]$sb.Append("`n`n--- START OF $($pdf.Name) ---`n`n")
            [void]$sb.Append($text)
            [void]$sb.Append("`n`n--- END OF $($pdf.Name) ---`n`n")
            
            # Close the document without saving (0 = wdDoNotSaveChanges)
            $doc.Close([ref]0)
            [System.Runtime.Interopservices.Marshal]::ReleaseComObject($doc) | Out-Null
        }
    }
    catch {
        Write-Error "An error occurred during PDF extraction: $_"
        return
    }
    finally {
        # --- 
        # Clean up Word COM Object to prevent ghost processes
        # ---
        Write-Host "Cleaning up Word COM Object..." -ForegroundColor Cyan
        if ($word) {
            $word.Quit([ref]0)
            [System.Runtime.Interopservices.Marshal]::ReleaseComObject($word) | Out-Null
            Remove-Variable word -ErrorAction SilentlyContinue
        }
        # Force Garbage Collection to guarantee process release
        [System.GC]::Collect()
        [System.GC]::WaitForPendingFinalizers()
        [System.GC]::Collect()
    }

    # --- 
    # Prepare and Send Request to Internal Wrapper API
    # ---
    Write-Host "Preparing request for GenAI..." -ForegroundColor Cyan
    $allExtractedText = $sb.ToString()
    $prompt = "Please analyze the following text extracted from a folder of PDFs. Provide a comprehensive summary and analysis of the content:`n`n$allExtractedText"

    # OpenAI-style schema for the genai.mil gateway: messages/content (NOT Google contents/parts).
    # Pass the raw hashtable to -Body; Invoke-GenAIRestCall serializes it (do not ConvertTo-Json here).
    $body = @{
        model    = $Model
        messages = @( @{ role = 'user'; content = $prompt } )
    }

    try {
        Write-Host "Sending extracted text to GenAI via internal wrapper..." -ForegroundColor Yellow

        $response = Invoke-GenAIRestCall -Endpoint "chat/completions" -Method "Post" -Body $body
        if (-not $response) {
            Write-Error "No response from the GenAI gateway."
            return
        }

        $aiResponseText = $response.choices[0].message.content
        if ([string]::IsNullOrWhiteSpace($aiResponseText)) {
            Write-Warning "Gateway returned an empty completion; nothing saved."
            return
        }

        # --- 
        # Save Response to Markdown
        # ---
        $aiResponseText | Out-File -FilePath $OutputMarkdown -Encoding utf8
        Write-Host "Analysis complete. Results saved to $OutputMarkdown" -ForegroundColor Green
    }
    catch {
        Write-Error "Failed to get a response from the internal GenAI API wrapper. $_"
    }
}

Register-GenAISlashCommand -Name 'analyze-pdfs' -Description 'Analyzes a folder of PDFs by extracting text locally via Word COM and sending it to GenAI.' -Type 'Action' -Action {
    param($CommandInput)
    global:Convert-PDFtoMD -FolderPath $CommandInput
}
