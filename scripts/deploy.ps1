param(
  [Parameter(Mandatory)][string]$Subscription,
  [Parameter(Mandatory)][string]$ResourceGroup,
  [Parameter(Mandatory)][ValidatePattern('^[a-z0-9]{3,16}$')][string]$NamePrefix,
  [Parameter(Mandatory)][string]$SmtpHost,
  [Parameter(Mandatory)][string]$SmtpFrom,
  [Parameter(Mandatory)][string]$AdminEmails,
  [string]$Location = 'westus',
  [int]$SmtpPort = 587,
  [string]$SmtpUser = '',
  [SecureString]$SmtpPassword,
  [string]$VnetCidr = '10.40.0.0/16',
  [string]$AppSubnetCidr = '10.40.0.0/26',
  [string]$PrivateEndpointSubnetCidr = '10.40.1.0/27'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
function Invoke-Azure([string[]]$Arguments) {
  $output = & az @Arguments --subscription $Subscription --only-show-errors --output json
  if ($LASTEXITCODE -ne 0) { throw 'Azure operation failed. Review the preceding Azure error.' }
  if ($output) { return ($output | ConvertFrom-Json) }
}
$parameterFile = Join-Path ([IO.Path]::GetTempPath()) ('secure-upload-params-' + [guid]::NewGuid() + '.json')
try {
  $parameters = @{
    location = @{value=$Location}; namePrefix = @{value=$NamePrefix}
    smtpHost = @{value=$SmtpHost}; smtpFrom = @{value=$SmtpFrom}; smtpPort = @{value=$SmtpPort}
    smtpUser = @{value=$SmtpUser}; smtpPassword = @{value=''}; adminEmails = @{value=$AdminEmails}
    defenderEventKey = @{value=[Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))}
    vnetCidr = @{value=$VnetCidr}; appSubnetCidr = @{value=$AppSubnetCidr}
    privateEndpointSubnetCidr = @{value=$PrivateEndpointSubnetCidr}
  }
  if ($SmtpPassword) {
    $parameters.smtpPassword.value = [Net.NetworkCredential]::new('', $SmtpPassword).Password
  }
  Invoke-Azure @('group','create','--name',$ResourceGroup,'--location',$Location) | Out-Null
  function Deploy-Infrastructure {
    @{parameters=$parameters} | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $parameterFile
    Invoke-Azure @('deployment','group','create','--resource-group',$ResourceGroup,'--name',"$NamePrefix-appservice",
      '--template-file',(Join-Path $root 'infra\main.bicep'),'--parameters',"@$parameterFile")
  }
  $deployment = Deploy-Infrastructure
  $app = $deployment.properties.outputs.appName.value
  $url = $deployment.properties.outputs.appUrl.value
  & (Join-Path $PSScriptRoot 'package.ps1') | Out-Host
  Invoke-Azure @('webapp','deploy','--resource-group',$ResourceGroup,'--name',$app,
    '--src-path',(Join-Path $root 'artifacts\app.zip'),'--type','zip') | Out-Null
  $healthy = $false
  for ($i=0; $i -lt 24; $i++) {
    try {
      $health = Invoke-RestMethod "$url/api/health" -TimeoutSec 30
      if ($health.ok -and $health.version -eq '3.0.0') { $healthy = $true; break }
    } catch {}
    Start-Sleep 10
  }
  if (!$healthy) { throw 'App did not become healthy. Defender integration has not been enabled.' }
  @{parameters=@{namePrefix=$parameters.namePrefix; defenderEventKey=$parameters.defenderEventKey}} |
    ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $parameterFile
  Invoke-Azure @('deployment','group','create','--resource-group',$ResourceGroup,'--name',"$NamePrefix-integrations",
    '--template-file',(Join-Path $root 'infra\integrations.bicep'),'--parameters',"@$parameterFile") | Out-Null
  Write-Output "Published to $url. Complete real SMTP/OTP, Defender and retention acceptance before customer use."
} finally {
  Remove-Item -LiteralPath $parameterFile -Force -ErrorAction SilentlyContinue
}
