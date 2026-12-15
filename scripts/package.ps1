param([string]$OutputPath = (Join-Path $PSScriptRoot '..\artifacts\app.zip'))
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$temporary = Join-Path ([IO.Path]::GetTempPath()) ('secure-upload-package-' + [guid]::NewGuid())
$archive = Join-Path ([IO.Path]::GetTempPath()) ('secure-upload-' + [guid]::NewGuid() + '.zip')
New-Item -ItemType Directory -Path $temporary | Out-Null
try {
  foreach ($name in @('package.json','package-lock.json','server.js','portal.js','services.js','maintenance.js')) {
    Copy-Item -LiteralPath (Join-Path $root "api\$name") -Destination $temporary
  }
  Copy-Item -LiteralPath (Join-Path $root 'frontend') -Destination (Join-Path $temporary 'public') -Recurse
  $job = Join-Path $temporary 'App_Data\jobs\triggered\cleanup'
  New-Item -ItemType Directory -Path $job -Force | Out-Null
  Copy-Item -Path (Join-Path $root 'webjob\*') -Destination $job
  $launcher = Join-Path $job 'run.sh'
  [IO.File]::WriteAllText($launcher, [IO.File]::ReadAllText($launcher).Replace("`r`n", "`n"),
    [Text.UTF8Encoding]::new($false))
  Push-Location $temporary
  try {
    npm ci --omit=dev --ignore-scripts --no-audit
    if ($LASTEXITCODE -ne 0) { throw 'Dependency installation failed.' }
  } finally { Pop-Location }
  $destination = [IO.Path]::GetFullPath($OutputPath)
  New-Item -ItemType Directory -Path (Split-Path $destination -Parent) -Force | Out-Null
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  [IO.Compression.ZipFile]::CreateFromDirectory($temporary, $archive)
  $zip = [IO.Compression.ZipFile]::Open($archive, [IO.Compression.ZipArchiveMode]::Update)
  try {
    $zip.GetEntry('App_Data/jobs/triggered/cleanup/run.sh').ExternalAttributes = [Convert]::ToInt32('81ED0000', 16)
  } finally { $zip.Dispose() }
  Move-Item -LiteralPath $archive -Destination $destination -Force
  Write-Output $destination
} finally {
  # Only the unique staging directory created above is removed.
  Remove-Item -LiteralPath $temporary -Recurse -Force
  Remove-Item -LiteralPath $archive -Force -ErrorAction SilentlyContinue
}
