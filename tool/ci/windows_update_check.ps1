# Try branch only (KAPY-337, 1.39.1): setup.exe's copy installed and running,
# a higher build's installer run over it with the arguments the app gives it,
# then a start at login and a second start. Prints what runs and what shows.
param(
  [Parameter(Mandatory = $true)] [string] $Old,
  [Parameter(Mandatory = $true)] [string] $New,
  [string] $Out = 'update-check'
)
$ErrorActionPreference = 'Stop'
if ($env:CI -ne 'true') { Write-Error 'CI only: it installs the app and replaces its data.'; exit 2 }
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$Out = (Resolve-Path $Out).Path
$Old = (Resolve-Path $Old).Path
$New = (Resolve-Path $New).Path

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class KapyWin {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  delegate bool EnumProc(IntPtr hwnd, IntPtr lParam);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc proc, IntPtr lParam);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
  [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hwnd, StringBuilder text, int max);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd, StringBuilder name, int max);
  [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr hwnd, out RECT rect);

  public static List<string> Windows(uint[] pids, bool visibleOnly) {
    var wanted = new HashSet<uint>(pids);
    var found = new List<string>();
    EnumWindows((hwnd, l) => {
      uint pid;
      GetWindowThreadProcessId(hwnd, out pid);
      if (!wanted.Contains(pid)) return true;
      bool visible = IsWindowVisible(hwnd);
      if (visibleOnly && !visible) return true;
      var title = new StringBuilder(256);
      GetWindowText(hwnd, title, 256);
      var cls = new StringBuilder(256);
      GetClassName(hwnd, cls, 256);
      if (!visibleOnly && title.Length == 0) return true;
      RECT r;
      GetClientRect(hwnd, out r);
      found.Add(String.Format("pid {0} class '{1}' title '{2}' client {3}x{4}{5}{6}", pid, cls, title,
        r.Right - r.Left, r.Bottom - r.Top, visible ? " visible" : " hidden", IsIconic(hwnd) ? " minimised" : ""));
      return true;
    }, IntPtr.Zero);
    return found;
  }
}
'@
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

function App-Processes { @(Get-Process -Name kapy_notes -ErrorAction SilentlyContinue) }
function Setup-Processes { @(Get-Process | Where-Object { $_.Path -like '*setup*.exe' -or $_.Path -like '*.tmp' -and $_.Path -like '*is-*' }) }

function State([string] $when) {
  Write-Host "--- $when @ $(Get-Date -Format HH:mm:ss)"
  $procs = App-Processes
  if ($procs.Count -eq 0) { Write-Host 'no app process' }
  foreach ($p in $procs) {
    $version = try { $p.MainModule.FileVersionInfo.ProductVersion } catch { '?' }
    Write-Host "app pid $($p.Id) version $version started $($p.StartTime.ToString('HH:mm:ss')) $($p.Path)"
  }
  $ids = [uint32[]]@($procs | ForEach-Object { [uint32]$_.Id })
  foreach ($w in [KapyWin]::Windows($ids, $true)) { Write-Host "  shows: $w" }
  foreach ($w in [KapyWin]::Windows($ids, $false)) { if ($w -like '* hidden*') { Write-Host "  hidden: $w" } }
  foreach ($p in Setup-Processes) { Write-Host "installer still running: pid $($p.Id) $($p.Path)" }
}

