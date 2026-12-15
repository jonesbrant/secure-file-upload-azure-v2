targetScope = 'resourceGroup'

param location string = resourceGroup().location
@description('Globally unique lowercase letters and digits, 3-16 characters.')
@minLength(3)
@maxLength(16)
param namePrefix string
param smtpHost string
param smtpFrom string
param smtpPort int = 587
param smtpUser string = ''
@secure()
param smtpPassword string = ''
param adminEmails string
@secure()
@minLength(32)
param defenderEventKey string
param vnetCidr string = '10.40.0.0/16'
param appSubnetCidr string = '10.40.0.0/26'
param privateEndpointSubnetCidr string = '10.40.1.0/27'

var storageName = '${namePrefix}st'
var containers = ['sheriff', 'public-health', 'corrections', 'status', 'auth', 'config']
var blobRole = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'ba92f5b4-2d11-453d-a403-e96b0029c9fe')
var tableRole = subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '0a9a7e1f-b9d0-4cc4-a60d-0319b160aaa3')

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: '${namePrefix}-vnet'
  location: location
  properties: {
    addressSpace: { addressPrefixes: [vnetCidr] }
    subnets: [
      {
        name: 'snet-appservice'
        properties: {
          addressPrefix: appSubnetCidr
          delegations: [
            { name: 'appservice', properties: { serviceName: 'Microsoft.Web/serverFarms' } }
          ]
        }
      }
      {
        name: 'snet-pe'
        properties: { addressPrefix: privateEndpointSubnetCidr, privateEndpointNetworkPolicies: 'Disabled' }
      }
    ]
  }
}

resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: storageName
  location: location
  kind: 'StorageV2'
  sku: { name: 'Standard_LRS' }
  properties: {
    accessTier: 'Hot'
    allowBlobPublicAccess: false
    allowSharedKeyAccess: false
    supportsHttpsTrafficOnly: true
    minimumTlsVersion: 'TLS1_2'
    publicNetworkAccess: 'Disabled'
    networkAcls: { defaultAction: 'Deny', bypass: 'AzureServices' }
  }
}
resource blobService 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: storage
  name: 'default'
  properties: {
    deleteRetentionPolicy: { enabled: false }
    containerDeleteRetentionPolicy: { enabled: false }
    isVersioningEnabled: false
  }
}
resource blobContainers 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = [
  for name in containers: {
    parent: blobService
    name: name
    properties: { publicAccess: 'None' }
  }
]
resource tableService 'Microsoft.Storage/storageAccounts/tableServices@2023-05-01' = {
  parent: storage
  name: 'default'
  properties: {}
}
resource otpTable 'Microsoft.Storage/storageAccounts/tableServices/tables@2023-05-01' = {
  parent: tableService
  name: 'OtpChallenges'
  properties: {}
}
resource dns 'Microsoft.Network/privateDnsZones@2020-06-01' = [
  for service in ['blob', 'table']: {
    name: 'privatelink.${service}.core.windows.net'
    location: 'global'
  }
]
resource links 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2020-06-01' = [
  for (service, i) in ['blob', 'table']: {
    parent: dns[i]
    name: '${namePrefix}-${service}'
    location: 'global'
    properties: { virtualNetwork: { id: vnet.id }, registrationEnabled: false }
  }
]
resource endpoints 'Microsoft.Network/privateEndpoints@2024-05-01' = [
  for service in ['blob', 'table']: {
    name: '${namePrefix}-pe-${service}'
    location: location
    properties: {
      subnet: { id: '${vnet.id}/subnets/snet-pe' }
      privateLinkServiceConnections: [
        {
          name: service
          properties: { privateLinkServiceId: storage.id, groupIds: [service] }
        }
      ]
    }
  }
]
resource zoneGroups 'Microsoft.Network/privateEndpoints/privateDnsZoneGroups@2024-05-01' = [
  for (service, i) in ['blob', 'table']: {
    parent: endpoints[i]
    name: 'default'
    properties: {
      privateDnsZoneConfigs: [
        { name: service, properties: { privateDnsZoneId: dns[i].id } }
      ]
    }
  }
]

resource plan 'Microsoft.Web/serverfarms@2024-04-01' = {
  name: '${namePrefix}-plan'
  location: location
  kind: 'app'
  sku: { name: 'B1', tier: 'Basic', capacity: 1 }
  properties: { reserved: false }
}
resource web 'Microsoft.Web/sites@2024-04-01' = {
  name: '${namePrefix}-web'
  location: location
  kind: 'app'
  identity: { type: 'SystemAssigned' }
  properties: {
    serverFarmId: plan.id
    httpsOnly: true
    virtualNetworkSubnetId: '${vnet.id}/subnets/snet-appservice'
    vnetRouteAllEnabled: true
    siteConfig: {
      alwaysOn: true
      use32BitWorkerProcess: false
      ftpsState: 'Disabled'
      minTlsVersion: '1.2'
      scmMinTlsVersion: '1.2'
      healthCheckPath: '/api/health'
      http20Enabled: true
    }
  }
}
resource appsettings 'Microsoft.Web/sites/config@2024-04-01' = {
  parent: web
  name: 'appsettings'
  properties: {
    WEBSITE_NODE_DEFAULT_VERSION: '~22'
    WEBSITE_RUN_FROM_PACKAGE: '1'
    SCM_DO_BUILD_DURING_DEPLOYMENT: 'false'
    STORAGE_ACCOUNT_NAME: storage.name
    OTP_TABLE_NAME: otpTable.name
    ALLOWED_ORIGIN: 'https://${web.properties.defaultHostName}'
    PORTAL_URL: 'https://${web.properties.defaultHostName}'
    INTERNAL_ADMIN_EMAILS: adminEmails
    SMTP_HOST: smtpHost
    SMTP_PORT: string(smtpPort)
    SMTP_FROM: smtpFrom
    SMTP_USER: smtpUser
    SMTP_PASSWORD: smtpPassword
    DEFENDER_EVENT_KEY: defenderEventKey
    DEFENDER_TOPIC_ID: topic.id
  }
}
resource ftpAuth 'Microsoft.Web/sites/basicPublishingCredentialsPolicies@2024-04-01' = {
  parent: web
  name: 'ftp'
  properties: { allow: false }
}
resource scmAuth 'Microsoft.Web/sites/basicPublishingCredentialsPolicies@2024-04-01' = {
  parent: web
  name: 'scm'
  properties: { allow: false }
}
resource logs 'Microsoft.Web/sites/config@2024-04-01' = {
  parent: web
  name: 'logs'
  properties: {
    applicationLogs: { fileSystem: { level: 'Information' } }
    httpLogs: { fileSystem: { enabled: true, retentionInDays: 7, retentionInMb: 35 } }
  }
}
resource blobAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(storage.id, web.id, blobRole)
  scope: storage
  properties: { roleDefinitionId: blobRole, principalId: web.identity.principalId, principalType: 'ServicePrincipal' }
}
resource tableAccess 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(otpTable.id, web.id, tableRole)
  scope: otpTable
  properties: { roleDefinitionId: tableRole, principalId: web.identity.principalId, principalType: 'ServicePrincipal' }
}
resource topic 'Microsoft.EventGrid/topics@2025-02-15' = {
  name: '${namePrefix}-scan-results'
  location: location
  properties: {
    inputSchema: 'EventGridSchema'
    publicNetworkAccess: 'Enabled'
    minimumTlsVersionAllowed: '1.2'
  }
}
output appName string = web.name
output appUrl string = 'https://${web.properties.defaultHostName}'
output storageAccount string = storage.name
output otpTableName string = otpTable.name
