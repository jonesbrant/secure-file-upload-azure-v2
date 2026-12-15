# Deploy to your own Azure environment

This edition uses a Windows App Service with a built-in Node.js runtime and a
scheduled WebJob. It needs no registry, image build, Docker, ClamAV, ACS, Static
Web Apps, Container Apps, WAF, or Application Gateway. Existing deployments are
not upgraded in place: use a **new dedicated resource group and storage account**.

## One-click customer deployment

[![Deploy to Azure](https://aka.ms/deploytoazurebutton)](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2Fjonesbrant%2Fsecure-file-upload-azure-v2%2Fmain%2Fazuredeploy.json)

1. Have your network/messaging teams supply the prerequisites below: approved
   CIDRs, private SMTP hostname/port/sender, credentials if required, and the
   routing/DNS plan from the new VNet. Obtain a bootstrap administrator email.
2. Click **Deploy to Azure** and sign in to **your** tenant. Select your
   subscription and create a **new dedicated resource group**. Nothing in the
   template points to the author's subscription or storage account.
3. Choose a **Location** with Windows **Basic B1** App Service quota. Resource
   group location is only metadata; the Location parameter controls regional
   resources. Zero quota is a subscription restriction, not a reason to deploy
   an unapproved, more expensive SKU.
4. Keep the generated **Name Prefix**, or supply a unique lowercase alphanumeric
   prefix of 3-16 characters. Enter **SMTP Host**, **SMTP From**, **Admin Emails**,
   approved CIDRs, and port (normally 587). For authenticated SMTP, provide both
   **SMTP User** and **SMTP Password**; otherwise leave both empty.
5. Keep the automatically generated **Defender Event Key**. It is a secure
   parameter, not a password the customer must invent. The initial scan cap is
   **100 GB/month** to limit demo scanning costs; adjust it for approved volume.
   The cap can leave files unscanned/blocked and is not a total cost ceiling.
6. Select **Review + create**, inspect validation and charges, then **Create**.
   Azure deploys the native Windows app/plan, private Blob/Table infrastructure
   and IAM, installs release `v3.0.0/app.zip` with the ARM **ZipDeploy** extension,
   then configures the authenticated Event Grid subscription and Defender.
   There are no deployment-script containers or locally executed scripts.
7. Open **Deployment > Outputs > appUrl**. Have the network team establish and
   verify relay connectivity. Complete **section 5, Acceptance before customer
   use**, including a received OTP, genuine scan results, and WebJob execution.
   An infrastructure success or healthy website does not prove email delivery.

The portal collects passwords as secure strings. Do not put credentials in the
button URL or a parameter file checked into Git. The deployment identity needs
permission to create resources **and role assignments** (for example, Owner, or
Contributor plus Role Based Access Control Administrator at the required scope).
Required providers must be registered; subscription policy and regional quota
can block deployment. Read the error rather than disabling storage privacy.

The public template is compiled from `infra/oneclick.bicep`, reusing both existing
Bicep modules. Its nested deployments are self-contained; the only downloaded
application artifact is the versioned public release ZIP. The release includes a
SHA-256 checksum for review; ARM ZipDeploy does not itself enforce that checksum.
Customers who cannot download GitHub release assets need an approved internal
artifact mirror and a reviewed template change.

For code updates, follow section 6 rather than rerunning the whole template.
Redeploying with a newly generated webhook key briefly rotates event
authentication. The template creates a new network; it deliberately does not
alter a shared corporate VNet, DNS service, VPN, or relay.

Maintainers regenerate `azuredeploy.json` with `scripts\build-template.ps1` after
editing its Bicep sources, and publish a tested, versioned `app.zip` release before
changing the pinned package URL. Do not commit generated secrets or app ZIPs.

Validation performed: the complete ARM template was validated and deployed
against the existing v2 pilot in Azure, including public-release ZIP retrieval,
Defender webhook setup, live managed-identity Blob/Table operations through
private endpoints, a genuine clean scan result, and successful scheduled-job
cleanup. Customer relay delivery and customer-specific network/policy/quota
conditions still require acceptance in the customer's environment.

## 1. Prerequisites and decisions

| Obtain from | Required decision |
|---|---|
| Cloud team | Subscription, approved region, naming/tags/budget, allowed Windows B1 or larger plan, resource-creation permissions |
| Identity/security | Owner or Contributor plus an approved role-assignment role; approval for system-assigned identity's Blob account and OTP table data roles |
| Network team | Non-overlapping VNet CIDR and dedicated integration/PE subnets; routes, private DNS, NSGs, and required Azure egress |
| Messaging | Private relay FQDN/port, TLS certificate chain, approved sender, authentication or subnet allowlisting, external-recipient relay permission, quotas |
| Hybrid networking | Existing VPN/ExpressRoute/peering and return routes if the relay is on premises or in another network; DNS forwarding if needed |
| Records/business | Program owners, recipients, 1-365 day retention/deletion approval, recovery conflict resolution, bootstrap administrator |
| Release team | Azure CLI with Bicep, Node.js 22, PowerShell 7.4+, approved source version and secure deployment workstation |

The template's examples are `10.40.0.0/16`, `snet-appservice`
`10.40.0.0/26` delegated to `Microsoft.Web/serverFarms`, and `snet-pe`
`10.40.1.0/27`. Replace them with approved ranges. The `/26` reserves scaling
headroom. The template creates a new VNet; **it does not establish routes,
peering, a VPN, or DNS forwarding to your private SMTP relay**. Configure those
with your network team before sending OTPs. Do not substitute an internet relay.

App Service's integration subnet is the source network for private relay
traffic, not the public web-app outbound IP list. For a relay restricted by
source network, approve the integration subnet and its routing. Use port **587**
with STARTTLS or **465** with implicit TLS. Port 25 is subject to Azure and
subscription restrictions and is not the recommended baseline.
Never disable certificate validation to use a private CA; deploy its approved
CA chain and configure `NODE_EXTRA_CA_CERTS` for both the app and WebJob as needed.
Ensure the certificate matches the relay hostname.

Windows App Service is available in West US subject to subscription, SKU,
policy, and capacity checks. This design does not depend on SWA's region list.
Private DNS resources have Global location; do not infer strict regional
residency from the resource group's location.

## 2. Sign in and register providers

```powershell
az login
$subscription = '<your-subscription-id>'
az account set --subscription $subscription
foreach ($provider in 'Microsoft.Web','Microsoft.Storage','Microsoft.Network',
                       'Microsoft.EventGrid','Microsoft.Security') {
  az provider register --namespace $provider --wait
}
```

Do not copy the original demo's subscription, names, email addresses, or keys.
Use a unique lowercase alphanumeric prefix of 3-16 characters.

## 3. Provision, package, and publish

```powershell
# Only for an authenticated relay. Omit these two parameters for an approved
# subnet-allowlisted relay; TLS remains mandatory in either case.
$smtpPassword = Read-Host 'SMTP password' -AsSecureString
.\scripts\deploy.ps1 `
  -Subscription $subscription `
  -ResourceGroup 'RG_SecureUploadV2' `
  -NamePrefix '<unique-lowercase-prefix>' `
  -Location 'westus' `
  -SmtpHost '<private-relay-fqdn>' `
  -SmtpPort 587 `
  -SmtpFrom '<approved-sender-address>' `
  -SmtpUser '<relay-username>' `
  -SmtpPassword $smtpPassword `
  -AdminEmails '<bootstrap-administrator-email>' `
  -VnetCidr '<approved-vnet-cidr>' `
  -AppSubnetCidr '<approved-integration-subnet-cidr>' `
  -PrivateEndpointSubnetCidr '<approved-private-endpoint-subnet-cidr>'
```

The script:

1. Creates the resource group, B1 Windows plan, App Service with system identity,
   VNet integration/Always On/HTTPS, storage, six private Blob containers,
   `OtpChallenges` table, Blob and Table private endpoints and private DNS,
   Event Grid custom topic, and scoped data-role assignments using `infra/main.bicep`.
2. Generates a random 256-bit webhook secret and configures it as an encrypted
   App Service setting. SMTP credentials are optional secure template parameters.
   Secret values go through a temporary local parameter file, deleted in
   `finally`; run on a trusted encrypted workstation with controlled temp access.
   Do not capture deployment traces or commit parameter files. Organizations
   requiring a dedicated secret store can use approved Key Vault references.
3. Creates `artifacts/app.zip` with production Node dependencies, static UI in
   `public`, API, `web.config`, and `App_Data/jobs/triggered/cleanup`.
4. Publishes with Azure CLI's Microsoft Entra deployment authorization. FTP
   and SCM **basic** publishing credentials remain disabled.
5. Waits for version `3.0.0` at `/api/health`.
6. Uses **a separate template**, `infra/integrations.bicep`, to validate the
   authenticated webhook and enable Defender for Storage account-level on-upload
   scanning. This avoids creating a webhook against an unpublished application
   and avoids redeploying/restarting the site during subscription validation.

Health does not verify storage or SMTP. If the script stops, inspect the error;
never disable a scan gate to complete a deployment. Role propagation may take
several minutes. The script creates resources that cost money; it does not
automatically delete them on failure.

**Provisioning again:** the script generates a new webhook secret each run and
updates the matching subscription during phase 2. This can temporarily interrupt
event delivery. For an application-only update, use `package.ps1` and
`az webapp deploy` instead of re-running infrastructure. Coordinate secret
rotation and verify retried event delivery. Existing OTP/session records are not
an automatic migration path from the previous architecture.

## 4. Portal configuration and verification

### App Service

- Open the new app > Configuration / Environment variables. Verify the settings
  below. Protect secret values; do not take screenshots containing them.
- General settings: built-in Node 22, 64-bit, **Always On**, HTTPS-only,
  TLS 1.2+, and a healthy `/api/health`.
- Networking > VNet integration: `snet-appservice`; route outbound traffic through
  the VNet. Private DNS resolves **both** `*.blob.core.windows.net` and
  `*.table.core.windows.net` to the respective private endpoints.
- VNet integration is outbound only. The public website and event webhook
  remain accessible over HTTPS; the application authenticates users/events.
- WebJobs > `cleanup`: triggered/scheduled, CRON **`0 0 * * * *`** (six fields,
  hourly UTC). Inspect settings and run history. Do not configure this as the
  five-field Container Apps CRON from the old solution.
- Logs: application failures and HTTP logs use bounded App Service filesystem
  logging as a starting point; route approved telemetry to central monitoring
  for production. Do not log OTPs, bearer tokens, mail bodies, or file contents.

| Setting | Meaning |
|---|---|
| `STORAGE_ACCOUNT_NAME` | Your storage account name, not a connection string |
| `OTP_TABLE_NAME` | `OtpChallenges` |
| `ALLOWED_ORIGIN`, `PORTAL_URL` | Exact same App Service HTTPS origin, without trailing slash |
| `INTERNAL_ADMIN_EMAILS` | Comma-separated bootstrap administrators |
| `SMTP_HOST`, `SMTP_PORT` | Private relay FQDN and 587/465 |
| `SMTP_FROM` | Approved sender address |
| `SMTP_USER`, `SMTP_PASSWORD` | Both set for authenticated SMTP, otherwise both empty |
| `DEFENDER_TOPIC_ID` | Full Event Grid topic resource ID |
| `DEFENDER_EVENT_KEY` | Generated shared secret, never a URL parameter |
| `WEBSITE_NODE_DEFAULT_VERSION` | `~22` for this Windows Node/iisnode package |
| `WEBSITE_RUN_FROM_PACKAGE` | `1`, immutable package content |

The app and WebJob use the site's **system-assigned identity**: do not copy an
old `AZURE_CLIENT_ID`. The backend still accepts that optional variable only
for an explicitly chosen user-assigned-identity configuration.

### Storage and IAM

- Standard Hot LRS; public network disabled, public Blob access disabled,
  shared keys disabled, secure transfer required.
- Blob containers: `sheriff`, `public-health`, `corrections`, `status`, `auth`,
  `config`; all private. OTP correlation is in the **Table** named `OtpChallenges`.
- Site identity: **Storage Blob Data Contributor** on the account and
  **Storage Table Data Contributor** on the OTP table. There is no registry,
  job-operator, or ACS permission.
- Private endpoints for Blob **and Table**, both Approved, correct A records
  and VNet DNS links. A Blob-only endpoint does not enable Table access.
- Records-approved soft delete, versioning, and backup decisions must match
  the required payload-deletion semantics.
- Inspect storage data only from an approved private-network administrator
  workstation with its own data permissions. Portal management access alone
  does not give a browser a private route.

### Defender and Event Grid

- Defender account override enabled; on-upload malware scanning enabled;
  starting scan cap **100 GB/month**; sensitive-data discovery off.
- Exclude only `auth/`, `config/`, `status/` from **Blob** scanning.
  **Do not exclude the departmental containers.** Defender does not scan OTP
  table entities. Do not carry over quarantine exclusions from the old design.
- Blob result tags enabled for diagnosis; automatic malware soft deletion off.
  The application owns malicious-result deletion.
- Topic in the storage region; Event Grid Schema; expected publisher access.
- Subscription: only `Microsoft.Security.MalwareScanningResult`, HTTPS
  `https://<app-host>/api/events/defender`, static header `X-Defender-Key`,
  **Is secret**, matching the app setting. Verify provisioning succeeds.
- Defender creates/manages its own scanner access and resources. Preserve and
  verify the documented service access; the application's private endpoint does
  not itself establish Defender's managed-service access. Do not open storage
  to all networks when diagnosing a pending scan.

## 5. Acceptance before customer use

1. Open the site; confirm the custom UI loads. Request and receive a real OTP
   through the private relay. Check Table data securely for the correlated
   normalized email, hashed challenge, ten-minute expiry, attempt/used fields.
   A relay acceptance response is not proof of mailbox delivery.
2. Verify wrong, expired, used, and throttled codes fail. Confirm logout and
   eight-hour session expiry. OTP rows are purged after the expiry plus a
   24-hour safety interval, on the next successful job; Azure Table Storage
   has no automatic TTL configured here.
3. As bootstrap admin, create programs/recipients for all departments. Sign in
   with separate public, recipient, non-recipient, and cross-department test users.
4. Upload a benign file larger than 8 MiB and representative large files.
   Observe `awaiting_defender`; retrieval must remain blocked until a **genuine**
   matching clean event. Check final-file integrity after retrieval.
5. In an approved test, use EICAR; verify Defender marks malicious and the app
   deletes the file. Verify missing/error/not-scanned results never release.
   No separate ClamAV pass is expected.
6. Verify notification inbox receipt, recipient-only retrieval, completed
   download deletion, repeated retrieval denial, changed-ETag denial, and
   interrupted download retry. Never inject fake clean events for acceptance.
7. Test a one-day retention program through actual expiry. API denial must be
   immediate; after the next successful hourly WebJob verify expired/abandoned
   payloads are removed, OTP/session housekeeping works, and logs show success.
8. Configure budget, failed WebJob, pending scan, Event Grid delivery-failure,
   SMTP rejection/delivery, and Defender cap alerts. A budget/cap is not a total
   spending limit. Record incomplete tests and obtain business/security approval.

## 6. Changes and cleanup

Build and publish code-only updates:

```powershell
.\scripts\package.ps1
az webapp deploy --resource-group '<your-rg>' --name '<your-app>' `
  --src-path .\artifacts\app.zip --type zip
```

Read [cleanup alternatives](docs/cleanup.md). The included WebJob shares the app
plan; if it is disabled or fails, expiry still denies API access, but storage
and stale-state cleanup lag. Monitor and reconcile failures.

Delete only the dedicated pilot group after confirming it contains no shared
services or retained records, following your organization's approved process.
Do not delete shared DNS, relay, VPN, network, or monitoring resources.

## References

- [App Service scheduled WebJobs](https://learn.microsoft.com/en-us/azure/app-service/tutorial-webjobs)
- [App Service VNet integration](https://learn.microsoft.com/en-us/azure/app-service/overview-vnet-integration)
- [Outbound SMTP restrictions](https://learn.microsoft.com/en-us/troubleshoot/azure/virtual-network/troubleshoot-outbound-smtp-connectivity)
- [Defender on-upload scanning](https://learn.microsoft.com/en-us/azure/defender-for-cloud/on-upload-malware-scanning)
- [Malware scanning limits](https://learn.microsoft.com/en-us/azure/defender-for-cloud/introduction-malware-scanning)
- [Azure Table Storage SDK](https://learn.microsoft.com/en-us/javascript/api/overview/azure/data-tables-readme)
