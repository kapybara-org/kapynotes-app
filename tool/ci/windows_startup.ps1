# Starts a Windows build of Kapy Notes in the states that used to leave a
# taskbar button and no window, and checks each time that a window came up,
# visible, not minimised, and on a monitor.
#
#   pwsh tool/ci/windows_startup.ps1 -Exe build\windows\x64\runner\Release\kapy_notes.exe
#
# It writes %APPDATA%\com.kapybara\Kapy Notes\kapy-notes.json, so like the
# other scripts here it refuses to run anywhere but CI.
param(
  [Parameter(Mandatory = $true)] [string] $Exe,
  [string[]] $Only = @(),
  [int] $TimeoutSeconds = 30
)
$ErrorActionPreference = 'Stop'

if ($env:CI -ne 'true') {
  Write-Error 'windows_startup.ps1 is for CI runners: it replaces the app''s saved data.'
  exit 2
}

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class KapyWindow {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [StructLayout(LayoutKind.Sequential)] struct MONITORINFO { public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }
  delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);
  delegate bool MonitorEnumProc(IntPtr monitor, IntPtr hdc, IntPtr rect, IntPtr data);
  [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr value);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc proc, IntPtr lParam);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd, StringBuilder name, int max);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hwnd);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
  [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, MonitorEnumProc proc, IntPtr data);
  [DllImport("user32.dll")] static extern bool GetMonitorInfo(IntPtr monitor, ref MONITORINFO info);
  [DllImport("shcore.dll")] static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint x, out uint y);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);

  public class Monitor { public RECT Bounds; public RECT Work; public double Scale; public bool Primary; }

  public static void PerMonitorAware() { SetProcessDpiAwarenessContext(new IntPtr(-4)); }

  public static IntPtr Find(int pid) { return Find(pid, "FLUTTER_RUNNER_WIN32_WINDOW"); }

  public static IntPtr Find(int pid, string className) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((hwnd, l) => {
      uint owner;
      GetWindowThreadProcessId(hwnd, out owner);
      if (owner != (uint)pid) return true;
      var name = new StringBuilder(64);
      GetClassName(hwnd, name, name.Capacity);
      if (name.ToString() != className) return true;
      found = hwnd;
      return false;
    }, IntPtr.Zero);
    return found;
  }

  public static List<Monitor> Monitors() {
    var list = new List<Monitor>();
    EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (m, h, r, d) => {
      var info = new MONITORINFO();
      info.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
      GetMonitorInfo(m, ref info);
      uint x, y;
      GetDpiForMonitor(m, 0, out x, out y);
      list.Add(new Monitor { Bounds = info.rcMonitor, Work = info.rcWork, Scale = x / 96.0, Primary = (info.dwFlags & 1) != 0 });
      return true;
    }, IntPtr.Zero);
    return list;
  }

  // The share of the window that some monitor's work area shows.
  public static double ShownOnWork(RECT w) {
    long area = (long)(w.Right - w.Left) * (w.Bottom - w.Top);
    if (area <= 0) return 0;
    long best = 0;
    foreach (var m in Monitors()) {
      long width = Math.Max(0, Math.Min(w.Right, m.Work.Right) - Math.Max(w.Left, m.Work.Left));
      long height = Math.Max(0, Math.Min(w.Bottom, m.Work.Bottom) - Math.Max(w.Top, m.Work.Top));
      best = Math.Max(best, width * height);
    }
    return (double)best / area;
  }
}
'@

[KapyWindow]::PerMonitorAware()
$exePath = (Resolve-Path $Exe).Path
$data = Join-Path $env:APPDATA 'com.kapybara\Kapy Notes'
$store = Join-Path $data 'kapy-notes.json'
$log = Join-Path $data 'startup.log'
$monitors = [KapyWindow]::Monitors()

function Format-Rect($r) { "$($r.Left),$($r.Top) $($r.Right - $r.Left)x$($r.Bottom - $r.Top)" }

Write-Host 'Monitors (physical pixels):'
foreach ($m in $monitors) {
  Write-Host "  $(Format-Rect $m.Bounds) work $(Format-Rect $m.Work) at $([math]::Round($m.Scale * 100))%$(if ($m.Primary) { ' primary' })"
}

# Where a build before this fix put a window saved on a 100% monitor while the
# window was created on a 150% one: half as far again, past every screen.
$farRight = ($monitors | ForEach-Object { $_.Bounds.Right } | Measure-Object -Maximum).Maximum
$beyond = [math]::Ceiling($farRight / 1.5) + 100

$scenarios = [ordered]@{
  'first-launch'           = @{ store = $null }
  'saved-past-every-screen' = @{ store = @{ 'windowX.v1' = $beyond * 1.5; 'windowY.v1' = 180; 'windowWidth.v1' = 600; 'windowHeight.v1' = 720 } }
  'saved-on-screen'        = @{ store = @{ 'windowX.v1' = $beyond; 'windowY.v1' = 180; 'windowWidth.v1' = 600; 'windowHeight.v1' = 720 } }
  'saved-minimised'        = @{ store = @{ 'windowX.v1' = -32000; 'windowY.v1' = -32000; 'windowWidth.v1' = 160; 'windowHeight.v1' = 28 } }
  'saved-zero-size'        = @{ store = @{ 'windowX.v1' = 100; 'windowY.v1' = 100; 'windowWidth.v1' = 0; 'windowHeight.v1' = 0 } }
  'previous-copy-closing'  = @{ store = $null; holdSeconds = 8 }
  'previous-copy-stuck'    = @{ store = $null; holdSeconds = 300; expectMessage = $true }
}

