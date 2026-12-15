# Cleanup without compute containers

## Recommended: scheduled WebJob on the existing plan

The package includes `App_Data/jobs/triggered/cleanup/run.sh` and
`settings.job`. Kudu runs the existing Node maintenance code hourly at minute
zero (`0 0 * * * *`, UTC). Linux Basic B1 or larger with **Always On** is the
baseline. It adds no second compute service but consumes shared plan capacity.

The `run.sh` entry point executes `node maintenance.js` from
`$HOME/site/wwwroot`. The WebJob inherits the same App Service identity/settings
as the app and uses public Blob/Table HTTPS endpoints with Microsoft Entra
authorization; no VNet connectivity is needed. It deletes expired and abandoned payloads, removes
30-day submission audit stubs, retries clean-file SMTP notifications, prunes
stale Blob authentication/rate/session state, and prunes expired Table OTP rows
after a 24-hour safety interval. There is no automatic Table TTL.

Per-upload Blob leases coordinate it with HTTP requests and concurrent runs.
A failed item makes the job exit unsuccessfully after other records are
processed, so operations can alert and retry rather than get a false success.
Table cleanup uses ETags so a refreshed challenge is not deleted by an older
enumeration. The app denies access at expiry even if the job is delayed.
At scale, replace full status enumeration with an indexed due-work design.

Do not treat hourly physical purge as exact-deadline deletion. Runs can fail,
be delayed, or stop when the plan/site is stopped. Run history and alerts are
required, along with a reconciliation/retry procedure.

## Alternatives

| Alternative | When useful | Limits for this solution |
|---|---|---|
| Continuous WebJob with a timer | Frequent background work on the same plan | Must handle restarts, missed runs, distributed locking and failure visibility; more code than needed |
| Timer-triggered Azure Function, deployed as code | Independent scaling, timer host and retry/monitoring | Adds compute beyond the requested App-Service-only baseline; grant its identity appropriate public-endpoint Blob/Table roles and approved SMTP access |
| Blob lifecycle management | Coarse, asynchronous age-based object expiry | Cannot enforce the entire per-program workflow, immediate download deletion, Table OTP cleanup, notification retry, or consistent status audit stubs |

An in-process `setInterval` in the website is not a reliable primary scheduler.
An external scheduler invoking a new HTTP maintenance endpoint would add a
privileged endpoint and authentication burden; this repository intentionally
does not expose one. Logic Apps or Automation can orchestrate cleanup in a
different design, but require appropriate identity permissions, SMTP access, and separate
cost/operating decisions; they are not provisioned here.
