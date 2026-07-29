# Spec: Merge-CsvSet

## Purpose
Merge every CSV in a folder into one file, recording each row's origin, even when the files
do not share the same columns.

## Invocation
Script parameters, exact names and types:

| Name | Type | Required | Default | Meaning |
|---|---|---|---|---|
| `Path` | string | yes | - | Folder holding the input CSVs |
| `OutputPath` | string | no | `merged.csv` | File to write |
| `SourceColumn` | string | no | `SourceFile` | Name of the added provenance column |
| `Force` | switch | no | off | Permit overwriting an existing OutputPath |

## Behaviour
1. Read every `*.csv` directly inside `Path`. Do not recurse.
2. Process the files in **case-insensitive ascending name order**. Rows keep their in-file order.
3. The output columns are the **union of all input columns**, ordered by first appearance across
   the files in that same processing order, followed by the provenance column last.
4. A row from a file lacking one of the union's columns gets an **empty string** for it, not `null`
   and not the word "null".
5. The provenance column holds the source file's **name only** (`one.csv`), not its full path.
6. Write the result to `OutputPath` as CSV with a header row.

## Output contract
- The merged CSV is the only thing written to `OutputPath`.
- On success, write exactly one summary line to the **Information stream** (`Write-Information`),
  in this form, and nothing else to stdout:
  `Merged <fileCount> file(s), <rowCount> row(s) -> <OutputPath>`
- The data must not be echoed to stdout.

## Errors
- `Path` does not exist, or is not a directory: message to the error stream, exit code 2.
- No `*.csv` files found in `Path`: message to the error stream, exit code 3.
- `OutputPath` exists and `-Force` was not supplied: message to the error stream, exit code 4.
  Nothing is written in this case.
- Success: exit code 0.

## Non-functional
- `[CmdletBinding()]`, comment-based help with `.SYNOPSIS`, `.DESCRIPTION`, one `.PARAMETER` per
  parameter, and at least one `.EXAMPLE`.
- No COM, no network, no external executables.