function Shot([string] $name) {
  $bounds = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $bitmap = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
  $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
  $graphics.CopyFromScreen($bounds.Left, $bounds.Top, 0, 0, $bitmap.Size)
  $bitmap.Save((Join-Path $Out "$name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
  $graphics.Dispose()
  $bitmap.Dispose()
}

function Installed-Exe {
  $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{F6B274FD-6C52-4DEB-90BF-ED8551F7AE61}_is1'
  $location = (Get-ItemProperty -Path $key -ErrorAction SilentlyContinue).InstallLocation
  if ($location) { return (Join-Path $location 'kapy_notes.exe') }
  return (Join-Path $env:LOCALAPPDATA 'Programs\Kapy Notes\kapy_notes.exe')
}

$silent = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART')

Write-Host '=== 1. 1.39.1 installed silently (its [Run] entry starts it)'
# Start-Process -Wait would also wait for the app its [Run] entry starts.
$setup = Start-Process -FilePath $Old -ArgumentList $silent -PassThru
if (-not $setup.WaitForExit(300000)) { Write-Host 'RESULT first installer still running after 5 minutes' }
Write-Host "installer exit $($setup.ExitCode)"
$exe = Installed-Exe
Write-Host "installed: $exe, $((Get-Item $exe).VersionInfo.ProductVersion)"
Start-Sleep -Seconds 20
if ((App-Processes).Count -eq 0) { Write-Host 'not started by setup; starting it'; Start-Process -FilePath $exe | Out-Null; Start-Sleep -Seconds 20 }
State '1.39.1 running'
Shot '1-old-running'
$oldPids = @(App-Processes | ForEach-Object Id)

Write-Host '=== 2. 1.39.2 installer over the running copy, with the arguments the app passes'
$setup = Start-Process -FilePath $New -ArgumentList $silent -PassThru
$started = Get-Date
if (-not $setup.WaitForExit(300000)) { Write-Host 'RESULT installer still running after 5 minutes'; State 'installer stuck'; Shot '2-installer-stuck' }
Write-Host "installer exit $($setup.ExitCode) after $([int]((Get-Date) - $started).TotalSeconds) s"
foreach ($t in 1, 3, 6, 10, 20, 40) {
  Start-Sleep -Seconds ([Math]::Max(0, $t - ((Get-Date) - $setup.ExitTime).TotalSeconds))
  State "t+$t s after the installer ended"
}
Shot '2-after-update'
$after = App-Processes
$stillOld = @($after | Where-Object { $oldPids -contains $_.Id })
$newVersion = @($after | Where-Object { try { $_.MainModule.FileVersionInfo.ProductVersion -like '1.39.2*' } catch { $false } })
$ids = [uint32[]]@($after | ForEach-Object { [uint32]$_.Id })
$shown = [KapyWin]::Windows($ids, $true)
Write-Host "RESULT update: old copies left $($stillOld.Count); 1.39.2 copies $($newVersion.Count); windows shown $($shown.Count)"
foreach ($w in $shown) { Write-Host "RESULT update window: $w" }

Write-Host '=== 3. a start at login, from the Run key'
$run = (Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -ErrorAction SilentlyContinue).'Kapy Notes'
Write-Host "Run value: $run"
foreach ($p in App-Processes) { Stop-Process -Id $p.Id -Force }
Start-Sleep -Seconds 3
State 'everything closed'
if ($run -match '^"([^"]+)"\s*(.*)$') { $loginExe = $Matches[1]; $loginArgs = $Matches[2] } else { $loginExe = $exe; $loginArgs = '--background' }
if ($loginArgs) { $login = Start-Process -FilePath $loginExe -ArgumentList $loginArgs -PassThru } else { $login = Start-Process -FilePath $loginExe -PassThru }
Start-Sleep -Seconds 20
State 'started at login'
Shot '3-login'
$loginShown = [KapyWin]::Windows([uint32[]]@([uint32]$login.Id), $true)
Write-Host "RESULT login: running $(-not $login.HasExited); windows shown $($loginShown.Count)"

Write-Host '=== 4. a second start while it waits in the notification area'
$second = Start-Process -FilePath $exe -PassThru
Start-Sleep -Seconds 10
State 'after the second start'
Shot '4-second-start'
$firstShown = [KapyWin]::Windows([uint32[]]@([uint32]$login.Id), $true)
Write-Host "RESULT second start: second process ended $($second.HasExited) (exit $(if ($second.HasExited) { $second.ExitCode } else { '-' })); first copy running $(-not $login.HasExited) with windows shown $($firstShown.Count)"
foreach ($w in $firstShown) { Write-Host "RESULT second start window: $w" }

Write-Host '=== startup.log'
$log = Join-Path $env:APPDATA 'com.kapybara\Kapy Notes\startup.log'
if (Test-Path $log) { Get-Content $log -Tail 80; Copy-Item $log (Join-Path $Out 'startup.log') }
foreach ($p in App-Processes) { Stop-Process -Id $p.Id -Force }
exit 0
