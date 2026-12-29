# A first look at the meeting control in the Windows app (KAP-1009), CI only:
# starts the built app, has a stand-in call take the microphone, and
# screenshots what shows. Needs sound.ps1's devices and kapyaudio.exe.
param(
  [Parameter(Mandatory = $true)] [string] $Exe,
  [Parameter(Mandatory = $true)] [string] $Audio,
  [string] $Out = 'out'
)
$ErrorActionPreference = 'Stop'
if ($env:CI -ne 'true') { Write-Error 'app.ps1 is for CI runners.'; exit 2 }
. (Join-Path $PSScriptRoot 'screen.ps1')
New-Item -ItemType Directory -Force $Out | Out-Null

$app = Start-Process $Exe -PassThru
Start-Sleep 20
[KapyScreen]::Shot((Join-Path $Out 'app-0-started.png'))
Write-Host "front: $([KapyScreen]::Describe([KapyScreen]::GetForegroundWindow()))"
$call = Start-Process $Audio -ArgumentList 'hold', '30' -PassThru -WindowStyle Hidden
$began = Get-Date
$control = [IntPtr]::Zero
while (((Get-Date) - $began).TotalSeconds -lt 15) {
  $control = [KapyScreen]::Find('KapyNotesMeetingControl')
  if ($control -ne [IntPtr]::Zero -and [KapyScreen]::IsWindowVisible($control)) { break }
  Start-Sleep -Milliseconds 100
}
Write-Host "control after $([int]((Get-Date) - $began).TotalMilliseconds) ms: $([KapyScreen]::Describe($control))"
foreach ($i in 1..4) {
  Start-Sleep 2
  Write-Host "control: $([KapyScreen]::Describe($control))"
  [KapyScreen]::Shot((Join-Path $Out "app-$i-call.png"))
}
Write-Host "front: $([KapyScreen]::Describe([KapyScreen]::GetForegroundWindow()))"
Stop-Process -Id $call.Id -Force -ErrorAction SilentlyContinue
Start-Sleep 8
Write-Host "after the call: $([KapyScreen]::Describe($control))"
[KapyScreen]::Shot((Join-Path $Out 'app-5-ended.png'))
Stop-Process -Id $app.Id -Force -ErrorAction SilentlyContinue
