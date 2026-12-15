# Deploy to your own Azure environment

This version uses **Linux App Service, Node.js 24 LTS, and a Linux Basic B1 plan**.
All application compute, including the hourly cleanup WebJob, shares that plan.
Blob and Table Storage use **public HTTPS endpoints with Microsoft Entra managed
identity authentication and RBAC**. Storage keys and anonymous Blob access remain
disabled. No VNet, subnet, private endpoint, private DNS zone, VPN, registry,
custom image, Container Apps, ClamAV, ACS, WAF, or Application Gateway is deployed.

Use a **new dedicated resource group and storage account** for a new environment.
The earlier Windows deployment is not converted or deleted automatically.

## One-click customer deployment

[![Deploy to Azure](https://aka.ms/deploytoazurebutton)](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2Fjonesbrant%2Fsecure-file-upload-azure-v2%2Fmain%2Fazuredeploy.json)

1. Obtain a customer-owned **SMTP endpoint reachable from App Service's public
   outbound IPs**, approved sender, port, authentication or IP-allowlist approval,
   and a bootstrap administrator email. No CIDRs or subnet IDs are required.
2. Click **Deploy to Azure**, sign in to your tenant, select your subscription,
   and create a **new dedicated resource group**. The template contains no
   references to the author's subscription, accounts, or email addresses.
3. Choose a **Location** with Linux **Basic B1** App Service quota and Defender
   for Storage support. The Location parameter controls regional resources;
   the resource group's location is metadata. Do not select a more expensive
   tier merely to bypass a zero-quota error without approval.
4. Keep the generated **Name Prefix**, or provide a globally unique lowercase
   alphanumeric prefix of 3-16 characters. Enter **SMTP Host**, **SMTP From**,
   **Admin Emails**, and **SMTP Port** (normally 587). Provide both SMTP
   credentials if authentication is required; otherwise leave both empty.
5. Keep the generated **Defender Event Key**. This secure parameter is created
   automatically; the customer does not need to invent or share it. Review the
   **100 GB/month** default scan cap against approved volume. Unscanned files
   remain blocked. A scan cap is not a total spending ceiling.
6. Select **Review + create**, inspect validation and resource choices, then
   **Create**. Azure provisions the Linux app/plan, storage and data-role
   assignments, installs the versioned **`v3.1.0/app.zip`**, then configures
   authenticated Defender event delivery and scanning. There are no
   deployment-script containers or locally executed scripts.
7. Open **Deployment > Outputs > appUrl**. Verify the relay's outbound-IP
   allowlist if used, and complete the acceptance checklist below, including
   actual OTP inbox receipt, genuine scan results, and WebJob execution.

The public template is compiled from `infra/oneclick.bicep`; its nested Bicep
modules are inlined into `azuredeploy.json`. The only downloaded app artifact is
the public, version-pinned release ZIP. A release SHA-256 checksum is provided
for review; ARM ZipDeploy does not itself enforce that checksum. Environments
that cannot download GitHub assets need an approved artifact mirror and a
reviewed template change.

Passwords are secure strings. Never place them in the button URL or source
control. For application-only updates, follow section 6 instead of redeploying
all infrastructure: a newly generated webhook key rotates event authentication.

## 1. Prerequisites and decisions

| Obtain from | Required decision |
|---|---|
| Cloud team | Subscription, approved region, Linux B1 quota, naming/tags/budget, registered resource providers |
| Identity/security | Resource creation and role-assignment permissions; approval for system-assigned identity's Blob account and OTP table data roles |
| Messaging | Public-reachable customer relay FQDN/port, TLS certificate chain, approved sender, authentication or public outbound-IP allowlisting, recipient relay permission and quotas |
| Records/business | Program owners, recipients, 1-365 day retention/deletion approval, recovery conflict resolution, bootstrap administrator |
| Release team (scripted option only) | Azure CLI with Bicep, Node.js 22+ for packaging, PowerShell 7.4+, approved source version and secure workstation |

Azure **managed identities**, not Windows managed service accounts, authorize
Blob/Table requests. The app and its WebJob use the site's system-assigned
identity; the template assigns Storage Blob Data Contributor on the account and
Storage Table Data Contributor on `OtpChallenges`. No storage connection string,
account key, or user SAS is needed.

Storage public network access is enabled with the network default action Allow.
That removes the network isolation layer, **not authentication**: all Blob
containers stay private, shared keys are disabled, TLS 1.2+ is required, and
Microsoft Entra authorization is required for application data access.
Management-plane Contributor access does not automatically grant data access.

SMTP is still a customer-owned relay, not ACS. It must now be reachable without
private routing. An on-premises/private-address-only relay cannot be used with
this design unless the customer supplies an approved publicly reachable relay
endpoint. Do not expose an unauthenticated open relay.

Use port **587 with required STARTTLS**, or **465 with implicit TLS**.
Certificate validation is always enabled. For a private CA, install the approved
trust chain and configure `NODE_EXTRA_CA_CERTS` for the app and WebJob; never turn
certificate validation off. Port 25 is subject to Azure restrictions.

For relay IP allowlisting, use App Service > Properties > **Outbound IP
addresses** and **Additional outbound IP addresses**. These can change with
plan changes or re-creation. A dedicated static NAT IP is not provided because
this solution deliberately has no VNet/NAT dependency. Prefer approved SMTP
authentication where possible; manage allowlist changes operationally.

Required deployment permissions include resource creation and role assignment,
for example Owner, or Contributor plus Role Based Access Control Administrator
at the required scope. Subscription policy can prohibit public storage
endpoints; resolve such a policy conflict with the customer rather than
weakening identity controls.

## 2. Sign in and register providers (scripted option)

```powershell
az login
$subscription = '<your-subscription-id>'
az account set --subscription $subscription
foreach ($provider in 'Microsoft.Web','Microsoft.Storage',
                       'Microsoft.EventGrid','Microsoft.Security') {
  az provider register --namespace $provider --wait
}
```

No Microsoft.Network provider registration is needed by these templates.

## 3. Provision, package, and publish (scripted option)

```powershell
# Omit both credentials only for an approved outbound-IP-allowlisted relay.
$smtpPassword = Read-Host 'SMTP password' -AsSecureString
.\scripts\deploy.ps1 `
  -Subscription $subscription `
  -ResourceGroup 'RG_SecureUploadV2Linux' `
  -NamePrefix '<unique-lowercase-prefix>' `
  -Location 'westus2' `
  -SmtpHost '<public-reachable-customer-relay-fqdn>' `
  -SmtpPort 587 `
  -SmtpFrom '<approved-sender-address>' `
  -SmtpUser '<relay-username>' `
  -SmtpPassword $smtpPassword `
  -AdminEmails '<bootstrap-administrator-email>'
```

The script creates the Linux B1 plan, Node 24 app with Always On/HTTPS and
system identity, storage, six private containers, OTP table, scoped RBAC, and
Event Grid topic. It packages production dependencies, frontend, API, and the
Bash WebJob, publishes the ZIP with Microsoft Entra authorization, waits for
`/api/health` version **3.1.0**, then deploys Defender and its authenticated
webhook subscription. FTP and SCM basic publishing credentials remain disabled.

Webhook/SMTP secrets pass through a unique temporary parameter file deleted
in `finally`; use a trusted encrypted workstation and do not capture deployment
traces. Organizations requiring a dedicated secret store can use approved
Key Vault references. Failed deployments are not automatically deleted.

The package needs no IIS `web.config`, Windows command file, custom image, or
registry. `run.sh` is committed with LF line endings and packaged with executable
permissions. Dependencies currently use JavaScript rather than native addons;
if native addons are introduced, build them on the target Linux architecture.

## 4. Portal configuration and verification

### Linux App Service

- Configuration / Stack settings: **Node 24 LTS**, Linux; startup command
  **`node server.js`**. Always On enabled; HTTPS only; minimum TLS 1.2.
- Health path: **`/api/health`**. Health alone does not test SMTP or storage.
- Networking: **no VNet integration**. The app uses normal public egress.
- WebJobs > `cleanup`: triggered/scheduled, six-field UTC NCRONTAB
  **`0 0 * * * *`**. Entry point:
  `App_Data/jobs/triggered/cleanup/run.sh`, which changes to
  `$HOME/site/wwwroot` and runs `node maintenance.js`.
- Logs: start with bounded App Service filesystem application/HTTP logs;
  configure approved central monitoring for production. Do not log OTPs,
  bearer tokens, mail bodies, or file contents.

| Setting | Meaning |
|---|---|
| `STORAGE_ACCOUNT_NAME` | Storage account name, not a connection string |
| `OTP_TABLE_NAME` | `OtpChallenges` |
| `ALLOWED_ORIGIN`, `PORTAL_URL` | Exact App Service HTTPS origin, without trailing slash |
| `INTERNAL_ADMIN_EMAILS` | Comma-separated bootstrap administrators |
| `SMTP_HOST`, `SMTP_PORT` | Public-reachable customer relay FQDN and 587/465 |
| `SMTP_FROM` | Approved sender |
| `SMTP_USER`, `SMTP_PASSWORD` | Both set for authentication, otherwise both empty |
| `DEFENDER_TOPIC_ID`, `DEFENDER_EVENT_KEY` | Expected topic and secret header value |
| `WEBSITE_RUN_FROM_PACKAGE` | `1`, read-only deployed application package |
| `WEBSITES_ENABLE_APP_SERVICE_STORAGE` | `true`, persistent App Service home storage |

The Linux runtime is configured by `linuxFxVersion=NODE|24-lts`, not the
Windows-only `WEBSITE_NODE_DEFAULT_VERSION` setting. Do not copy an old
`AZURE_CLIENT_ID`; the default deployment uses the system-assigned identity.

### Storage and IAM

- Standard Hot LRS; **public network enabled**; default network action Allow.
- **Anonymous Blob access disabled**, **shared keys disabled**, secure transfer
  required, TLS 1.2+. Public endpoint does not mean anonymous read permission.
- Private Blob containers: `sheriff`, `public-health`, `corrections`, `status`,
  `auth`, `config`. OTP correlation is in the **Table** `OtpChallenges`.
- Site identity: **Storage Blob Data Contributor** on the account and
  **Storage Table Data Contributor** on the OTP table. Confirm these assignments
  propagated before testing.
- No private endpoint, private DNS link, VNet rule, or integration subnet.
  Blob/Table DNS should resolve to public service addresses from the app.
- Records-approved soft delete, versioning, and backup choices must match
  payload deletion requirements. Admins inspecting storage need their own
  authorized Microsoft Entra data roles.

### Defender and Event Grid

- Defender account override and on-upload scanning enabled; starting cap
  **100 GB/month**; sensitive-data discovery off.
- Exclude only `auth/`, `config/`, `status/` from Blob scanning; **never the
  departmental containers**. Table entities are not Blob scan targets.
- Blob result tags enabled for diagnosis. The application, not an automatic
  soft-delete policy, deletes malicious payloads.
- Topic in the storage region; Event Grid Schema; expected publisher access.
- Subscription: `Microsoft.Security.MalwareScanningResult`, HTTPS endpoint
  `https://<app-host>/api/events/defender`, secret static header
  **X-Defender-Key** matching the app setting. Verify provisioning succeeds.
- Defender provisions/manages its own scanner identity and service resources.
  Preserve that service's access; the app identity does not replace it.

## 5. Acceptance before customer use

1. Confirm Linux/Node 24, public UI, and version 3.1.0 health. Verify Blob/Table
   DNS is public and the app can read/write using its managed identity. Confirm
   anonymous Blob requests and shared-key authorization cannot retrieve data.
2. Request and receive an actual OTP through the approved relay. Check Table
   correlation securely: normalized email, salted digest, attempts, used state,
   ten-minute expiry. Relay acceptance is not proof of inbox delivery.
3. Verify wrong, expired, used, and throttled codes fail, plus logout and
   eight-hour session expiry. OTP rows are purged after expiry plus a 24-hour
   safety interval on the next job; Table automatic TTL is not configured.
4. Create programs/recipients for all departments. Test public, recipient,
   non-recipient, and cross-department users. Upload a benign file larger than
   8 MiB and representative large files. Retrieval must remain blocked until a
   **genuine matching Defender clean event**. Check downloaded-file integrity.
5. In an approved test, use EICAR; verify malicious-result deletion. Missing,
   error, cap-exhausted, and unscannable results must never release a file.
   Never fabricate a clean event for acceptance.
6. Verify notifications, recipient-only retrieval, completed-download deletion,
   repeated-download denial, changed-ETag denial, and interrupted-download retry.
7. Exercise retention expiry and an hourly WebJob run. Verify immediate access
   denial at expiry, subsequent payload deletion, and stale Blob/Table state
   cleanup. Inspect the Linux job logs and successful exit status.
8. Configure budget, WebJob failure, scan backlog/cap, Event Grid delivery, SMTP
   rejection/delivery, and operational alerts. Record incomplete tests and obtain
   customer business/security approval.

## 6. Changes and cleanup

Publish code-only updates:

```powershell
.\scripts\package.ps1
az webapp deploy --resource-group '<your-rg>' --name '<your-linux-app>' `
  --src-path .\artifacts\app.zip --type zip
```

Read [cleanup alternatives](docs/cleanup.md). The included Linux WebJob shares
the plan; expiry still denies API access if the job is delayed, but physical
deletion and state cleanup lag. Monitor and reconcile failures.

Maintainers regenerate `azuredeploy.json` with `scripts\build-template.ps1`
after Bicep changes. Publish and verify the referenced app release before
updating the pinned package URL. Do not commit generated secrets or app ZIPs.

## Migration from the earlier Windows/private-network edition

Changing the source or clicking an incremental ARM deployment does **not**
convert an existing Windows plan/app to Linux or delete network resources
omitted from the new template. Use a new Linux plan/app with unique names,
validate it, and perform a customer-approved cutover. Do not deploy the Linux
template over the same Windows app/plan names.

For customer-approved reuse of existing storage, first enable its public
endpoint while keeping keys/anonymous access disabled; grant the new app
identity appropriate data roles, and verify live access before removing old
network dependencies. Preserve program/configuration and retention records.
Plan event webhook/secret and portal URL changes carefully; this is not an
automatic data/session migration.

After cutover and dependency checks, detach the **old** app's VNet integration,
then retire only the dedicated obsolete private endpoints, DNS links/zones,
VNet, app, and Windows plan approved for removal. Check for other consumers
first; never delete shared resources or retained records. The running earlier
demo is intentionally not deleted or migrated by this source update.

## References

- [Linux/Windows WebJobs support](https://learn.microsoft.com/en-us/azure/app-service/overview-webjobs)
- [Linux Node WebJob example](https://techcommunity.microsoft.com/blog/appsonazureblog/getting-started-with-linux-webjobs-on-app-service---nodejs/4402115)
- [App Service managed identities](https://learn.microsoft.com/en-us/azure/app-service/overview-managed-identity)
- [Outbound SMTP restrictions](https://learn.microsoft.com/en-us/troubleshoot/azure/virtual-network/troubleshoot-outbound-smtp-connectivity)
- [Defender on-upload scanning](https://learn.microsoft.com/en-us/azure/defender-for-cloud/on-upload-malware-scanning)
- [Azure Table Storage SDK](https://learn.microsoft.com/en-us/javascript/api/overview/azure/data-tables-readme)
