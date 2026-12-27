# Sound devices for the Windows meeting checks (KAP-1009), CI only: one
# VB-CABLE, whose output is the microphone, and desktop apps allowed the
# microphone. Sets KAPY_ROOM_OUT (the cable's input, where the room plays),
# KAPY_MICROPHONE (the cable's output), KAPY_SPEAKERS (the cable's input too:
# the call is heard in the room, as without headphones) and KAPY_ALT_SPEAKERS
# (the cable's 16-channel input, for the check that changes the speakers),
# in this shell and for later steps.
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

  foreach ($key in
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone',
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone',
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone\NonPackaged') {
    New-Item -Path $key -Force | Out-Null
    Set-ItemProperty -Path $key -Name Value -Value 'Allow'
  }

  # The cable's names change between installs ("CABLE Input" or "Speakers",
  # "CABLE In 16ch" or "CABLE In 16 Ch"): render endpoints are {0.0.0.*},
  # capture ones {0.0.1.*}.
  $endpoints = @()
  $vb = { $_.FriendlyName -like '*VB-Audio*' }
  foreach ($attempt in 1..30) {
    $endpoints = @(Get-PnpDevice -Class AudioEndpoint -Status OK -ErrorAction SilentlyContinue | Where-Object $vb)
    if (@($endpoints | Where-Object InstanceId -like '*{0.0.1.*').Count -ge 1) { break }
    Start-Sleep 1
  }
  $endpoints | Format-Table -AutoSize FriendlyName, Status, InstanceId | Out-Host
  $inputs = @($endpoints | Where-Object InstanceId -like '*{0.0.0.*')
  $outputs = @($endpoints | Where-Object InstanceId -like '*{0.0.1.*')
  if ($inputs.Count -lt 1 -or $outputs.Count -lt 1) { throw 'VB-CABLE installed no devices' }
  # One cable: its stereo input and its 16-channel input both feed its
  # output, and only one of the two can be open at once. So the call plays
  # into the microphone too, as on a PC without headphones, and the speakers
  # change between the two inputs.
  # Passed on by id: Device Manager's names aren't the ones the sound system
  # gives ("Speakers" here is "CABLE Input" there).
  $id = { param($e) $e.InstanceId -replace '^SWD\\MMDEVAPI\\', '' }
  $sixteen = { $_.FriendlyName -like '*16*Ch*' }
  $a = $inputs | Where-Object { -not (& $sixteen) } | Select-Object -First 1
  $b = $inputs | Where-Object $sixteen | Select-Object -First 1
  if (-not $a) { $a = $inputs[0] }
  if (-not $b) { $b = $a }
  $a_in = & $id $a
  $a_out = & $id ($outputs | Select-Object -First 1)
  $alt = & $id $b
  Write-Host "the cable's input: $($a.FriendlyName); its other input: $($b.FriendlyName)"
  $b_in = $a_in
  $env:KAPY_ROOM_OUT = $a_in
  $env:KAPY_MICROPHONE = $a_out
  $env:KAPY_SPEAKERS = $b_in
  $env:KAPY_ALT_SPEAKERS = $alt
  Write-Host "room plays into: $a_in; microphone: $a_out; speakers: $b_in; other speakers: $alt"
  if ($env:GITHUB_ENV) {
    "KAPY_ROOM_OUT=$a_in", "KAPY_MICROPHONE=$a_out", "KAPY_SPEAKERS=$b_in", "KAPY_ALT_SPEAKERS=$alt" |
      Add-Content $env:GITHUB_ENV
  }
}

# Once kapyaudio.exe is built: the cable's output the default microphone and
# its input the default speakers.
function Set-SoundDefaults([string] $audio) {
  & $audio default capture $env:KAPY_MICROPHONE | Out-Host
  & $audio default render $env:KAPY_SPEAKERS | Out-Host
}
