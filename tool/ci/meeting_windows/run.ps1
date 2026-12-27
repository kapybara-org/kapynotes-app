# The Windows meeting recorder's check (KAP-1009), on a GitHub Windows runner
# only: it installs a virtual audio driver and changes the default sound
# devices.
#
#   pwsh tool/ci/meeting_windows/run.ps1
#
# Two VB-CABLE pairs stand in for a PC's sound: pair A is the microphone (a
# 3 kHz tone, the room, plays into its input and comes out of its output),
# and pair B is the speakers, where the call's 1 kHz tone plays. Builds
# check.cpp with the app's own recorder and runs each of its modes. Output
# goes to $env:OUT (default .\out).
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if ($env:CI -ne 'true') {
  Write-Error 'run.ps1 is for CI runners: it installs an audio driver.'
  exit 2
}

$here = $PSScriptRoot
$out = if ($env:OUT) { $env:OUT } else { Join-Path $PWD 'out' }
New-Item -ItemType Directory -Force $out | Out-Null
. (Join-Path $here 'sound.ps1')
Install-Sound

Write-Host '== build'
$build = Join-Path $env:RUNNER_TEMP 'mcheck'
cmake -S $here -B $build -A x64 | Out-Host
cmake --build $build --config Release | Out-Host
if ($LASTEXITCODE -ne 0) { Write-Host 'FAIL build'; exit 1 }
$bin = Join-Path $build 'Release'
$audio = Join-Path $bin 'kapyaudio.exe'
Set-SoundDefaults $audio
& $audio devices | Tee-Object (Join-Path $out 'devices.log')

function Run([string] $mode, [string] $folder = '') {
  Write-Host ''
  Write-Host "== $mode"
  $file = Join-Path $out "$mode.txt"
  $arguments = @($mode)
  if ($folder) { $arguments += $folder }
  $process = Start-Process (Join-Path $bin 'check.exe') -ArgumentList $arguments -NoNewWindow -PassThru -RedirectStandardOutput $file -RedirectStandardError "$file.err"
  if (-not $process.WaitForExit(120000)) { $process.Kill(); Add-Content $file 'FAIL timed out' }
  Get-Content $file | Out-Host
}

Run hearing
Run watch
Run callapp

# The call: a process outside the check's tree, playing to the speakers.
$call = Start-Process $audio -ArgumentList 'tone', '1000', '900', 'default', '0.4' -PassThru -WindowStyle Hidden
Start-Sleep 1
$other = Start-Process $audio -ArgumentList 'tone', '2000', '40', "`"$env:KAPY_ROOM_OUT`"", '0.1' -PassThru -WindowStyle Hidden
Run record
Stop-Process -Id $other.Id -Force -ErrorAction SilentlyContinue
Run stall
Run device
Run kill
Run verify-kill
Run quit
Run verify-quit

# A quiet call, as the film's hum is.
Stop-Process -Id $call.Id -Force -ErrorAction SilentlyContinue
$call = Start-Process $audio -ArgumentList 'tone', '1000', '900', 'default', '0.04' -PassThru -WindowStyle Hidden
Start-Sleep 1
Run quiet
Stop-Process -Id $call.Id -Force -ErrorAction SilentlyContinue
$call = Start-Process $audio -ArgumentList 'tone', '1000', '900', 'default', '0.4' -PassThru -WindowStyle Hidden

# A full disk, on a small disk of its own.
$vhd = Join-Path $env:RUNNER_TEMP 'small.vhdx'
$script = Join-Path $env:RUNNER_TEMP 'vhd.txt'
@(
  "create vdisk file=""$vhd"" maximum=400 type=fixed",
  "select vdisk file=""$vhd""",
  'attach vdisk',
  'create partition primary',
  'format fs=ntfs quick label=kapyfull',
  'assign letter=K'
) | Set-Content $script
diskpart /s $script | Out-Null
New-Item -ItemType Directory -Force 'K:\meeting' | Out-Null
Run disk 'K:\meeting'

Stop-Process -Id $call.Id -Force
Start-Sleep 1
Run idle

# Desktop apps may not use the microphone.
$desktop = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone\NonPackaged'
Set-ItemProperty -Path $desktop -Name Value -Value 'Deny'
Run refused
Set-ItemProperty -Path $desktop -Name Value -Value 'Allow'

Write-Host ''
$lines = Get-Content (Join-Path $out '*.txt') | Where-Object { $_ -match '^(PASS|FAIL)' }
$lines | Out-Host
$failed = @($lines | Where-Object { $_ -match '^FAIL' }).Count
Write-Host "== $failed failed"
exit [int]($failed -ne 0)
