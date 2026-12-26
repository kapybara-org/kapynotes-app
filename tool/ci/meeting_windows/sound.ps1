# Sound devices for the Windows meeting checks (KAP-1009), CI only: two
# VB-CABLE pairs, pair A the microphone and pair B the speakers, and desktop
# apps allowed the microphone. Sets KAPY_ROOM_OUT (pair A's input, where the
# room plays), KAPY_MICROPHONE (pair A's output), KAPY_SPEAKERS (pair B's
# input) and KAPY_ALT_SPEAKERS (pair A's input, for the check that changes
# the speakers), in this shell and for later steps.
function Install-Sound {
  foreach ($service in 'AudioEndpointBuilder', 'Audiosrv') {
    Set-Service -Name $service -StartupType Automatic
    Start-Service -Name $service
  }
  $pack = Join-Path $env:RUNNER_TEMP 'VBCABLE_Driver_Pack45.zip'
  $driver = Join-Path $env:RUNNER_TEMP 'vbcable'
  Invoke-WebRequest 'https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack45.zip' -OutFile $pack -UserAgent 'Mozilla/5.0' -MaximumRetryCount 3 -RetryIntervalSec 5
  if ((Get-FileHash $pack -Algorithm SHA256).Hash -ne 'b950e39f01af1d04ea623c8f6d8eb9b6ea5c477c637295fabf20631c85116bfb') {
    throw "$pack is not the VB-CABLE pack this was written against"
  }
  Expand-Archive $pack -DestinationPath $driver -Force
  $signer = (Get-AuthenticodeSignature (Join-Path $driver 'vbaudio_cable64_win10.cat')).SignerCertificate
  $store = [System.Security.Cryptography.X509Certificates.X509Store]::new('TrustedPublisher', 'LocalMachine')
  $store.Open('ReadWrite'); $store.Add($signer); $store.Close()
  # Without it the cable's loopback reads silence.
  reg add HKLM\SOFTWARE\VB-Audio\Cable /v VBAudioCableWDM_LoopBack /t REG_DWORD /d 1 /f | Out-Null
  Start-Process (Join-Path $driver 'VBCABLE_Setup_x64.exe') -ArgumentList '-i', '-h' -Wait

  # A second pair: another instance of the same driver, made with devcon.
  $devcon = Join-Path $env:RUNNER_TEMP 'devcon.exe'
  Invoke-WebRequest 'https://raw.githubusercontent.com/LABSN/sound-ci-helpers/main/windows/devcon.exe' -OutFile $devcon -MaximumRetryCount 3 -RetryIntervalSec 5
  Write-Host "devcon sha256 $((Get-FileHash $devcon -Algorithm SHA256).Hash)"
  & $devcon install (Join-Path $driver 'vbMmeCable64_win10.inf') VBAudioVACWDM | Out-Host
  # The audio service sometimes refuses its first restart after a driver.
  foreach ($attempt in 1..6) {
    try {
      Start-Service AudioEndpointBuilder -ErrorAction Stop
      Restart-Service Audiosrv -Force -ErrorAction Stop
      break
    } catch {
      Write-Host "audio service restart $($attempt): $_"
      Start-Sleep 3
    }
  }
  Start-Service Audiosrv

  foreach ($key in
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone',
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone',
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone\NonPackaged') {
    New-Item -Path $key -Force | Out-Null
    Set-ItemProperty -Path $key -Name Value -Value 'Allow'
  }

  $endpoints = @()
  foreach ($attempt in 1..30) {
    $endpoints = @(Get-PnpDevice -Class AudioEndpoint -Status OK -ErrorAction SilentlyContinue)
    if (@($endpoints | Where-Object FriendlyName -like 'CABLE In*').Count -ge 2) { break }
    Start-Sleep 1
  }
  $endpoints | Format-Table -AutoSize FriendlyName, Status, InstanceId | Out-Host
  $inputs = @($endpoints | Where-Object FriendlyName -like 'CABLE In*')
  $outputs = @($endpoints | Where-Object FriendlyName -like 'CABLE Output*')
  if ($inputs.Count -lt 1 -or $outputs.Count -lt 1) { throw 'VB-CABLE installed no devices' }
  # Windows marks a second instance's names with "2- "; the second instance
  # of this pack shows as "CABLE In 16ch" instead.
  $second = { $_.FriendlyName -like '*2- *' -or $_.FriendlyName -like '*16ch*' }
  $a_in = ($inputs | Where-Object { -not (& $second) } | Select-Object -First 1).FriendlyName
  $a_out = ($outputs | Where-Object FriendlyName -notlike '*2- *' | Select-Object -First 1).FriendlyName
  $b_in = ($inputs | Where-Object $second | Select-Object -First 1).FriendlyName
  if (-not $b_in) {
    Write-Warning 'Only one VB-CABLE pair: the call plays into the microphone too.'
    $b_in = $a_in
  }
  $env:KAPY_ROOM_OUT = $a_in
  $env:KAPY_MICROPHONE = $a_out
  $env:KAPY_SPEAKERS = $b_in
  $env:KAPY_ALT_SPEAKERS = $a_in
  Write-Host "room plays into: $a_in; microphone: $a_out; speakers: $b_in"
  if ($env:GITHUB_ENV) {
    "KAPY_ROOM_OUT=$a_in", "KAPY_MICROPHONE=$a_out", "KAPY_SPEAKERS=$b_in", "KAPY_ALT_SPEAKERS=$a_in" |
      Add-Content $env:GITHUB_ENV
  }
}

# Once kapyaudio.exe is built: A's output the default microphone, B's input
# the default speakers.
function Set-SoundDefaults([string] $audio) {
  & $audio default capture $env:KAPY_MICROPHONE | Out-Host
  & $audio default render $env:KAPY_SPEAKERS | Out-Host
}
