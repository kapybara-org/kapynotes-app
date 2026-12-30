# KAPY-116 one-off: 1.42.0's new parts once each on the installed app, as a
# person reaches them. Windows PowerShell 5.1. Prints and takes pictures; PASS
# and FAIL only for what a screen reader can tell.
#
#   features.ps1 -Out <dir>
#
# Tasks: a first task with a time becomes Do now and shows its time on the
# card, and neither it nor a second one brings "Added to the end of the list".
# Calendar: opens; its sidebar in a normal and a low window (pictures).
# Calculator: Hotel: 9 nights x EUR 128, + 18% VAT, Total. Kapy AI: a recap's
# Ask Kapy AI opens a question of its own while a half-typed one waits.
param([Parameter(Mandatory = $true)] [string] $Out)
$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'ui.ps1')

function Toast-Watch([double] $seconds = 5) {
  $t = Get-Date
  while (((Get-Date) - $t).TotalSeconds -lt $seconds) { $hit = @(Says | Where-Object { $_ -match 'Added to the end of the list' }); if ($hit) { return $hit[0] }; Start-Sleep -Milliseconds 300 }
  return $null
}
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
function Side([string] $tag) {
  $w = Win; $r = New-Object KScreen+RECT; [KScreen]::GetWindowRect($w, [ref]$r) | Out-Null
  $rows = @(Nodes | Where-Object { $_.Name -and $_.W -gt 0 -and $_.H -gt 0 -and $_.X -lt ($r.Left + 420) -and $_.X -gt ($r.Left + 70) } | Sort-Object Y | ForEach-Object { "y$($_.Y)-$($_.Y + $_.H) x$($_.X) '$((($_.Name -replace '\s+', ' ')).Substring(0, [math]::Min(40, $_.Name.Length)))'" } | Select-Object -Unique -First 40)
  Info "Calendar sidebar ($tag, window $($r.Right - $r.Left)x$($r.Bottom - $r.Top), bottom y $($r.Bottom)): $($rows -join ' ; ')"
  $cut = @(Nodes | Where-Object { $_.Name -and $_.H -gt 0 -and $_.X -lt ($r.Left + 420) -and $_.X -gt ($r.Left + 70) -and ($_.Y + $_.H) -gt $r.Bottom + 1 -and $_.Y -lt $r.Bottom })
  Info "Calendar sidebar ($tag): rows cut by the window's bottom edge: $(if ($cut) { ($cut | ForEach-Object { $_.Name }) -join ' | ' } else { 'none' })"
}

Note "==> the app: $AppExe $(Version-Of $AppExe)"
Start-Process $AppExe
$h = Wait-Window 90
Result ($h -ne [IntPtr]::Zero) "started with its window: $([KScreen]::Describe($h))"
Start-Sleep 8; Skip-Welcome; Place-Window; Start-Sleep 2; Shot 'f0-started'

Note '==> Tasks: a first task with a time, then a second'
Click-Name @('Tasks') 4 | Out-Null; Start-Sleep 3
Keys '^n'; Start-Sleep 2
Keys 'Pick up the parcel'; Start-Sleep 1
$field = @(Nodes | Where-Object { $_.Role -eq 42 -and $_.Value -eq 'Pick up the parcel' }) | Select-Object -First 1
Dump 'composer'
if (-not (Invoke-Name 'When')) { Keys '{TAB}'; Start-Sleep -Milliseconds 400; Keys '{TAB}'; Start-Sleep -Milliseconds 400; Keys '{ENTER}'; Note 'When by Tab, Tab, Enter' }
Start-Sleep 2; Dump 'when'; Shot 'f1-when'
$chips = @(Nodes | Where-Object { $_.Name -match '^\d{1,2}(:\d\d)?\s?(AM|PM)?$' -and $_.W -gt 0 })
Info "When's time chips: $(($chips | ForEach-Object { $_.Name }) -join ' | ')"
$chip = $chips | Select-Object -Last 1
if ($chip) { if (-not (Invoke-Name $chip.Name)) { [KScreen]::Click([int]($chip.X + $chip.W / 2), [int]($chip.Y + $chip.H / 2)) }; Note "chose time '$($chip.Name)'"; Start-Sleep 1 }
Invoke-Name 'Today' | Out-Null; Start-Sleep -Milliseconds 600
if ($chip) { Invoke-Name $chip.Name | Out-Null; Start-Sleep -Milliseconds 600 }
Dump 'after time'; Shot 'f1b-when-chosen'
if (-not (Invoke-Name 'Save')) { Keys '{ENTER}' }
Start-Sleep 1.5; Dump 'after save'
if (-not (Invoke-Name 'Add task')) {
  $f = @(Nodes | Where-Object { $_.Role -eq 42 -and $_.Value -eq 'Pick up the parcel' }) | Select-Object -First 1
  if ($f) { [KScreen]::Click([int]($f.X + $f.W - 20), [int]($f.Y + $f.H / 2)); Start-Sleep -Milliseconds 500 }
  Keys '{ENTER}'; Note 'Add not invoked; Enter in the field'
}
$toast1 = Toast-Watch 5
Shot 'f2-do-now-time'; Dump 'do now time'
$card = @(Says | Where-Object { $_ -match 'Pick up the parcel|Do now' } | Select-Object -First 12)
Info "Tasks after the first task: $($card -join ' | ')"
$hour = if ($chip) { ($chip.Name -replace '^(\d{1,2}).*$', '$1') } else { 'x' }
$timeRe = "(^|\D)$hour(:\d\d)\s?(AM|PM)?"
$timeOnCard = @(Says | Where-Object { $_ -match 'Do now' -and $_ -match $timeRe })
if (-not $timeOnCard) { $timeOnCard = @(Says | Where-Object { $_ -match 'Pick up the parcel' -and $_ -match $timeRe }) }
Result ([bool]$chip -and $timeOnCard.Count -gt 0) "a first task with a time ($($chip.Name)) is Do now and its card shows the time: $($timeOnCard -join ' | ')"
Result (-not $toast1) "no 'Added to the end of the list' for the task the card shows$(if ($toast1) { ": $toast1" })"
Keys '^n'; Start-Sleep 2; Keys 'Water the plants'; Start-Sleep 1; Keys '{ENTER}'
$toast2 = Toast-Watch 5
Shot 'f3-second'
Info "Tasks after a second task: $((@(Says | Where-Object { $_ -match 'Water the plants|Pick up the parcel|Which is more' } | Select-Object -First 8)) -join ' | ')"
Result (-not $toast2) "no 'Added to the end of the list' for a second task the page shows$(if ($toast2) { ": $toast2" })"

