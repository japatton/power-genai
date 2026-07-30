# Spec: Split-DenormalizedCsv

## Purpose
Turn one wide, repeating CSV into a fact table plus dimension tables with surrogate keys.

## Invocation
| Name | Type | Required | Default | Meaning |
|---|---|---|---|---|
| `Path` | string | yes | - | Input CSV |
| `DimensionColumn` | string[] | yes | - | Columns to extract into dimensions |
| `OutputDirectory` | string | no | `.` | Where to write the output files |
| `Force` | switch | no | off | Permit overwriting existing outputs |

## Behaviour
1. For each name in `DimensionColumn`, build a dimension of its **distinct values**, compared
   **case-sensitively** and preserving the original text.
2. Assign each distinct value an integer surrogate key starting at 1, assigned in **ascending
   ordinal order of the value**, not in order of first appearance.
3. Write one file per dimension named `dim_<column>.csv` with the columns `<column>Key,<column>`.
4. Write `fact.csv`: the input's columns with each dimension column **replaced by** `<column>Key`
   holding the surrogate key. The remaining columns keep their original position; a replaced
   column keeps the position of the column it replaced.
5. An empty value in a dimension column is a legitimate distinct value and gets its own key.
6. Row order in `fact.csv` matches the input.

## Output contract
- Files are written to `OutputDirectory`, created if absent.
- On success, one line per file to the Information stream:
  `Wrote <fileName> (<rowCount> rows)` - dimensions first in the order given by
  `DimensionColumn`, then `fact.csv`. Nothing on stdout.

## Errors
- `Path` missing: error stream, exit 2.
- A name in `DimensionColumn` that is not a column of the input: error stream naming it, exit 3.
  Nothing is written.
- An output file exists and `-Force` was not supplied: error stream, exit 4. Nothing is written -
  check every output before writing any.
- Success: exit 0.

## Non-functional
As in every spec: `[CmdletBinding()]`, comment-based help with `.SYNOPSIS`, `.DESCRIPTION`, a
`.PARAMETER` for each parameter, an `.EXAMPLE`. No COM, no network, no external executables.
