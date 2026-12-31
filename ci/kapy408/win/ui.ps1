# KAPY-116 one-off: window, screen and screen-reader helpers for the Windows
# release check. Windows PowerShell 5.1 (UI Automation and MSAA need .NET
# Framework). Dot-source it; set $Out first.
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
using System.Collections.Generic;

public static class KScreen {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);
  [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr value);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc proc, IntPtr lParam);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd, StringBuilder name, int max);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hwnd, StringBuilder name, int max);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hwnd);
  [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int ht, bool repaint);
  [DllImport("user32.dll")] static extern void mouse_event(uint flags, int dx, int dy, uint data, UIntPtr extra);
  public static void PerMonitorAware() { SetProcessDpiAwarenessContext(new IntPtr(-4)); }
  public static bool Front(IntPtr hwnd) {
    keybd_event(0x12, 0, 0, UIntPtr.Zero);
    keybd_event(0x12, 0, 2, UIntPtr.Zero);
    return SetForegroundWindow(hwnd);
  }
  public static void Click(int x, int y) {
    SetCursorPos(x, y);
    System.Threading.Thread.Sleep(80);
    mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
    System.Threading.Thread.Sleep(60);
    mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
  }
  // The visible top-level window of a class, optionally of one process.
  public static IntPtr Find(string className, uint pid) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((hwnd, l) => {
      var name = new StringBuilder(64);
      GetClassName(hwnd, name, name.Capacity);
      if (name.ToString() != className) return true;
      uint p; GetWindowThreadProcessId(hwnd, out p);
      if (pid != 0 && p != pid) return true;
      if (className != "KapyNotesMeetingControl" && !IsWindowVisible(hwnd)) return true;
      found = hwnd;
      return false;
    }, IntPtr.Zero);
    return found;
  }
  public static string Describe(IntPtr hwnd) {
    if (hwnd == IntPtr.Zero) return "none";
    var name = new StringBuilder(64);
    GetClassName(hwnd, name, name.Capacity);
    var title = new StringBuilder(128);
    GetWindowText(hwnd, title, title.Capacity);
    RECT r; GetWindowRect(hwnd, out r);
    uint pid; GetWindowThreadProcessId(hwnd, out pid);
    return name + " \"" + title + "\" pid " + pid + " visible=" + IsWindowVisible(hwnd) +
      " at " + r.Left + "," + r.Top + " " + (r.Right - r.Left) + "x" + (r.Bottom - r.Top);
  }
  public static void Shot(string path) {
    int w = GetSystemMetrics(78), h = GetSystemMetrics(79);
    int x = GetSystemMetrics(76), y = GetSystemMetrics(77);
    using (var bitmap = new Bitmap(w, h))
    using (var g = Graphics.FromImage(bitmap)) {
      g.CopyFromScreen(x, y, 0, 0, new Size(w, h));
      bitmap.Save(path, System.Drawing.Imaging.ImageFormat.Png);
    }
  }
}

// What a screen reader is given: Flutter on Windows answers through MSAA.
public static class KAccess {
  public class Node { public string Name, Value; public int Role, Depth, X, Y, W, H; }
  [DllImport("oleacc.dll")] static extern int AccessibleObjectFromWindow(IntPtr hwnd, int id, ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object found);
  [DllImport("oleacc.dll")] static extern int AccessibleChildren(Accessibility.IAccessible parent, int start, int count, [Out] object[] children, out int obtained);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string className, string title);
  public static List<Node> List(IntPtr top) {
    var list = new List<Node>();
    if (top == IntPtr.Zero) return list;
    IntPtr view = FindWindowEx(top, IntPtr.Zero, "FLUTTERVIEW", null);
    if (view == IntPtr.Zero) view = top;
    var iid = new Guid("618736E0-3C3D-11CF-810C-00AA00389B71");
    object found;
    if (AccessibleObjectFromWindow(view, -4, ref iid, out found) != 0 || found == null) return list;
    Walk((Accessibility.IAccessible)found, 0, list);
    return list;
  }
  static void Walk(Accessibility.IAccessible parent, int depth, List<Node> list) {
    if (depth > 60 || list.Count > 4000) return;
    int count = 0;
    try { count = parent.accChildCount; } catch { }
    if (count <= 0) return;
    var children = new object[count];
    int got;
    if (AccessibleChildren(parent, 0, count, children, out got) != 0) return;
    for (int i = 0; i < got; i++) {
      var child = children[i] as Accessibility.IAccessible;
      var owner = child ?? parent;
      object id = child != null ? (object)0 : children[i];
      var node = new Node { Depth = depth };
      try { node.Name = owner.get_accName(id); } catch { }
      try { node.Value = owner.get_accValue(id); } catch { }
      try { node.Role = Convert.ToInt32(owner.get_accRole(id)); } catch { }
      try { owner.accLocation(out node.X, out node.Y, out node.W, out node.H, id); } catch { }
      list.Add(node);
      if (child != null) Walk(child, depth + 1, list);
    }
  }
}
'@ -ReferencedAssemblies System.Drawing, Accessibility
[KScreen]::PerMonitorAware()

