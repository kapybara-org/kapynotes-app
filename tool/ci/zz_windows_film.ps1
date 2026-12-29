# Films the start of a Windows release build of Kapy Notes in Light, Dark and
# Auto: every ~40 ms from launch, the primary screen as a PNG named by the
# milliseconds since launch, with the window's rect and visibility (KAPY-300,
# scratch branch, never merged).
param([Parameter(Mandatory = $true)] [string] $Exe, [string] $Out = 'film', [int] $Ms = 6000)
$ErrorActionPreference = 'Stop'
if ($env:CI -ne 'true') { Write-Error 'CI only: it replaces the app''s saved data.'; exit 2 }

Add-Type -ReferencedAssemblies System.Drawing, System.Windows.Forms -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class Film {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);
  [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr value);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc proc, IntPtr lParam);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd, StringBuilder name, int max);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
  [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);

  public static void Aware() { SetProcessDpiAwarenessContext(new IntPtr(-4)); }

  static IntPtr Find(int pid) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((hwnd, l) => {
      uint owner; GetWindowThreadProcessId(hwnd, out owner);
      if (owner != (uint)pid) return true;
      var name = new StringBuilder(64); GetClassName(hwnd, name, name.Capacity);
      if (name.ToString() != "FLUTTER_RUNNER_WIN32_WINDOW") return true;
      found = hwnd; return false;
    }, IntPtr.Zero);
    return found;
  }

  public static int Run(string exe, string dir, int ms) {
    Directory.CreateDirectory(dir);
    int w = GetSystemMetrics(0), h = GetSystemMetrics(1);
    var log = new StringBuilder();
    log.AppendLine("screen " + w + "x" + h);
    var clock = Stopwatch.StartNew();
    var app = Process.Start(exe);
    while (clock.ElapsedMilliseconds < ms) {
      long t = clock.ElapsedMilliseconds;
      IntPtr hwnd = Find(app.Id);
      RECT r = new RECT();
      bool visible = hwnd != IntPtr.Zero && IsWindowVisible(hwnd);
      if (hwnd != IntPtr.Zero) GetWindowRect(hwnd, out r);
      using (var bmp = new Bitmap(w, h, PixelFormat.Format24bppRgb)) {
        using (var g = Graphics.FromImage(bmp)) g.CopyFromScreen(0, 0, 0, 0, new Size(w, h));
        bmp.Save(Path.Combine(dir, t.ToString("D5") + ".png"), ImageFormat.Png);
      }
      log.AppendLine(t + " visible=" + visible + " rect=" + r.Left + "," + r.Top + "," + r.Right + "," + r.Bottom);
      Thread.Sleep(20);
    }
    File.WriteAllText(Path.Combine(dir, "frames.txt"), log.ToString());
    return app.Id;
  }
}
'@

[Film]::Aware()
$exePath = (Resolve-Path $Exe).Path
$data = Join-Path $env:APPDATA 'com.kapybara\Kapy Notes'
$store = Join-Path $data 'kapy-notes.json'
$log = Join-Path $data 'startup.log'
$personalize = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
New-Item -Force -Path $personalize -ErrorAction SilentlyContinue | Out-Null

$cases = [ordered]@{
  'light'        = @{ look = 'light';  systemLight = 1 }
  'dark'         = @{ look = 'dark';   systemLight = 1 }
  'auto-dark'    = @{ look = 'system'; systemLight = 0 }
  'auto-light'   = @{ look = 'system'; systemLight = 1 }
}
foreach ($name in $cases.Keys) {
  foreach ($take in 1, 2) {
    $case = $cases[$name]
    Set-ItemProperty -Path $personalize -Name AppsUseLightTheme -Type DWord -Value $case.systemLight
    New-Item -ItemType Directory -Force -Path $data | Out-Null
    Remove-Item -Force -ErrorAction SilentlyContinue $store, $log
    @{ 'loginItemDefaulted.v1' = $true; 'setup.v1' = $true; 'appearance.v1' = $case.look;
       'windowX.v1' = 100; 'windowY.v1' = 40; 'windowWidth.v1' = 800; 'windowHeight.v1' = 600 } |
      ConvertTo-Json | Set-Content -Path $store -Encoding utf8
    $dir = Join-Path $Out "$name-$take"
    Write-Host "== $name take $take"
    $id = [Film]::Run($exePath, $dir, $Ms)
    if (Test-Path $log) { Copy-Item $log (Join-Path $dir 'startup.log'); Get-Content $log | ForEach-Object { Write-Host "    $_" } }
    Stop-Process -Id $id -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
  }
}
