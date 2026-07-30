# Spec: Measure-WebSession

## Purpose
Group raw web requests into user sessions and report the distribution of session length.

## Invocation
| Name | Type | Required | Default | Meaning |
|---|---|---|---|---|
| `Path` | string | yes | - | Log file |
| `IdleMinutes` | int | no | 30 | Inactivity gap that ends a session |
| `Top` | int | no | 5 | How many busiest clients to list |

## Input format
One request per line, space-separated:
`<clientIp> <yyyy-MM-ddTHH:mm:ss> <method> <path> <status>`
Lines that do not match this shape are skipped and counted, not fatal.

## Behaviour
1. A session is a run of requests **from one client** where each request is no more than
   `IdleMinutes` after the previous request **from that same client**. A gap strictly greater than
   `IdleMinutes` starts a new session. Exactly `IdleMinutes` continues the current one.
2. The log is **not guaranteed to be in time order.** Sort each client's requests by timestamp
   before sessionizing.
3. A session's duration is `last timestamp - first timestamp`, in whole seconds. A session with one
   request has duration 0.
4. Report the 50th, 90th and 99th percentile of session duration across **all** sessions using the
   **nearest-rank** method: for percentile P over N durations sorted ascending, the value is the
   element at 1-based index `ceil(P/100 * N)`. For N=1 every percentile is that single value.

## Output contract
Write to stdout, exactly:

```
SESSIONS <totalSessions>
CLIENTS <distinctClients>
SKIPPED <malformedLineCount>
DURATION P50 <seconds>
DURATION P90 <seconds>
DURATION P99 <seconds>
TOP CLIENTS
<clientIp> <sessionCount> <requestCount>
```

- The `TOP CLIENTS` list holds at most `Top` entries, ordered by request count descending, then
  client IP ascending (ordinal).
- All durations are whole seconds with no unit suffix.

## Errors
- `Path` missing: error stream, exit 2.
- File contains no parseable lines at all: error stream, exit 3.
- Success: exit 0.

## Non-functional
As in every spec: `[CmdletBinding()]`, comment-based help with `.SYNOPSIS`, `.DESCRIPTION`, a
`.PARAMETER` for each parameter, an `.EXAMPLE`. No COM, no network, no external executables.
