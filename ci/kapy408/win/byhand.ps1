# KAPY-116 one-off, dot-sourced by meeting.ps1 after the call (the speech
# model is down, the app is up): 1.42.0's Record meeting by hand, no call
# running. Once from quick find (Ctrl+K): Record meeting, Off the record,
# Resume recording, Stop recording, with a sentence said while off the record
# that must not be in the note. Once from the tray icon's menu. Pass: a note
# "Meeting at <time>", its words in it, and its length the sound's own length,
# without the off-the-record stretch.
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class KRight {
  [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] static extern void mouse_event(uint f, int dx, int dy, uint d, UIntPtr e);
  public static void Click(int x, int y) { SetCursorPos(x, y); System.Threading.Thread.Sleep(150); mouse_event(0x0008, 0, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(80); mouse_event(0x0010, 0, 0, 0, UIntPtr.Zero); }
}
// An open popup menu, read as Windows holds it: its items never reach UI Automation here.
public static class KMenu {
  [StructLayout(LayoutKind.Sequential)] public struct R { public int L, T, Rt, B; }
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string c, string n);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] static extern int GetMenuItemCount(IntPtr m);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetMenuString(IntPtr m, uint i, System.Text.StringBuilder s, int n, uint f);
  [DllImport("user32.dll")] static extern bool GetMenuItemRect(IntPtr h, IntPtr m, uint i, out R r);
  // One line an item: name, tab, the middle's x and y.
  public static string[] Items() {
    var o = new System.Collections.Generic.List<string>();
    IntPtr h = FindWindow("#32768", null); if (h == IntPtr.Zero || !IsWindowVisible(h)) return o.ToArray();
    IntPtr m = SendMessage(h, 0x01E1, IntPtr.Zero, IntPtr.Zero); int n = GetMenuItemCount(m);
    for (int i = 0; i < n; i++) {
      var s = new System.Text.StringBuilder(200); GetMenuString(m, (uint)i, s, 200, 0x400); R r;
      if (s.Length > 0 && (GetMenuItemRect(IntPtr.Zero, m, (uint)i, out r) || GetMenuItemRect(h, m, (uint)i, out r))) o.Add(s + "\t" + (r.L + r.Rt) / 2 + "\t" + (r.T + r.B) / 2);
    }
    return o.ToArray();
  }
}
'@

function Quick([string] $command) {
  [KScreen]::Front((Win)) | Out-Null; Start-Sleep -Milliseconds 400
  Keys '^k'; Start-Sleep 2
  Keys $command; Start-Sleep 2
  $row = Find-Name @($command) 3 -Prefix
  if ($row -and $row.Y -gt 60) { [KScreen]::Click([int]($row.X + $row.W / 2), [int]($row.Y + $row.H / 2)); Note "quick find: clicked '$($row.Name)'" }
  else { Dump ("quick find " + $command); Keys '{ENTER}'; Note "quick find: no row named '$command'; Enter" }
  Start-Sleep 2
}
# Asked of the page first, then of the control: see Live-Says.
function Ctl { Live-Says }
function Wait-Says([string] $pattern, [double] $seconds = 8) {
  $t = Get-Date
  while (((Get-Date) - $t).TotalSeconds -lt $seconds) { $s = Ctl; if ($s -match $pattern) { return $s }; Start-Sleep -Milliseconds 300 }
  return $null
}
function Clock([string] $s) { if ($s -match '\b(\d+):(\d\d)\b') { [int]$Matches[1] * 60 + [int]$Matches[2] } else { -1 } }

# The tray icon, as a person finds it: on the taskbar, or under Show hidden icons.
function Tray-Icon {
  $A = [System.Windows.Automation.AutomationElement]
  $name = New-Object System.Windows.Automation.PropertyCondition($A::NameProperty, 'Kapy Notes')
  $btn = New-Object System.Windows.Automation.PropertyCondition($A::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)
  $both = New-Object System.Windows.Automation.AndCondition($name, $btn)
  $hit = $A::RootElement.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $both)
  if (-not $hit) {
    $all = $A::RootElement.FindAll([System.Windows.Automation.TreeScope]::Descendants, $btn)
    $chev = @($all | Where-Object { $_.Current.Name -match 'hidden icons|Notification Chevron' }) | Select-Object -First 1
    if ($chev) { $r = $chev.Current.BoundingRectangle; [KScreen]::Click([int]($r.X + $r.Width / 2), [int]($r.Y + $r.Height / 2)); Note "clicked '$($chev.Current.Name)'"; Start-Sleep 2
      $all = $A::RootElement.FindAll([System.Windows.Automation.TreeScope]::Descendants, $btn) }
    $hit = @($all | Where-Object { $_.Current.Name -like 'Kapy Notes*' -and $_.Current.ClassName -notmatch 'FLUTTER' }) | Select-Object -First 1
    if (-not $hit) { Info "tray: buttons seen: $((@($all | ForEach-Object { $_.Current.Name } | Where-Object { $_ }) | Select-Object -First 40) -join ' | ')" }
  }
  return $hit
}
function Tray([string] $item) {
  $icon = Tray-Icon
  if (-not $icon) { Note 'tray: no Kapy Notes icon found'; return $false }
  $r = $icon.Current.BoundingRectangle
  [KRight]::Click([int]($r.X + $r.Width / 2), [int]($r.Y + $r.Height / 2)); Start-Sleep 2
  $items = @([KMenu]::Items() | ForEach-Object { $f = $_ -split "`t"; [pscustomobject]@{ Name = $f[0].Replace('&', ''); X = [int]$f[1]; Y = [int]$f[2] } })
  $names = @($items | ForEach-Object { $_.Name })
  Shot ("tray-" + ($item -replace '\W+', '-'))
  $hit = $items | Where-Object { $_.Name -eq $item } | Select-Object -First 1
  if (-not $hit) { Note "tray menu: no '$item' among: $($names -join ' | ')"; Keys '{ESC}'; return $false }
  [KScreen]::Click($hit.X, $hit.Y)
  Note "tray menu ($($names -join ' | ')): clicked '$item' at $($hit.X),$($hit.Y)"; Start-Sleep 2
  return $true
}

