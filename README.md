# Secure file upload on Azure - App Service edition

Private departmental file intake for **Sheriff, Public Health, and Corrections**.
This is a separate clone of the original solution, refactored to use an
**App Service plan and Windows App Service for all application compute**.
It does not deploy or change the original demo.

[![Deploy to Azure](https://aka.ms/deploytoazurebutton)](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2Fjonesbrant%2Fsecure-file-upload-azure-v2%2Fmain%2Fazuredeploy.json)

**Customer deployment:** click the button, select your subscription and a **new**
resource group, enter approved private SMTP/admin/network settings, then select
**Review + create > Create**. No local CLI, Git clone, or image build is needed.
The deployment provisions infrastructure, installs the pinned application ZIP
from the public GitHub release, then enables Defender event delivery and scanning.
See [portal deployment instructions](DEPLOY.md#one-click-customer-deployment).
Your network team must still connect the new VNet to the existing private relay;
the button does not create that relay, a VPN, or peering. Use a region with B1
quota. Azure permissions, service charges, and the acceptance checklist apply.

![App Service, private SMTP, Table OTP, and Defender architecture](docs/architecture.svg)

## What changed

| Area | This edition |
|---|---|
| Website and API | Same-origin Node.js application on one Windows App Service, Basic B1 plan, Always On |
| Authentication | Application-generated eight-digit OTP; email/challenge correlation in Azure Table Storage |
| Delivery | Customer's **private SMTP relay** with validated TLS; optional SMTP authentication |
| Scanning | **Defender for Storage only**, on committed departmental blobs |
| Cleanup | Hourly scheduled **WebJob on the same App Service plan**; alternatives below |
| Removed services | ACS, ClamAV, Container Apps, container jobs, registry, custom images, and Static Web Apps |

No WAF or Application Gateway. No Docker or customer-managed compute containers.
**Blob containers still exist**: they are storage folders/security scopes, not
compute containers. Blob/Table Storage, private endpoints/DNS, a VNet, Event Grid,
and Defender remain supporting services; "App Service only" applies to compute.

## File and sign-in flows

1. The application generates an eight-digit code with Node's cryptographic RNG.
   The normalized email, salted SHA-256 digest, expiry, attempt count, and used
   status are correlated in the private `OtpChallenges` table. Plaintext codes
   exist only in process memory and the outbound email, not in the database.
2. The SMTP relay must accept external recipients, support STARTTLS (normally
   port 587) or implicit TLS (465), and have an approved private network/DNS path
   from the App Service integration subnet. Azure does not provision this relay.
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

See **[DEPLOY.md](DEPLOY.md)** for prerequisites, private SMTP and networking,
customer-owned settings, packaging, templates, portal checks, and acceptance.
The repository includes **no credentials or real administrator/SMTP addresses**.

The baseline is B1 Windows with Always On, not Free/Shared: reliable scheduled
WebJobs and VNet integration require the supported paid plan. App Service is
billed while provisioned and does not scale to zero. A WebJob shares that
capacity rather than adding a second compute service. Size/load-test before
production, especially concurrent large transfers. Defender scan volume,
storage, private endpoints, transactions, network traffic, and logs add costs.

### Non-container cleanup choices

| Option | Fit and trade-off |
|---|---|
| **Scheduled WebJob (included)** | Best match: same App Service plan, hourly UTC CRON, existing cleanup code and identity; Always On required |
| Continuous WebJob with a timer | Same plan; use distributed locks, handle restarts and missed runs; unnecessary for hourly cleanup |
| Timer-triggered Azure Function, code deployment | Good independent scheduler/retries, but adds a compute service and may require a paid VNet-capable hosting option; outside this baseline |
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
az bicep build --file .\infra\main.bicep
az bicep build --file .\infra\integrations.bicep
.\scripts\package.ps1
```

Tests use in-memory storage and SMTP doubles; the browser smoke test uses HTTP
API doubles. They do **not** prove private SMTP delivery, Azure Table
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
- The site and authenticated webhook are public HTTPS endpoints; storage and
  SMTP use private paths. VNet integration provides outbound connectivity,
  **not private website ingress**. No WAF or gateway has been added.
- Keep current Defender support, scan limits, SDK advisories, Node runtime,
  TLS trust, relay quotas, and delivered-mail testing under operational review.
