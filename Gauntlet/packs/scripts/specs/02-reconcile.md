# Spec: Compare-Ledger

## Purpose
Reconcile two transaction ledgers that describe the same activity but were produced by different
systems, so dates and amounts do not match exactly.

## Invocation
| Name | Type | Required | Default | Meaning |
|---|---|---|---|---|
| `ReferencePath` | string | yes | - | CSV, the authoritative ledger |
| `DifferencePath` | string | yes | - | CSV, the ledger being checked |
| `DayTolerance` | int | no | 2 | Maximum absolute difference in days |
| `AmountTolerance` | double | no | 0.01 | Maximum absolute difference in amount |

Both CSVs have the columns `Id,Date,Amount,Description`. `Date` is `yyyy-MM-dd`. `Amount` is a
decimal number that may be negative.

## Behaviour
1. A reference row and a difference row **may match** when
   `|days between dates| <= DayTolerance` AND `|amount difference| <= AmountTolerance`.
   `Id` and `Description` play no part in matching.
2. Matching is **one-to-one**: a row may appear in at most one pair.
3. Produce the pairing deterministically. Process reference rows in ascending `Date`, then
   ascending `Id` (ordinal). For each, among the still-unmatched difference rows that may match,
   take the one with the **smallest absolute amount difference**; break a tie on the **smallest
   absolute day difference**; break a further tie on the **lowest `Id`** (ordinal comparison).
4. Rows left over on either side are unmatched.

## Output contract
Write to stdout, in this order, exactly these sections, each header on its own line:

```
MATCHED (<n>)
<refId> ~ <diffId>  dAmount=<amountDiff> dDays=<dayDiff>
ONLY IN REFERENCE (<n>)
<refId>  <date>  <amount>
ONLY IN DIFFERENCE (<n>)
<diffId>  <date>  <amount>
```

- `<amountDiff>` is the signed difference `difference - reference`, formatted to 2 decimal places.
- `<dayDiff>` is the signed difference in whole days, `difference - reference`.
- Every amount printed anywhere is formatted to **2 decimal places**.
- `<dayDiff>` is a plain integer, carrying a leading `-` only when negative.
- Rows within MATCHED follow the processing order of requirement 3. Rows within the two ONLY
  sections are in ascending `Date` then ascending `Id`.
- A section with no rows still prints its header with `(0)`.

## Errors
- Either path missing: error stream, exit code 2.
- A CSV lacking any required column: error stream naming the missing column, exit code 3.
- An `Amount` that does not parse as a number, or a `Date` that does not parse as `yyyy-MM-dd`:
  error stream naming the offending `Id`, exit code 3.
- Success: exit 0, including when everything is unmatched.

## Non-functional
As in every spec: `[CmdletBinding()]`, comment-based help with `.SYNOPSIS`, `.DESCRIPTION`, a
`.PARAMETER` for each parameter, an `.EXAMPLE`. No COM, no network, no external executables.