Note '==> Calendar and its sidebar'
Keys '%6'; Start-Sleep 5
if (-not (Find-Name @('Month', 'View, ', 'Previous day') 3 -Prefix)) { Click-Name @('Calendar') 4 | Out-Null; Start-Sleep 4 }
Result ([bool](Find-Name @('Month', 'View, ', 'Previous day') 3 -Prefix)) "Calendar opens: $((@(Says | Select-Object -First 6)) -join ' | ')"
if (Find-Name @('Show list') 2 -Prefix) { if (-not (Invoke-Name (Find-Name @('Show list') 2 -Prefix).Name)) { Click-Name @('Show list') 3 -Prefix | Out-Null }; Start-Sleep 3 }
Info "Calendar: the sidebar toggle now: $((@(Nodes | Where-Object { $_.Name -match '^(Show|Hide) list' } | ForEach-Object { $_.Name })) -join ' | ')"
Shot 'f4-calendar'; Dump 'calendar'; Side 'normal'
$b = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
[KScreen]::MoveWindow((Win), $b.X, $b.Y, 1000, 500, $true) | Out-Null; Start-Sleep 3
Shot 'f5-calendar-low'; Dump 'calendar low'; Side 'low'
Place-Window

Note '==> Calculator'
Keys '%1'; Start-Sleep 3; Keys '^n'; Start-Sleep 2
Keys 'Hotel trip'; Keys '{ENTER}'; Start-Sleep 1
Paste "Hotel: 9 nights $([char]0x00D7) $([char]0x20AC)128"; Keys '{ENTER}'
Keys '{+} 18{%} VAT'; Start-Sleep 1; Keys '{ENTER}'
Keys 'Total'; Start-Sleep 3
Shot 'f6-calculator'; Dump 'calculator'
$nums = @(Says | Where-Object { $_ -match '\d' } | Select-Object -Unique -First 16)
Info "Calculator: what the note says: $($nums -join ' | ')"
Result ([bool](@(Says | Where-Object { $_ -match '1,?359\.36' }))) "Total counts the VAT in (9 x 128 = 1,152, + 18% = 1,359.36)"

Note '==> Kapy AI: a recap''s Ask while a half-typed question waits'
Keys '^j'; Start-Sleep 4
Keys 'Half typed question about lunch'; Start-Sleep 2
Shot 'f7-half-typed'; Dump 'kapy half typed'
$half = @(Says | Where-Object { $_ -match 'Half typed question' })
Info "Kapy AI, the half-typed question: $($half -join ' | ')"
Keys '%1'; Start-Sleep 3
if (Find-Name @('Show list') 2 -Prefix) { Click-Name @('Show list') 3 -Prefix | Out-Null; Start-Sleep 3 }
$recap = Find-Name @('Recap of', 'Make a recap of', 'Watch the recap of') 4 -Prefix
Info "Kapy AI: recap icons in the notes list: $((@(Nodes | Where-Object { $_.Name -match 'recap' } | ForEach-Object { $_.Name })) -join ' | ')"
Dump 'recap search'
$asked = $false
if ($recap) { [KScreen]::Click([int]($recap.X + $recap.W / 2), [int]($recap.Y + $recap.H / 2)); Note "clicked '$($recap.Name)'"; Start-Sleep 3; Dump 'recap'; Shot 'f8-recap'; $asked = Click-Name @('Ask Kapy AI') 4 -Prefix }

if ($asked) {
  Start-Sleep 4; Shot 'f9-recap-ask'; Dump 'recap ask'
  $now = @(Says | Where-Object { $_ -match 'Half typed question' })
  Result ($now.Count -eq 0) "a recap's Ask Kapy AI opens a question of its own: the half-typed one is not in it$(if ($now) { " (seen: $($now -join ' | '))" })"
  Info "Kapy AI after the recap's Ask: $((@(Says | Where-Object { $_ -match 'Kapy|Ask|recap|today|week|month|chat' } | Select-Object -First 10)) -join ' | ')"
  Keys '^j'; Start-Sleep 2; Keys '^+j'; Start-Sleep 4
  Shot 'f10-back'; Dump 'kapy back'
  $again = @(Says | Where-Object { $_ -match 'Half typed question' })
  Result ($again.Count -gt 0) "the half-typed question is still there afterwards (Kapy AI opened on a new question): $($again -join ' | ')"
} else { Info "Kapy AI share: no recap with Ask Kapy AI reachable here (recap: '$($recap.Name)'); left out" }
Info 'Make a post: left out: it needs an account, and this rig does not sign in'
Get-Process kapy_notes -ErrorAction SilentlyContinue | Stop-Process -Force
$failed = @(Get-Content $script:Results | Where-Object { $_ -like 'FAIL*' }).Count
Note "== $failed failed"
exit [int]($failed -ne 0)