$Main = 'FLUTTER_RUNNER_WIN32_WINDOW'
$ControlClass = 'KapyNotesMeetingControl'
$script:AppPid = 0
New-Item -ItemType Directory -Force $Out | Out-Null
$script:Log = Join-Path $Out 'log.txt'
$script:Results = Join-Path $Out 'results.txt'
$script:T0 = Get-Date

function Note([string] $line) {
  $s = '{0,7:0.0}' -f ((Get-Date) - $script:T0).TotalSeconds
  "$s $line" | Tee-Object -FilePath $script:Log -Append | Out-Host
}
function Result([bool] $ok, [string] $line) {
  $word = if ($ok) { 'PASS' } else { 'FAIL' }
  Note "$word $line"
  "$word $line" | Add-Content $script:Results
}
function Info([string] $line) { Note "INFO $line"; "INFO $line" | Add-Content $script:Results }
function Shot([string] $name) { try { [KScreen]::Shot((Join-Path $Out "$name.png")); Note "picture $name.png" } catch { Note "no picture $name ($_)" } }
function Win([string] $class = $Main) { [KScreen]::Find($class, [uint32]$script:AppPid) }
function Nodes([string] $class = $Main) { try { [KAccess]::List((Win $class)) } catch { @() } }
# Every name and value the window gives a screen reader, one per line.
function Says([string] $class = $Main) {
  @(Nodes $class | ForEach-Object {
    $t = @($_.Name, $_.Value) | Where-Object { $_ } | Select-Object -Unique
    if ($t) { ($t -join ' = ') -replace '\s+', ' ' }
  })
}
function Dump([string] $why, [string] $class = $Main) {
  $file = Join-Path $Out ('tree-' + ($why -replace '[^a-zA-Z0-9]+', '-') + '.txt')
  Nodes $class | ForEach-Object { ('  ' * $_.Depth) + "[$($_.Role)] '$($_.Name)'" + $(if ($_.Value) { " = '$($_.Value)'" } else { '' }) + " at $($_.X),$($_.Y) $($_.W)x$($_.H)" } | Set-Content $file -Encoding UTF8
  Note "tree ($why, $class): $((Get-Content $file).Count) nodes in $(Split-Path $file -Leaf)"
}
# The first node whose name is one of $names (exactly, or starting with it
# with -Prefix, or containing it with -Contains), visible and with a size.
function Find-Name([string[]] $names, [double] $within = 6, [string] $class = $Main, [switch] $Prefix, [switch] $Contains) {
  $deadline = (Get-Date).AddSeconds($within)
  do {
    foreach ($n in (Nodes $class)) {
      if (-not $n.Name -or $n.W -le 0 -or $n.H -le 0) { continue }
      foreach ($want in $names) {
        $hit = if ($Contains) { $n.Name -like "*$want*" } elseif ($Prefix) { $n.Name -like "$want*" } else { $n.Name -eq $want }
        if ($hit) { return $n }
      }
    }
    Start-Sleep -Milliseconds 250
  } while ((Get-Date) -lt $deadline)
  return $null
}
function Click-Name([string[]] $names, [double] $within = 6, [string] $class = $Main, [switch] $Prefix, [switch] $Contains) {
  $n = Find-Name $names $within $class -Prefix:$Prefix -Contains:$Contains
  if (-not $n) { Note "no '$($names -join "' / '")' in $class"; Dump ("missing " + $names[0]) $class; return $false }
  $x = [int]($n.X + $n.W / 2); $y = [int]($n.Y + $n.H / 2)
  [KScreen]::Click($x, $y)
  Note "clicked '$($n.Name)' at $x,$y"
  return $true
}
function Keys([string] $keys) {
  $w = Win
  if ($w -ne [IntPtr]::Zero) { [KScreen]::Front($w) | Out-Null; Start-Sleep -Milliseconds 300 }
  [System.Windows.Forms.SendKeys]::SendWait($keys)
  Note "keys $keys"
}
function Wait-Window([int] $seconds = 90) {
  $deadline = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $deadline) {
    foreach ($p in @(Get-Process kapy_notes -ErrorAction SilentlyContinue)) {
      $h = [KScreen]::Find($Main, [uint32]$p.Id)
      if ($h -ne [IntPtr]::Zero) { $script:AppPid = $p.Id; return $h }
    }
    Start-Sleep -Milliseconds 500
  }
  return [IntPtr]::Zero
}
# Past the welcome screens a fresh profile starts on.
function Skip-Welcome {
  foreach ($i in 1..4) {
    if (-not (Click-Name @('Skip', 'Not now', 'Maybe later') 8)) { break }
    Start-Sleep 2
  }
}
# The whole window on the runner's small screen, so nothing to click is off it.
function Place-Window {
  $w = Win
  if ($w -eq [IntPtr]::Zero) { return }
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
  [KScreen]::MoveWindow($w, $b.X, $b.Y, $b.Width, $b.Height, $true) | Out-Null
  Start-Sleep 2
  Note "window placed: $([KScreen]::Describe($w))"
}
function Copies { @(Get-Process kapy_notes -ErrorAction SilentlyContinue) }
function Version-Of([string] $exe) { $v = (Get-Item $exe -ErrorAction SilentlyContinue).VersionInfo; if ($v) { '{0}.{1}.{2}.{3}' -f $v.FileMajorPart, $v.FileMinorPart, $v.FileBuildPart, $v.FilePrivatePart } }
$AppExe = Join-Path $env:LOCALAPPDATA 'Programs\Kapy Notes\kapy_notes.exe'
$Support = Join-Path $env:APPDATA 'com.kapybara\Kapy Notes'
function Install([string] $exe, [string] $log, [string[]] $more = @()) {
  $t = Get-Date
  $p = Start-Process $exe -ArgumentList (@('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$(Join-Path $Out "$log.log")") + $more) -PassThru
  if (-not $p.WaitForExit(300000)) { Note "installer still running after 300 s" }
  Note "installer $(Split-Path $exe -Leaf) exit $($p.ExitCode) after $([int]((Get-Date) - $t).TotalSeconds) s"
  return $p.ExitCode
}
# Seconds of sound in an audio file, and its loudness, by ffmpeg.
function Probe([string] $file) {
  $d = & ffprobe -v error -show_entries format=duration -of csv=p=0 $file 2>$null
  $seconds = 0.0
  if (-not [double]::TryParse(("$d").Trim(), [ref] $seconds)) {
    # No duration in the header: decode it all and take the time reached.
    $t = & ffmpeg -hide_banner -i $file -f null NUL 2>&1 | Select-String 'time=(\d+):(\d+):([\d.]+)' | Select-Object -Last 1
    if ($t) { $g = $t.Matches[-1].Groups; $seconds = [int]$g[1].Value * 3600 + [int]$g[2].Value * 60 + [double]$g[3].Value }
  }
  $v = (& ffmpeg -hide_banner -nostats -i $file -af volumedetect -f null NUL 2>&1 | Select-String 'mean_volume|max_volume' | ForEach-Object { ($_.Line -split '\] ')[-1] }) -join ', '
  $err = (& ffmpeg -v error -i $file -f null NUL 2>&1 | Measure-Object).Count
  [pscustomobject]@{ File = $file; Seconds = $seconds; Volume = $v; DecodeErrors = $err }
}

# Sound the app plays, heard where it goes: the speakers are the cable's input,
# so its output (the microphone device) carries it. Peak dB over $seconds.
function Cable-Device {
  $c = & ffmpeg -hide_banner -list_devices true -f dshow -i dummy 2>&1 | Select-String '"(CABLE Output[^"]*)"' | Select-Object -First 1
  if ($c) { $c.Matches[0].Groups[1].Value } else { '' }
}
function Peak([string] $file) {
  (& ffmpeg -hide_banner -nostats -i $file -af volumedetect -f null NUL 2>&1 | Select-String 'max_volume' | ForEach-Object { [double](($_.Line -split 'max_volume: ')[-1] -replace ' dB', '') }) | Select-Object -First 1
}
# Presses $node (a Play button) while listening; returns "peak before / while".
function Play-And-Listen($node, [string] $name) {
  $device = Cable-Device
  if (-not $device) { return $null }
  # The app in front first: a click on a window behind may only bring it up.
  [KScreen]::Front((Win)) | Out-Null
  Start-Sleep -Milliseconds 800
  $again = Find-Name @($node.Name) 3
  if ($again) { $node = $again }
  $before = Join-Path $Out "$name-before.wav"; $while = Join-Path $Out "$name-playing.wav"
  & ffmpeg -hide_banner -loglevel error -y -f dshow -i "audio=$device" -t 3 $before 2>&1 | Out-Null
  $job = Start-Job -ArgumentList $device, $while -ScriptBlock { param($d, $f) & ffmpeg -hide_banner -loglevel error -y -f dshow -i "audio=$d" -t 8 $f 2>&1 | Out-Null }
  Start-Sleep -Milliseconds 1500
  [KScreen]::Click([int]($node.X + $node.W / 2), [int]($node.Y + $node.H / 2))
  Note "clicked '$($node.Name)' while listening on $device"
  Start-Sleep 3
  Shot "$name-playing"
  Receive-Job $job -Wait | Out-Null
  [pscustomobject]@{ Before = (Peak $before); While = (Peak $while) }
}

# The recording under way as the page shows it: its time chip, "Recording,
# 0:12. Off the record" or "Off the record, 0:12. Resume". Since 1.43.0 the
# control steps aside for it while Kapy Notes is in front.
function Page-Says { @(Says | Where-Object { $_ -match '^(Recording|Off the record), \d+:\d\d' }) -join ' | ' }
function Live-Says { @((Control-Says), (Page-Says) | Where-Object { $_ }) -join ' | ' }
