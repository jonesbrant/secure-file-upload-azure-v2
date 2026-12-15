targetScope = 'resourceGroup'

@minLength(3)
@maxLength(16)
param namePrefix string
@secure()
param defenderEventKey string
@minValue(1)
param defenderScanCapGB int = 2500

resource web 'Microsoft.Web/sites@2024-04-01' existing = { name: '${namePrefix}-web' }
resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' existing = { name: '${namePrefix}st' }
resource topic 'Microsoft.EventGrid/topics@2025-02-15' existing = { name: '${namePrefix}-scan-results' }

resource subscription 'Microsoft.EventGrid/eventSubscriptions@2022-06-15' = {
  name: 'defender-to-app'
  scope: topic
  properties: {
    eventDeliverySchema: 'EventGridSchema'
    filter: { includedEventTypes: ['Microsoft.Security.MalwareScanningResult'] }
    destination: {
      endpointType: 'WebHook'
      properties: {
        endpointUrl: 'https://${web.properties.defaultHostName}/api/events/defender'
        deliveryAttributeMappings: [
          { name: 'X-Defender-Key', type: 'Static', properties: { value: defenderEventKey, isSecret: true } }
        ]
      }
    }
  }
}
resource defender 'Microsoft.Security/defenderForStorageSettings@2025-06-01' = {
  scope: storage
  name: 'current'
  properties: {
    isEnabled: true
    overrideSubscriptionLevelSettings: true
    sensitiveDataDiscovery: { isEnabled: false }
    malwareScanning: {
      onUpload: {
        isEnabled: true
        capGBPerMonth: defenderScanCapGB
        filters: { excludeBlobsWithPrefix: ['auth/', 'config/', 'status/'] }
      }
      scanResultsEventGridTopicResourceId: topic.id
      blobScanResultsOptions: 'blobIndexTags'
    }
  }
  dependsOn: [subscription]
}
