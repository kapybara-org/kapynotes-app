# KAPY-385 one-off: the new icon where Windows shows it. Pictures only; it
# fails nothing. Installs the setup.exe this job built, then for a light and a
# dark taskbar: the taskbar, the notification area (promoted out of the hidden
# icons when Windows lets it), Start's search, Explorer's details view of the
# install folder and the desktop shortcut.
param([string] $Setup, [string] $Out)
$ErrorActionPreference = 'Continue'
. "$PSScriptRoot\ui.ps1"
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class KKey {
  [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
  public static void Tap(byte key) { keybd_event(key, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(60); keybd_event(key, 0, 2, UIntPtr.Zero); }
}
'@

Note "Windows: $((Get-CimInstance Win32_OperatingSystem).Caption) $([Environment]::OSVersion.Version)"
$b = [System.Windows.Forms.Screen]::PrimaryScreen; Note "screen: $($b.Bounds) working area $($b.WorkingArea)"
Install $Setup 'install' | Out-Null
Note "installed: $(Version-Of $AppExe)"
Get-Process kapy_notes -ErrorAction SilentlyContinue | Stop-Process -Force

function Theme([int] $light) {
  $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
  New-Item -Force $k -ErrorAction SilentlyContinue | Out-Null
  Set-ItemProperty $k SystemUsesLightTheme $light -Type DWord
  Set-ItemProperty $k AppsUseLightTheme $light -Type DWord
  Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
  Start-Sleep 6
  if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe; Start-Sleep 6 }
  Note "theme light=$light"
}
function Promote {
  $n = 0
  Get-ChildItem 'HKCU:\Control Panel\NotifyIconSettings' -ErrorAction SilentlyContinue | ForEach-Object {
    $p = Get-ItemProperty $_.PSPath
    if ("$($p.ExecutablePath)" -match 'kapy_notes') { Set-ItemProperty $_.PSPath IsPromoted 1 -Type DWord; $n++ }
  }
  Note "promoted $n notification icon entries"
}
function Tray-Button {
  $A = [System.Windows.Automation.AutomationElement]
  $btn = New-Object System.Windows.Automation.PropertyCondition($A::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)
  $all = @($A::RootElement.FindAll([System.Windows.Automation.TreeScope]::Descendants, $btn))
  $hit = @($all | Where-Object { $_.Current.Name -like 'Kapy Notes*' -and $_.Current.ClassName -notmatch 'FLUTTER' }) | Select-Object -First 1
  if ($hit) { $r = $hit.Current.BoundingRectangle; Info "tray icon '$($hit.Current.Name)' at $([int]$r.X),$([int]$r.Y) $([int]$r.Width)x$([int]$r.Height)" }
  return $hit
}
function Chevron {
  $A = [System.Windows.Automation.AutomationElement]
  $btn = New-Object System.Windows.Automation.PropertyCondition($A::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)
  $all = @($A::RootElement.FindAll([System.Windows.Automation.TreeScope]::Descendants, $btn))
  $chev = @($all | Where-Object { $_.Current.Name -match 'hidden icons|Notification Chevron' }) | Select-Object -First 1
  if ($chev) { $r = $chev.Current.BoundingRectangle; [KScreen]::Click([int]($r.X + $r.Width / 2), [int]($r.Y + $r.Height / 2)); Note "clicked '$($chev.Current.Name)'"; Start-Sleep 2; return $true }
  Info "no hidden-icons button; buttons: $((@($all | ForEach-Object { $_.Current.Name } | Where-Object { $_ }) | Select-Object -First 40) -join ' | ')"
  return $false
}

foreach ($mode in @(@{ name = 'light'; v = 1 }, @{ name = 'dark'; v = 0 })) {
  $tag = $mode.name
  Theme $mode.v
  Start-Process $AppExe
  $h = Wait-Window 120
  Note "window: $([KScreen]::Describe($h))"
  Start-Sleep 8
  Skip-Welcome
  Start-Sleep 3
  Shot "win-$tag-1-screen"
  Promote; Start-Sleep 4
  if (-not (Tray-Button)) { Stop-Process -Name explorer -Force; Start-Sleep 8; Note 'explorer restarted for the promotion' }
  Shot "win-$tag-2-taskbar"
  if (-not (Tray-Button)) { if (Chevron) { Tray-Button | Out-Null; Shot "win-$tag-3-hidden-icons"; [KKey]::Tap(0x1B); Start-Sleep 1 } }
  [KKey]::Tap(0x5B); Start-Sleep 3
  [System.Windows.Forms.SendKeys]::SendWait('Kapy Notes'); Start-Sleep 5
  Shot "win-$tag-4-start"
  [KKey]::Tap(0x1B); Start-Sleep 2
  Start-Process explorer.exe (Split-Path $AppExe); Start-Sleep 5
  Shot "win-$tag-5-explorer"
  Get-Process explorer -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle } | ForEach-Object { $_.CloseMainWindow() | Out-Null }
  Start-Sleep 2
  (New-Object -ComObject Shell.Application).MinimizeAll(); Start-Sleep 2
  Shot "win-$tag-6-desktop"
  Get-Process kapy_notes -ErrorAction SilentlyContinue | Stop-Process -Force
  Start-Sleep 3
}
Get-ChildItem "$env:PUBLIC\Desktop", "$env:USERPROFILE\Desktop" -Filter *.lnk -ErrorAction SilentlyContinue | ForEach-Object { Info "desktop shortcut: $($_.FullName)" }
exit 0
