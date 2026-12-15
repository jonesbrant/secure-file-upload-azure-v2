$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
az bicep build --file (Join-Path $root 'infra\oneclick.bicep') --outfile (Join-Path $root 'azuredeploy.json')
if ($LASTEXITCODE -ne 0) { throw 'One-click template compilation failed.' }
Write-Output 'Built azuredeploy.json from infra\oneclick.bicep.'
