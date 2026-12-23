# Installs a Store MSIX of Kapy Notes on a Windows runner and takes the Store
# listing's screenshots from it (shots.py): a 1920 x 1080 display at 150%
# (windows_mixed_scale.ps1), the package signed with a throwaway certificate
# only this runner trusts, and the clock set to early afternoon so the sample
# notes read as written today.
#
#   pwsh tool/ci/store_shots/run.ps1 -Msix <path to .msix> [-Out build/store-shots]
param(
  [Parameter(Mandatory)] [string] $Msix,
  [string] $Out = 'build\store-shots',
  [string] $Only = ''
)
$ErrorActionPreference = 'Stop'

if ($env:CI -ne 'true') {
  Write-Error 'run.ps1 is for CI runners: it installs a display driver, trusts a test certificate and replaces the app''s data.'
  exit 2
}

$root = (Resolve-Path "$PSScriptRoot\..\..\..").Path
Set-Location $root

& "$root\tool\ci\windows_mixed_scale.ps1"

# A zone where it is about 14:00 now, so "today" holds the morning's notes.
$utc = (Get-Date).ToUniversalTime()
$hours = 14 - $utc.Hour
if ($hours -gt 14) { $hours -= 24 }
if ($hours -lt -12) { $hours += 24 }
$wanted = [TimeSpan]::FromHours($hours)
$zone = [TimeZoneInfo]::GetSystemTimeZones() |
  Where-Object { $_.BaseUtcOffset -eq $wanted -and -not $_.SupportsDaylightSavingTime } |
  Select-Object -First 1
if (-not $zone) {
  $zone = [TimeZoneInfo]::GetSystemTimeZones() |
    Sort-Object { [Math]::Abs(($_.BaseUtcOffset - $wanted).TotalMinutes) } | Select-Object -First 1
}
Set-TimeZone -Id $zone.Id
Write-Host "Time zone: $($zone.Id), local time $((Get-Date).ToString('HH:mm'))"

$id = Import-PowerShellDataFile packaging\windows\msix\StoreIdentity.psd1
$work = Join-Path $env:RUNNER_TEMP 'store-shots'
New-Item -ItemType Directory -Force -Path $work | Out-Null
$signtool = (Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\signtool.exe" |
  Sort-Object { [version]$_.Directory.Parent.Name } -Descending | Select-Object -First 1).FullName
$cert = New-SelfSignedCertificate -Type Custom -Subject $id.Publisher -KeyUsage DigitalSignature `
  -FriendlyName 'Kapy Notes store shots' -CertStoreLocation 'Cert:\CurrentUser\My' `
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
python @shotArgs
$code = $LASTEXITCODE
Remove-AppxPackage -Package $pkg.PackageFullName
exit $code
