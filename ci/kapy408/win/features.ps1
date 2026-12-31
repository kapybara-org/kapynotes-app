# KAPY-408 one-off: 1.43.0's new parts once each on the installed app, as a
# person reaches them. Windows PowerShell 5.1.
#
#   features.ps1 -Out <dir>
#
# Icons: the taskbar, tray, desktop and Start. Tasks: "Add a time..." in a
# task's menu opens beside the task. Calculator: Subtotal 1,500 and Tax: 10%
# of Subtotal make a Total of 1,650; "+ 500" typed under an amount counts.
param([Parameter(Mandatory = $true)] [string] $Out)
$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'ui.ps1')

. (Join-Path $PSScriptRoot 'icons.ps1')
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class KRight {
  [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] static extern void mouse_event(uint f, int dx, int dy, uint d, UIntPtr e);
  public static void Click(int x, int y) { SetCursorPos(x, y); System.Threading.Thread.Sleep(150); mouse_event(0x0008, 0, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(80); mouse_event(0x0010, 0, 0, 0, UIntPtr.Zero); }
}
'@
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class KAct {
  [DllImport("oleacc.dll")] static extern int AccessibleObjectFromWindow(IntPtr hwnd, int id, ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object found);
  [DllImport("oleacc.dll")] static extern int AccessibleChildren(Accessibility.IAccessible parent, int start, int count, [Out] object[] children, out int obtained);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string className, string title);
  // The default action (what a screen reader's "press" does) of the first node named exactly so.
  public static string Press(IntPtr top, string name) {
    if (top == IntPtr.Zero) return "no window";
    IntPtr view = FindWindowEx(top, IntPtr.Zero, "FLUTTERVIEW", null);
    if (view == IntPtr.Zero) view = top;
    var iid = new Guid("618736E0-3C3D-11CF-810C-00AA00389B71");
    object found;
    if (AccessibleObjectFromWindow(view, -4, ref iid, out found) != 0 || found == null) return "no accessible";
    return Walk((Accessibility.IAccessible)found, name, 0) ?? "not found";
  }
  static string Walk(Accessibility.IAccessible parent, string name, int depth) {
    if (depth > 60) return null;
    int count = 0;
    try { count = parent.accChildCount; } catch { }
    if (count <= 0) return null;
    var children = new object[count]; int got;
    if (AccessibleChildren(parent, 0, count, children, out got) != 0) return null;
    for (int i = 0; i < got; i++) {
      var child = children[i] as Accessibility.IAccessible;
      var owner = child ?? parent;
      object id = child != null ? (object)0 : children[i];
      string n = null;
      try { n = owner.get_accName(id); } catch { }
      if (n == name) { try { owner.accDoDefaultAction(id); return "pressed"; } catch (Exception e) { return "press failed: " + e.Message; } }
      if (child != null) { var r = Walk(child, name, depth + 1); if (r != null) return r; }
    }
    return null;
  }
}
'@ -ReferencedAssemblies Accessibility
function Invoke-Name([string] $name) {
  $r = [KAct]::Press((Win), $name)
  Note "press '$name': $r"
  return ($r -eq 'pressed')
}
function Paste([string] $text) { Set-Clipboard -Value $text; Start-Sleep -Milliseconds 300; Keys '^v'; Start-Sleep -Milliseconds 600 }

Note "==> the app: $AppExe $(Version-Of $AppExe)"
Start-Process $AppExe
$h = Wait-Window 90
Result ($h -ne [IntPtr]::Zero) "started with its window: $([KScreen]::Describe($h))"
Start-Sleep 8; Skip-Welcome; Place-Window; Start-Sleep 2; Shot 'f0-started'
Icon-Shots 'fresh'

