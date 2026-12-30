# Pictures of KAP-1092 on Windows, CI only: Ctrl+K's Record meeting, Stop
# recording and Off the record, and the tray menu, idle and while recording.
param(
  [Parameter(Mandatory = $true)] [string] $Exe,
  [string] $Out = 'out'
)
$ErrorActionPreference = 'Stop'
if ($env:CI -ne 'true') { Write-Error 'pics.ps1 is for CI runners.'; exit 2 }
. (Join-Path $PSScriptRoot 'screen.ps1')
Add-Type -AssemblyName System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class KapyTray {
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hwnd, uint message, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
}
'@
New-Item -ItemType Directory -Force $Out | Out-Null
$support = Join-Path $env:APPDATA 'com.kapybara\Kapy Notes'
New-Item -ItemType Directory -Force $support | Out-Null
'{"onboarding.v1":1,"setup.v1":true}' | Set-Content -Encoding ascii (Join-Path $support 'kapy-notes.json')

$app = Start-Process $Exe -PassThru
Start-Sleep 25
$main = [KapyScreen]::Find('FLUTTER_RUNNER_WIN32_WINDOW')
Write-Host "main: $([KapyScreen]::Describe($main))"
function Front { [KapyScreen]::BringToFront($main) | Out-Null; Start-Sleep 1 }
function Keys($k) { [System.Windows.Forms.SendKeys]::SendWait($k); Start-Sleep -Milliseconds 400 }
function Shot($name) { Start-Sleep 1; [KapyScreen]::Shot((Join-Path $Out "$name.png")); Write-Host "$name; front: $([KapyScreen]::Describe([KapyScreen]::GetForegroundWindow()))" }
function CtrlK { Front; Keys '^k'; Start-Sleep 1 }
# The tray icon's right click, as the notification area sends it to
# tray_manager (WM_USER + 1 with WM_RBUTTONUP), with the pointer by the clock
# where the menu opens.
function Tray($name) {
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  [KapyTray]::SetCursorPos($b.Width - 160, $b.Height - 24) | Out-Null
  [KapyTray]::PostMessage($main, 0x401, [IntPtr]::Zero, [IntPtr]0x205) | Out-Null
  Start-Sleep 2
  Shot $name
  Keys '{ESC}'
  Start-Sleep 1
}

Front; Shot '0-app'
CtrlK; Shot '1-ctrlk-idle'
Keys 'record'; Shot '2-ctrlk-record'
Keys '{ESC}'
Tray '3-tray-idle'
CtrlK; Keys 'record'; Keys '{ENTER}'; Start-Sleep 5
Write-Host "control: $([KapyScreen]::Describe([KapyScreen]::Find('KapyNotesMeetingControl')))"
Shot '4-recording'
CtrlK; Shot '5-ctrlk-recording'
Keys 'stop'; Shot '6-ctrlk-stop'
Keys '{ESC}'
Tray '7-tray-recording'
CtrlK; Keys 'off'; Keys '{ENTER}'; Start-Sleep 3
Shot '8a-off'
CtrlK; Shot '8-ctrlk-off'
Keys '{ESC}'
Tray '9-tray-off'
CtrlK; Keys 'stop'; Keys '{ENTER}'; Start-Sleep 6
Shot '10-stopped'
Stop-Process -Id $app.Id -Force -ErrorAction SilentlyContinue
