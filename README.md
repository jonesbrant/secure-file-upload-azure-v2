# Secure file upload on Azure - App Service edition

Private departmental file intake for **Sheriff, Public Health, and Corrections**.
This is a separate clone of the original solution, refactored to use an
**Linux App Service plan and Linux App Service for all application compute**.
It does not deploy or change the original demo.

[![Deploy to Azure](https://aka.ms/deploytoazurebutton)](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2Fjonesbrant%2Fsecure-file-upload-azure-v2%2Fmain%2Fazuredeploy.json)

**Customer deployment:** click the button, select your subscription and a **new**
resource group, enter approved SMTP and administrator settings, then select
**Review + create > Create**. No local CLI, Git clone, or image build is needed.
The deployment provisions infrastructure, installs the pinned application ZIP
from the public GitHub release, then enables Defender event delivery and scanning.
See [portal deployment instructions](DEPLOY.md#one-click-customer-deployment).
No VNet, subnet, private endpoint, private DNS zone, or VPN is required or
provisioned. The customer-owned SMTP relay must be reachable from the app's public
outbound IPs with TLS. Use a region with Linux B1 quota. Azure permissions,
service charges, and the acceptance checklist apply.

![Linux App Service, managed-identity public storage access, SMTP, and Defender](docs/architecture.svg)

## What changed

| Area | This edition |
|---|---|
| Website and API | Same-origin Node.js 24 LTS application on one Linux App Service, Basic B1 plan, Always On |
| Authentication | Application-generated eight-digit OTP; email/challenge correlation in Azure Table Storage |
| Delivery | Customer-owned, public-reachable SMTP relay with validated TLS; SMTP authentication or approved outbound-IP allowlisting |
| Storage access | Public HTTPS Blob/Table endpoints authenticated with the app's **system-assigned managed identity** and scoped RBAC; no storage keys or anonymous access |
| Scanning | **Defender for Storage only**, on committed departmental blobs |
| Cleanup | Hourly scheduled **WebJob on the same App Service plan**; alternatives below |
| Removed services | ACS, ClamAV, Container Apps, container jobs, registry, custom images, Static Web Apps, private endpoints, private DNS, and VNet integration |

No WAF or Application Gateway. No Docker or customer-managed compute containers.
**Blob containers still exist**: they are storage folders/security scopes, not
compute containers. Blob/Table Storage, Event Grid,
and Defender remain supporting services; "App Service only" applies to compute.
Public **network endpoints** do not mean public **file permissions**: departmental
containers stay private, the account rejects anonymous access and shared keys,
and data requests require Microsoft Entra authorization. Azure managed identities
are used here, not Windows managed service accounts.

## File and sign-in flows

1. The application generates an eight-digit code with Node's cryptographic RNG.
   The normalized email, salted SHA-256 digest, expiry, attempt count, and used
   status are correlated in the private `OtpChallenges` table. Plaintext codes
   exist only in process memory and the outbound email, not in the database.
2. The SMTP relay must accept external recipients, support STARTTLS (normally
   port 587) or implicit TLS (465), and be reachable from App Service without a
   private network. Azure does not provision this relay. A private-only relay
   cannot be reached by this design; use a customer-approved, TLS-secured relay
   endpoint with authentication and/or the app's outbound IP allowlist.
3. Codes expire in ten minutes, are single-use, and allow five verification
   attempts. Resends are throttled by address and client IP. Blob leases
   serialize concurrent code operations across App Service workers.
4. Signed-in users choose a department and configured program, then upload
   **8 MiB blocks sequentially through the API**. Whole files are not buffered on the server.
   The application ceiling is **49 GB decimal**, below Defender's documented
   50 GB scan limit. The limit is intentional and not a scan guarantee.
5. Upload blocks and the final committed blob live in the selected private
   departmental container. No direct Blob URL or SAS is issued to users.
   Committing the blob triggers Defender; the API records its immutable ETag
   and keeps retrieval blocked as `awaiting_defender`.
6. Event Grid delivers scan results to an authenticated HTTPS webhook. The app
   checks the topic, storage account/path, upload record, committed ETag, and
   current ETag. Only **No threats found** permits authorized retrieval.
   Malicious files are deleted; errors, exclusions, cap exhaustion, missing
   events, and unscannable files never count as clean.
7. Authorized staff stream the clean file through the app. A completed
   server-side download deletes the payload. An interrupted download retains
   it for retry. Access expires at the program's snapshotted deadline; the hourly
   WebJob handles physical cleanup, retries notifications, and removes stale
   OTP/session/rate state.

The private Blob containers are `sheriff`, `public-health`, `corrections`,
`status`, `auth`, and `config`. OTP challenges are **not** in `auth` blobs:
that container holds sessions, user registrations, rate counters, and lease locks.
The table row key hashes the email; the email column is still personal data.
Restrict Table data access and include it in privacy/retention decisions.

## Deploy and operate

See **[DEPLOY.md](DEPLOY.md)** for prerequisites, SMTP access,
customer-owned settings, packaging, templates, portal checks, and acceptance.
The repository includes **no credentials or real administrator/SMTP addresses**.

The baseline is B1 Linux with Always On, not Free/Shared: reliable scheduled
WebJobs require Always On on the supported paid plan. App Service is
billed while provisioned and does not scale to zero. A WebJob shares that
capacity rather than adding a second compute service. Size/load-test before
production, especially concurrent large transfers. Defender scan volume,
storage, transactions, network traffic, and logs add costs. There are no private
endpoint hourly charges or VNet integration requirements in this version.

### Non-container cleanup choices

| Option | Fit and trade-off |
|---|---|
| **Scheduled WebJob (included)** | Best match: same App Service plan, hourly UTC CRON, existing cleanup code and identity; Always On required |
| Continuous WebJob with a timer | Same plan; use distributed locks, handle restarts and missed runs; unnecessary for hourly cleanup |
| Timer-triggered Azure Function, code deployment | Good independent scheduler/retries; managed identity can access the same public endpoints, but adds a compute service outside this baseline |
| Blob lifecycle management | Low-code payload housekeeping for simple age rules; asynchronous and cannot replace per-program expiry, download deletion, state/OTP cleanup, or mail retries |

Do not use a timer inside the HTTP process as the only cleanup mechanism:
recycling and multiple workers make it unreliable. See
[cleanup design](docs/cleanup.md) for operational details.

## Test

```powershell
Set-Location api
npm ci
npm test
Set-Location ..
python .\scripts\test_frontend.py  # optional: installed Playwright + Edge required
.\scripts\build-template.ps1
python .\scripts\test_template.py
.\scripts\package.ps1
```

Tests use in-memory storage and SMTP doubles; the browser smoke test uses HTTP
API doubles. They do **not** prove SMTP delivery, Azure Table
connectivity, or live Defender scanning. Complete the deployment acceptance
checklist before using customer data. No Azure deployment is performed simply
by cloning or testing this repository.

## Boundaries

- Email OTP is implemented authentication, not Entra MFA. Application roles
  enforce department/program access; the app's managed identity has account-level
  Blob access. Stronger departmental separation requires a different identity design.
- Files are stored **before** asynchronous scanning, but cannot be downloaded
  through the app before a clean result. There is no separate intake scanner.
  Malware scanning is not a vulnerability assessment or a safety guarantee.
- Program retention is 1-365 whole days, **not fixed end-of-workday purge**.
  API denial is immediate at expiry; deletion may lag an hour or more if a job
  fails. Minimal submission audit stubs last 30 days; account/configuration records
  persist. A completed server response cannot prove a recipient saved the file.
- Payload versioning and soft delete are disabled for deletion semantics only
  with records approval. Do not apply these choices to an existing account with
  conflicting legal retention, recovery, or backup requirements.
- The site, authenticated webhook, and Blob/Table endpoints are public HTTPS.
  Managed identity and RBAC protect storage; app roles and scan/expiry gates
  protect file retrieval. No VNet, private endpoint, WAF, or gateway is deployed.
- The earlier Windows/private-network demo is not migrated by a source update.
  Windows-to-Linux requires a new plan/app. Incremental ARM deployments do not
  remove old network resources; see [migration guidance](DEPLOY.md#migration-from-the-earlier-windowsprivate-network-edition).
- Keep current Defender support, scan limits, SDK advisories, Node runtime,
  TLS trust, relay quotas, and delivered-mail testing under operational review.
