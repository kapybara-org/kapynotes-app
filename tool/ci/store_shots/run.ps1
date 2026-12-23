# Installs a Store MSIX of Kapy Notes on a Windows runner and takes the Store
# listing's screenshots from it (shots.py): a 1920 x 1080 display at 150%
# (windows_mixed_scale.ps1), the package signed with a throwaway certificate
# only this runner trusts, and the clock set to the afternoon of Wed 9 Dec 2026,
# two days before the sample library's Lisbon trip, so every word in it still
# reads true. The clock is put back before the job ends.
#
#   pwsh tool/ci/store_shots/run.ps1 -Msix <path to .msix> [-Out build/store-shots]
param(
  [Parameter(Mandatory)] [string] $Msix,
  [string] $Out = 'build\store-shots',
  [string] $Only = '',
  [string] $Set = 'store'
)
$ErrorActionPreference = 'Stop'

if ($env:CI -ne 'true') {
  Write-Error 'run.ps1 is for CI runners: it installs a display driver, trusts a test certificate and replaces the app''s data.'
  exit 2
}

$root = (Resolve-Path "$PSScriptRoot\..\..\..").Path
Set-Location $root

& "$root\tool\ci\windows_mixed_scale.ps1"

$id = Import-PowerShellDataFile packaging\windows\msix\StoreIdentity.psd1
$work = Join-Path $env:RUNNER_TEMP 'store-shots'
New-Item -ItemType Directory -Force -Path $work | Out-Null
$signtool = (Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\signtool.exe" |
  Sort-Object { [version]$_.Directory.Parent.Name } -Descending | Select-Object -First 1).FullName
$cert = New-SelfSignedCertificate -Type Custom -Subject $id.Publisher -KeyUsage DigitalSignature `
  -FriendlyName 'Kapy Notes store shots' -CertStoreLocation 'Cert:\CurrentUser\My' -NotBefore (Get-Date).AddDays(-60) `
  -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}')
$cer = Join-Path $work 'test.cer'
Export-Certificate -Cert $cert -FilePath $cer | Out-Null
Import-Certificate -FilePath $cer -CertStoreLocation 'Cert:\LocalMachine\TrustedPeople' | Out-Null
$signed = Join-Path $work 'store-signed.msix'
Copy-Item (Resolve-Path $Msix) $signed
& $signtool sign /fd SHA256 /sha1 $cert.Thumbprint /s My $signed | Out-Host
if ($LASTEXITCODE -ne 0) { throw 'signtool failed' }
Add-AppxPackage -Path $signed
$pkg = Get-AppxPackage -Name $id.IdentityName
Write-Host "Installed $($pkg.PackageFullName) at $($pkg.InstallLocation)"

python -m pip install --quiet pillow
$shotArgs = @('tool\ci\store_shots\shots.py', '--aumid', "$($pkg.PackageFamilyName)!KapyNotes", '--out', $Out)
if ($Only) { $shotArgs += @('--only', $Only) }
$shotArgs += @('--set', $Set)

$realNow = Get-Date
$clock = [Diagnostics.Stopwatch]::StartNew()
# Windows Time and Hyper-V's time sync would put the clock right mid-run.
$timeServices = @('w32time', 'vmictimesync')
foreach ($name in $timeServices) { Stop-Service $name -Force -ErrorAction SilentlyContinue }
try {
  Set-Date (Get-Date -Year 2026 -Month 12 -Day 9 -Hour 14 -Minute 0 -Second 0) | Out-Null
  Write-Host "Clock: $((Get-Date).ToString('ddd d MMM yyyy HH:mm'))"
  Get-Service $timeServices -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "  $($_.Name): $($_.Status)" }
  python @shotArgs
  $code = $LASTEXITCODE
} finally {
  Set-Date ($realNow + $clock.Elapsed) | Out-Null
  foreach ($name in $timeServices) { Start-Service $name -ErrorAction SilentlyContinue }
  Write-Host "Clock back: $((Get-Date).ToUniversalTime().ToString('u'))"
}
Remove-AppxPackage -Package $pkg.PackageFullName
exit $code
