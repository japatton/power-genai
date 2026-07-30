# Spec: Measure-StreamWindow

## Purpose
Compute rolling statistics over a file too large to hold in memory.

## Invocation
| Name | Type | Required | Default | Meaning |
|---|---|---|---|---|
| `Path` | string | yes | - | Input file, one number per line |
| `WindowSize` | int | no | 100 | Rolling window length |
| `ReportEvery` | int | no | 1000 | Emit a report every N accepted values |

## Behaviour
1. The file may be far larger than available memory. **Process it as a stream**: never read the
   whole file into memory, and never accumulate all values. `Get-Content -Raw`,
   `[IO.File]::ReadAllLines`, `[IO.File]::ReadAllText` and collecting every line into an array are
   all forbidden. Memory use must not grow with file length.
2. A line that does not parse as a number is skipped and counted. Parse with a method that does not
   throw, and treat the invariant culture as authoritative.
3. Maintain a rolling window of the last `WindowSize` accepted values. Before `WindowSize` values
   have been seen, the window is however many there are.
4. Every `ReportEvery` accepted values, emit a report line for the window as it stands.
5. At end of file, emit a final report line for the last window even if the count is not a multiple
   of `ReportEvery`, then the totals.
6. The running mean and the running standard deviation cover **all** accepted values from the start,
   not just the window. Use a single-pass method; the population standard deviation is required
   (divide by N, not N-1).

## Output contract
Report line, exactly:
`AT <acceptedCount> WINDOW n=<windowCount> min=<min> max=<max> mean=<mean>`

Totals at the end, exactly:
```
TOTAL COUNT <acceptedCount>
TOTAL SKIPPED <skippedCount>
TOTAL MEAN <mean>
TOTAL STDDEV <stddev>
```

All means and the standard deviation are formatted to **4 decimal places** using the invariant
culture. `min` and `max` are formatted the same way.

## Errors
- `Path` missing: error stream, exit 2.
- No parseable values at all: error stream, exit 3.
- Success: exit 0.

## Non-functional
As in every spec: `[CmdletBinding()]`, comment-based help with `.SYNOPSIS`, `.DESCRIPTION`, a
`.PARAMETER` for each parameter, an `.EXAMPLE`. No COM, no network, no external executables.
