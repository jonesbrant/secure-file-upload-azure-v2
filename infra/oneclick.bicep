targetScope = 'resourceGroup'

@description('Azure region with Windows Basic B1 App Service quota and Defender for Storage support.')
param location string = resourceGroup().location

@description('Globally unique lowercase alphanumeric prefix, 3-16 characters. The generated default is recommended.')
@minLength(3)
@maxLength(16)
param namePrefix string = 'fu${uniqueString(resourceGroup().id)}'

@description('Private SMTP relay FQDN. Private routing and DNS from the new VNet must be configured by your network team.')
@minLength(1)
param smtpHost string

@description('Sender email address approved by your SMTP relay administrator.')
@minLength(3)
param smtpFrom string

@description('Bootstrap portal administrator email address, or a comma-separated list.')
@minLength(3)
param adminEmails string

@description('587 uses required STARTTLS; 465 uses implicit TLS. Other ports require STARTTLS.')
@minValue(1)
@maxValue(65535)
param smtpPort int = 587

@description('Optional SMTP authentication username. Leave both credentials empty for an approved subnet-allowlisted relay.')
param smtpUser string = ''

@secure()
@description('SMTP password, if authentication is required. Never place a real password in source control.')
param smtpPassword string = ''

@description('New VNet range. Obtain an approved, non-overlapping CIDR from your network team.')
param vnetCidr string = '10.40.0.0/16'

@description('Dedicated App Service integration subnet within the VNet; /26 is recommended.')
param appSubnetCidr string = '10.40.0.0/26'

@description('Dedicated private-endpoint subnet within the VNet.')
param privateEndpointSubnetCidr string = '10.40.1.0/27'

@description('Defender on-upload scan cap in GB/month. A cap is not a total spending limit. Unscanned files remain blocked.')
@minValue(1)
param defenderScanCapGB int = 100

@secure()
@description('Automatically generated webhook authentication secret. Keep the generated default. Redeployment rotates it unless you provide the existing value.')
@minLength(32)
param defenderEventKey string = '${newGuid()}${newGuid()}'

module infrastructure './main.bicep' = {
  name: 'secure-upload-infrastructure'
  params: {
    location: location
    namePrefix: namePrefix
    smtpHost: smtpHost
    smtpFrom: smtpFrom
    smtpPort: smtpPort
    smtpUser: smtpUser
    smtpPassword: smtpPassword
    adminEmails: adminEmails
    defenderEventKey: defenderEventKey
    vnetCidr: vnetCidr
    appSubnetCidr: appSubnetCidr
    privateEndpointSubnetCidr: privateEndpointSubnetCidr
  }
}

resource app 'Microsoft.Web/sites@2024-04-01' existing = {
  name: '${namePrefix}-web'
}

// ARM waits for ZIP deployment before Event Grid validates the running webhook.
resource package 'Microsoft.Web/sites/extensions@2024-04-01' = {
  parent: app
  // ZipDeploy is documented by Azure but omitted from the Bicep name enum.
  #disable-next-line BCP088
  name: 'ZipDeploy'
  properties: {
    packageUri: 'https://github.com/jonesbrant/secure-file-upload-azure-v2/releases/download/v3.0.0/app.zip'
  }
  dependsOn: [infrastructure]
}

module integrations './integrations.bicep' = {
  name: 'secure-upload-defender'
  params: {
    namePrefix: namePrefix
    defenderEventKey: defenderEventKey
    defenderScanCapGB: defenderScanCapGB
  }
  dependsOn: [package]
}

output appUrl string = infrastructure.outputs.appUrl
output appName string = infrastructure.outputs.appName
output storageAccount string = infrastructure.outputs.storageAccount
output otpTableName string = infrastructure.outputs.otpTableName
output nextSteps string = 'Verify private SMTP DNS/routes and mailbox delivery, configure programs, and complete the acceptance checklist in DEPLOY.md.'