# With a monitor scaled less than the primary, the window is created on the
# primary and a position on the other monitor used to be multiplied by the
# primary's scale.
$primary = $monitors | Where-Object Primary | Select-Object -First 1
$other = $monitors | Where-Object { $_.Scale -lt $primary.Scale } | Select-Object -First 1
if ($other) {
  $middle = [int](($other.Work.Left + $other.Work.Right) / 2)
  $scenarios['saved-on-a-less-scaled-monitor'] = @{ store = @{
      'windowX.v1' = [math]::Round($middle / $other.Scale) - 300
      'windowY.v1' = [math]::Round(($other.Work.Top + 60) / $other.Scale)
      'windowWidth.v1' = 600; 'windowHeight.v1' = 720 } }
  $scenarios['first-launch-pointer-on-a-less-scaled-monitor'] = @{ store = $null; cursor = @($middle, [int](($other.Work.Top + $other.Work.Bottom) / 2)) }
} else {
  Write-Host 'Every monitor has the same scale, so the mixed-scale cases are skipped.'
}

$failed = @()
foreach ($name in $scenarios.Keys) {
  if ($Only.Count -gt 0 -and $Only -notcontains $name) { continue }
  $scenario = $scenarios[$name]
  Write-Host ''
  Write-Host "== $name"
  New-Item -ItemType Directory -Force -Path $data | Out-Null
  Remove-Item -Force -ErrorAction SilentlyContinue $store, $log
  if ($scenario.store) {
    $seed = @{ 'loginItemDefaulted.v1' = $true } + $scenario.store
    $seed | ConvertTo-Json | Set-Content -Path $store -Encoding utf8
    Write-Host "  seeded $(($scenario.store | ConvertTo-Json -Compress))"
  }

  $cursor = if ($scenario.cursor) { $scenario.cursor } else { @([int](($primary.Work.Left + $primary.Work.Right) / 2), [int](($primary.Work.Top + $primary.Work.Bottom) / 2)) }
  [void][KapyWindow]::SetCursorPos($cursor[0], $cursor[1])

  $holder = $null
  if ($scenario.holdSeconds) {
    # A process that holds the single-instance lock and shows no window, as a
    # copy on its way out does, until it ends.
    $holder = Start-Process pwsh -PassThru -WindowStyle Hidden -ArgumentList @(
      '-NoProfile', '-Command',
      "`$m = [System.Threading.Mutex]::new(`$true, 'Local\KapyNotes.SingleInstance'); Start-Sleep $($scenario.holdSeconds)")
    Start-Sleep -Seconds 3
  }
  $limit = if ($scenario.expectMessage) { 45 } else { $TimeoutSeconds }

  $started = Get-Date
  $app = Start-Process -FilePath $exePath -PassThru
  $result = 'no window'
  $hwnd = [IntPtr]::Zero
  while (((Get-Date) - $started).TotalSeconds -lt $limit) {
    Start-Sleep -Milliseconds 500
    if ($app.HasExited) { $result = "exited with $($app.ExitCode)"; break }
    if ($scenario.expectMessage) {
      if ([KapyWindow]::Find($app.Id) -ne [IntPtr]::Zero) { $result = 'started beside a copy that holds the lock'; break }
      $dialog = [KapyWindow]::Find($app.Id, '#32770')
      if ($dialog -ne [IntPtr]::Zero -and [KapyWindow]::IsWindowVisible($dialog)) { $result = 'ok: told the person the previous copy is still closing'; break }
      continue
    }
    $hwnd = [KapyWindow]::Find($app.Id)
    if ($hwnd -eq [IntPtr]::Zero) { continue }
    $rect = New-Object KapyWindow+RECT
    [void][KapyWindow]::GetWindowRect($hwnd, [ref]$rect)
    $visible = [KapyWindow]::IsWindowVisible($hwnd)
    $iconic = [KapyWindow]::IsIconic($hwnd)
    $shown = [KapyWindow]::ShownOnWork($rect)
    $result = "window $(Format-Rect $rect) visible=$visible minimised=$iconic on-screen=$([math]::Round($shown * 100))%"
    if ($visible -and -not $iconic -and $shown -ge 0.99) { $result = "ok: $result"; break }
  }
  $seconds = [math]::Round(((Get-Date) - $started).TotalSeconds, 1)
  Write-Host "  after $($seconds)s: $result"
  if (-not $result.StartsWith('ok:')) { $failed += $name }
  if (Test-Path $log) {
    Write-Host '  startup.log:'
    Get-Content $log | Where-Object { $_ } | ForEach-Object { Write-Host "    $_" }
  }
  if (-not $app.HasExited) { Stop-Process -Id $app.Id -Force }
  if ($holder -and -not $holder.HasExited) { Stop-Process -Id $holder.Id -Force }
  Start-Sleep -Seconds 1
}

Remove-Item -Force -ErrorAction SilentlyContinue $store
Write-Host ''
if ($failed.Count -gt 0) {
  Write-Host "No window on screen in: $($failed -join ', ')"
  exit 1
}
Write-Host 'Every start-up opened a visible window on a monitor.'