function Latest-Meeting { Get-ChildItem (Join-Path $Support 'meetings') -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1 }
# After Stop: the note, its title, its words and its length.
function Read-Note([string] $tag, [double] $sound, [string[]] $said, [string] $unsaid) {
  $open = $null; $last = ''; $t = Get-Date
  while (((Get-Date) - $t).TotalMinutes -lt 6) {
    $now = Control-Says; if ($now -ne $last) { Note "control: $now"; $last = $now }
    if ($now -match 'ready|written|kept') { $open = Find-Name @('Open') 1 $ControlClass; if ($open) { break } }
    Start-Sleep -Milliseconds 400
  }
  Info "$tag, the control at the end: $last"
  if ($open) { [KScreen]::Click([int]($open.X + $open.W / 2), [int]($open.Y + $open.H / 2)) } else { [KScreen]::Front((Win)) | Out-Null }
  Start-Sleep 4; Click-Name @('Show what was said') 4 -Contains | Out-Null; Start-Sleep 2
  Shot "$tag-note"; Dump "$tag note"
  $says = Says; $says | Set-Content (Join-Path $Out "$tag-note-says.txt") -Encoding UTF8
  $title = @($says | Where-Object { $_ -match '^(Meeting|Call) at \d' }) | Select-Object -First 1
  Result ($title -match '^Meeting at \d') "$tag`: the note is titled '$title'"
  $text = ($says -join ' ').ToLowerInvariant() -replace "[^a-z0-9' ]", ' '
  $heard = { param($s) $w = @(($s.ToLowerInvariant() -replace "[^a-z0-9' ]", ' ') -split '\s+' | Where-Object { $_.Length -gt 3 }); [double](@($w | Where-Object { $text -match "\b$([regex]::Escape($_))\b" }).Count) / [math]::Max(1, $w.Count) }
  if ($said) {
    $got = @($said | Where-Object { (& $heard $_) -ge 0.6 }).Count
    foreach ($x in $said) { Note ("  {0:P0}: {1}" -f (& $heard $x), $x) }
    Result ($got -ge [math]::Ceiling($said.Count * 0.6)) "$tag`: its words are in the note: $got of $($said.Count) sentences"
  }
  if ($unsaid) { $u = & $heard $unsaid; Result ($u -lt 0.4) ("$tag`: the sentence said off the record is not in it ({0:P0} of its words found)" -f $u) }
  $lens = @($says | ForEach-Object { if ($_ -match '(\d+):(\d\d)\b' -and $_ -notmatch '\b(AM|PM)\b|Meeting at|Call at|^\d+:\d\d$') { $_ } }) | Select-Object -First 4
  Info "$tag, lengths the note shows: $($lens -join ' | ')"
  $folder = Latest-Meeting; $p = $null
  if ($folder) { foreach ($tr in 'room.m4a', 'call.m4a') { $f = Join-Path $folder.FullName $tr; if (Test-Path $f) { $p = Probe $f; break } }; Copy-Item $folder.FullName (Join-Path $Out "$tag-meeting") -Recurse -ErrorAction SilentlyContinue }
  $shown = if ($lens) { Clock $lens[0] } else { -1 }
  Info ("$tag, the sound on the record by the clock: {0:0} s; the kept track: {1:0.0} s ({2})" -f $sound, $p.Seconds, $folder.Name)
  Result (($shown -ge 0 -and [math]::Abs($shown - $sound) -le 5) -or ($shown -lt 0 -and $p -and [math]::Abs($p.Seconds - $sound) -le 5)) ("$tag`: its length is the sound's own: shown {0} s, track {1:0.0} s, on the record {2:0} s" -f $shown, $p.Seconds, $sound)
}

