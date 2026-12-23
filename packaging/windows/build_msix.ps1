# Packages a release build of Kapy Notes as an MSIX for the Microsoft Store.
#
#   flutter build windows --release --build-name 1.35.49 --build-number 91 ...
#   powershell -NoProfile -ExecutionPolicy Bypass -File packaging\windows\stage_vc_runtime.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File packaging\windows\build_msix.ps1 -Version 1.35.49
#
# Output: build\msix\KapyNotes-<version>-store.msix, unsigned. Partner Center
# signs what it accepts, so the Store upload needs no certificate; a copy to
# install by hand has to be signed first (tool/ci/windows_msix_check.ps1 does
# that with a throwaway certificate).
#
# The identity comes from packaging\windows\msix\StoreIdentity.psd1. With its
# placeholders still in, the package is for testing only and this says so.
param(
  [Parameter(Mandatory = $true)] [string] $Version,
  [string] $SourceDir = 'build\windows\x64\runner\Release',
  [string] $OutDir = 'build\msix',
  [string] $Identity = 'packaging\windows\msix\StoreIdentity.psd1'
)
$ErrorActionPreference = 'Stop'

# The Store wants four parts with the last one 0, which it keeps for itself,
# and each part at most 65535.
if ($Version -notmatch '^\d+\.\d+\.\d+$') {
  throw "Version must look like 1.35.49, not '$Version'"
}
foreach ($part in $Version.Split('.')) {
  if ([int]$part -gt 65535) { throw "Version part $part is above 65535" }
}
$packageVersion = "$Version.0"

$id = Import-PowerShellDataFile $Identity
foreach ($key in 'IdentityName', 'Publisher', 'PublisherDisplayName', 'StoreAppId') {
  if (-not $id[$key]) { throw "$Identity has no $key" }
}
if ($id.IdentityName -notmatch '^[A-Za-z0-9.-]{3,50}$') {
  throw "IdentityName '$($id.IdentityName)' is not a package name"
}
if ($id.Publisher -notmatch '^CN=') {
  throw "Publisher '$($id.Publisher)' must start with CN="
}
$placeholder = ($id.Values | Where-Object { "$_" -match 'PLACEHOLDER' }).Count -gt 0

# The Windows SDK's packaging tools, newest first.
function Find-SdkTool($name) {
  $tool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\$name" -ErrorAction SilentlyContinue |
    Sort-Object { [version]$_.Directory.Parent.Name } -Descending |
    Select-Object -First 1
  if (-not $tool) { throw "$name not found in the Windows SDK" }
  $tool.FullName
}
$makeappx = Find-SdkTool 'makeappx.exe'
$makepri = Find-SdkTool 'makepri.exe'

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$source = Resolve-Path (Join-Path $root $SourceDir)
$out = Join-Path $root $OutDir
$stage = Join-Path $out 'stage'
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force -Path $stage | Out-Null

# What setup.exe installs, the same way (packaging\windows\kapynotes.iss):
# the build with its app-local Visual C++ runtime and PDFium, which must be
# there, and without the Intel NPU stack the app never loads. Keep the two
# lists together.
foreach ($required in 'kapy_notes.exe', 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll', 'pdfium.dll') {
  if (-not (Test-Path (Join-Path $source $required))) {
    throw "$required is missing from $source; run stage_vc_runtime.ps1 after the build"
  }
}
$excluded = 'openvino*.dll', 'tbb*.dll', 'LiteRtDispatch.dll'
Get-ChildItem $source -Recurse -File | ForEach-Object {
  $name = $_.Name
  if ($excluded | Where-Object { $name -like $_ }) { return }
  $relative = $_.FullName.Substring($source.Path.Length).TrimStart('\')
  $target = Join-Path $stage $relative
  New-Item -ItemType Directory -Force -Path (Split-Path $target) | Out-Null
  Copy-Item $_.FullName $target
}

$msix = Join-Path $PSScriptRoot 'msix'
Copy-Item (Join-Path $msix 'Assets') (Join-Path $stage 'Assets') -Recurse

function Escape-Xml($value) { [System.Security.SecurityElement]::Escape("$value") }
$manifest = (Get-Content (Join-Path $msix 'AppxManifest.xml') -Raw).
  Replace('{{IDENTITY_NAME}}', (Escape-Xml $id.IdentityName)).
  Replace('{{PUBLISHER}}', (Escape-Xml $id.Publisher)).
  Replace('{{PUBLISHER_DISPLAY_NAME}}', (Escape-Xml $id.PublisherDisplayName)).
  Replace('{{VERSION}}', $packageVersion)
if ($manifest -match '\{\{') { throw 'AppxManifest.xml has a value nothing filled in' }
[xml]$manifest | Out-Null
[System.IO.File]::WriteAllText((Join-Path $stage 'AppxManifest.xml'), $manifest, (New-Object System.Text.UTF8Encoding $false))

# The resource index, which is how Windows picks the tile and icon sizes in
# Assets for each scale and for the taskbar.
$priConfig = Join-Path $out 'priconfig.xml'
& $makepri createconfig /cf $priConfig /dq en-US /o | Out-Null
if ($LASTEXITCODE -ne 0) { throw "makepri createconfig failed ($LASTEXITCODE)" }
& $makepri new /pr $stage /cf $priConfig /mn (Join-Path $stage 'AppxManifest.xml') /of (Join-Path $stage 'resources.pri') /o
if ($LASTEXITCODE -ne 0) { throw "makepri new failed ($LASTEXITCODE)" }

$package = Join-Path $out "KapyNotes-$Version-store.msix"
& $makeappx pack /d $stage /p $package /o
if ($LASTEXITCODE -ne 0) { throw "makeappx pack failed ($LASTEXITCODE)" }

Write-Host "Packaged $package as $($id.IdentityName) $packageVersion"
if ($placeholder) {
  Write-Warning 'TEST ONLY: StoreIdentity.psd1 still has placeholders, so Partner Center will refuse this package.'
}