Note '==> Tasks: Add a time, from a task''s menu'
Click-Name @('Tasks') 4 | Out-Null; Start-Sleep 3
foreach ($x in 'Pick up the parcel', 'Water the plants', 'Buy stamps') { Keys '^n'; Start-Sleep 2; Keys $x; Start-Sleep 1; Keys '{ENTER}'; Start-Sleep 2 }
Keys '{ESC}'; Start-Sleep 1; Dump 'tasks'; Shot 'f1-tasks'
$row = Find-Name @('Buy stamps') 4 -Contains
if ($row) {
  $rx = [int]($row.X + [math]::Min(120, $row.W / 2)); $ry = [int]($row.Y + $row.H / 2)
  Note "task '$($row.Name)' at $($row.X),$($row.Y) $($row.W)x$($row.H); right click at $rx,$ry"
  [KRight]::Click($rx, $ry); Start-Sleep 2; Shot 'f2-menu'; Dump 'task menu'
  $item = Find-Name @('Add a time') 4 -Prefix
  Result ([bool]$item) "a task without a time offers '$($item.Name)' in its menu"
  if ($item) {
    $had = @(Nodes | ForEach-Object { "$($_.Name)|$($_.X)|$($_.Y)" })
    [KScreen]::Click([int]($item.X + $item.W / 2), [int]($item.Y + $item.H / 2)); Start-Sleep 2
    Shot 'f3-add-a-time'; Dump 'add a time'
    $panel = @(Nodes | Where-Object { $_.Name -match '^(No time|Today|Tomorrow|Save|When|Other…|\d{1,2}(:\d\d)? ?(AM|PM))' -and $_.W -gt 0 -and $_.W -lt 400 -and $had -notcontains "$($_.Name)|$($_.X)|$($_.Y)" })
    if ($panel) {
      $l = ($panel | Measure-Object X -Minimum).Minimum; $u = ($panel | Measure-Object Y -Minimum).Minimum
      $r = ($panel | ForEach-Object { $_.X + $_.W } | Measure-Object -Maximum).Maximum; $d = ($panel | ForEach-Object { $_.Y + $_.H } | Measure-Object -Maximum).Maximum
      $dx = [math]::Max(0, [math]::Max($l - $rx, $rx - $r)); $dy = [math]::Max(0, [math]::Max($u - $ry, $ry - $d))
      Result ($dx -le 260 -and $dy -le 260) "Add a time opens beside the task: its window is $l,$u to $r,$d; the task was clicked at $rx,$ry ($dx across, $dy down from it)"
    } else { Result $false 'Add a time opened no window the rig can see' }
    Keys '{ESC}'; Start-Sleep 1; Keys '{ESC}'
  }
} else { Result $false 'the task is not in the list' }

Note '==> Calculator'
Keys '%1'; Start-Sleep 3; Keys '^n'; Start-Sleep 2
foreach ($x in 'House', 'Rent: 1200', 'Food: 300', 'Subtotal: Rent {+} Food', 'Tax: 10{%} of Subtotal') { Keys $x; Start-Sleep -Milliseconds 500; Keys '{ENTER}'; Start-Sleep -Milliseconds 500 }
Keys 'Total'; Start-Sleep 3
Shot 'f4-subtotal'; Dump 'subtotal'
Info "Subtotal note: $((@(Says | Where-Object { $_ -match '\d' } | Select-Object -Unique -First 16)) -join ' | ')"
Result ([bool](@(Says | Where-Object { $_ -match '1,?650' }))) 'Subtotal 1,500, Tax: 10% of Subtotal, Total: 1,650'
Keys '^n'; Start-Sleep 2; Keys 'Design budget'; Keys '{ENTER}'; Start-Sleep 1
Paste "Design: $([char]0x20AC)1800"; Keys '{ENTER}'; Start-Sleep 1
foreach ($c in '{+}', ' ', '5', '0', '0') { Keys $c; Start-Sleep -Milliseconds 200 }
Start-Sleep 3; Shot 'f5-plus'; Dump 'plus'
Info "+ 500 note: $((@(Says | Where-Object { $_ -match '\d' } | Select-Object -Unique -First 16)) -join ' | ')"
Result ([bool](@(Says | Where-Object { $_ -match '2,?300(\.00)?' }))) "'+ 500' typed under 1,800 counts: 2,300"

Get-Process kapy_notes -ErrorAction SilentlyContinue | Stop-Process -Force
$failed = @(Get-Content $script:Results | Where-Object { $_ -like 'FAIL*' }).Count
Note "== $failed failed"
exit [int]($failed -ne 0)