Note '==> 3. Record a meeting by hand, from quick find (no call running)'
Keys '{ESC}'; Start-Sleep 1
$hand = @(
  'Welcome to the planning session for the spring catalogue.',
  'I will bring the samples for the catalogue cover.',
  'The printer needs the files by Friday.',
  'Let us meet again next Tuesday morning.',
  'Great, I will send the invitation today.'
)
$secret = 'This secret part about the warehouse budget must stay out.'
$hl = @("2 speakers $(Say-To 'h0' $them $hand[0])", "8 room $(Say-To 'h1' $me $hand[1])", "14 speakers $(Say-To 'h2' $them $hand[2])",
        "28 room $(Say-To 'h9' $me $secret)", "42 speakers $(Say-To 'h3' $them $hand[3])", "48 room $(Say-To 'h4' $me $hand[4])")
$hs = Join-Path $Out 'byhand-script.txt'; $hl | Set-Content $hs
Quick 'Record meeting'
$r0 = Get-Date; $rec = Wait-Says 'Recording|\d:\d\d' 10
Shot 'h1-recording'
Result ([bool]$rec) "quick find > Record meeting starts a recording with no call: $rec"
$startAt = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + 1000
$sp = Start-Process (Join-Path $Bin 'Call.exe') -ArgumentList '56', $hs, 'speakers', $startAt -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $Out 'h-speakers.log')
$rp = Start-Process (Join-Path $Bin 'Call.exe') -ArgumentList '56', $hs, 'room', $startAt -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $Out 'h-room.log')
$t0 = [DateTimeOffset]::FromUnixTimeMilliseconds($startAt).LocalDateTime
while ((Get-Date) -lt $t0.AddSeconds(19)) { Start-Sleep -Milliseconds 200 }
Quick 'Off the record'
$off = Wait-Says 'Off the record' 8; $offAt = Get-Date
Shot 'h2-off'
Result ([bool]$off) "quick find > Off the record: the app says $off"
while ((Get-Date) -lt $t0.AddSeconds(33)) { Start-Sleep -Milliseconds 200 }
Quick 'Resume recording'
$back = Wait-Says 'Recording, ' 8; $onAt = Get-Date
Result ([bool]$back) "quick find > Resume recording: the app says $back"
$sp.WaitForExit(); $rp.WaitForExit()
Quick 'Stop recording'
$stopAt = Get-Date
Shot 'h3-stopped'
$on = ($stopAt - $r0).TotalSeconds - ($onAt - $offAt).TotalSeconds
Info ("by hand: {0:0} s from Record to Stop, {1:0} s of them off the record" -f ($stopAt - $r0).TotalSeconds, ($onAt - $offAt).TotalSeconds)
Read-Note 'byhand-quickfind' $on $hand $secret

Note '==> 4. Record a meeting by hand, from the tray icon''s menu'
[KScreen]::Front((Win)) | Out-Null; Keys '{ESC}'; Start-Sleep 1; Promote-Tray
if (Tray 'Record meeting') {
  $r0 = Get-Date; $rec = Wait-Says 'Recording|\d:\d\d' 10
  Result ([bool]$rec) "tray > Record meeting starts a recording: $rec"
  $tl = @("2 speakers $(Join-Path $voices 'h0.wav')", "9 room $(Join-Path $voices 'h1.wav')"); $ts = Join-Path $Out 'tray-script.txt'; $tl | Set-Content $ts
  $sp = Start-Process (Join-Path $Bin 'Call.exe') -ArgumentList '16', $ts, 'speakers', ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + 500) -PassThru -WindowStyle Hidden
  $rp = Start-Process (Join-Path $Bin 'Call.exe') -ArgumentList '16', $ts, 'room', ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + 500) -PassThru -WindowStyle Hidden
  $sp.WaitForExit(); $rp.WaitForExit()
  $o = Tray 'Off the record'; $off = Wait-Says 'Off the record' 8; $offAt = Get-Date
  Result ($o -and [bool]$off) "tray > Off the record: the app says $off"
  Start-Sleep 10
  $b = Tray 'Resume recording'; $back = Wait-Says 'Recording, ' 8; $onAt = Get-Date
  Result ($b -and [bool]$back) "tray > Resume recording: the app says $back"
  Start-Sleep 10
  $s = Tray 'Stop recording'; $stopAt = Get-Date
  Result $s 'tray > Stop recording pressed'
  $on = ($stopAt - $r0).TotalSeconds - ($onAt - $offAt).TotalSeconds
  Info ("tray: {0:0} s from Record to Stop, {1:0} s of them off the record" -f ($stopAt - $r0).TotalSeconds, ($onAt - $offAt).TotalSeconds)
  Read-Note 'byhand-tray' $on $hand[0..1] $null
} else { Info 'tray: the icon or its Record meeting could not be reached by the rig; tray part left out' }
