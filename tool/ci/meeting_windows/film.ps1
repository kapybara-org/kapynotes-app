# The Windows meeting film (KAP-1009), CI only, in Windows PowerShell 5.1:
# a made-up call with two voices, recorded by the built app through its own
# control, clicked with the real pointer, filmed with ffmpeg.
#
#   powershell -File tool/ci/meeting_windows/film.ps1 -Exe <kapy_notes.exe> -Bin <check tools> -Out <dir>
#
# The call (Call.exe) holds the microphone and fills the screen; a second
# Call.exe plays the others to the speakers, a third "you" into the microphone's
# cable. The speakers are that cable too, as on a PC without headphones. A quiet
# 250 Hz hum on both throughout (to find holes), a 2 kHz beep on both at four
# moments (to compare the tracks' timing) and a 5 kHz tone on both while off
# the record (which must be in neither track), and a 3 kHz tone in the room
# alone at 8 s. Needs sound.ps1's devices.
param(
  [Parameter(Mandatory = $true)] [string] $Exe,
  [Parameter(Mandatory = $true)] [string] $Bin,
  [string] $Out = 'out'
)
$ErrorActionPreference = 'Stop'
if ($env:CI -ne 'true') { Write-Error 'film.ps1 is for CI runners.'; exit 2 }
. (Join-Path $PSScriptRoot 'screen.ps1')
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Speech
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class KapyPid {
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd, out int pid);
}
public static class KapyPointer {
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint flags, int dx, int dy, uint data, UIntPtr extra);
  public static void Click(int x, int y) {
    SetCursorPos(x, y);
    System.Threading.Thread.Sleep(60);
    mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
    System.Threading.Thread.Sleep(60);
    mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
  }
}
'@
New-Item -ItemType Directory -Force $Out | Out-Null
$log = Join-Path $Out 'film.log'
function Note([string] $line) {
  $stamp = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  "$stamp $line" | Tee-Object -FilePath $log -Append | Out-Host
}

# The voices.
$voices = Join-Path $Out 'voices'
New-Item -ItemType Directory -Force $voices | Out-Null
$speech = New-Object System.Speech.Synthesis.SpeechSynthesizer
$installed = @($speech.GetInstalledVoices() | ForEach-Object { $_.VoiceInfo.Name })
Note "voices: $($installed -join ', ')"
$format = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo(16000, [System.Speech.AudioFormat.AudioBitsPerSample]::Sixteen, [System.Speech.AudioFormat.AudioChannel]::Mono)
function Say-To([string] $name, [string] $voice, [string] $text, [int] $rate) {
  $path = Join-Path $voices "$name.wav"
  if ($installed -contains $voice) { $speech.SelectVoice($voice) }
  $speech.Rate = $rate
  $speech.SetOutputToWaveFile($path, $format)
  $speech.Speak($text)
  $speech.SetOutputToNull()
  return $path
}
$them = $installed[0]
$me = if ($installed.Count -gt 1) { $installed[1] } else { $installed[0] }
$script = @(
  "0 both tone 250 75000 0.05",
  "2 speakers $(Say-To 'o1' $them 'Morning everyone. Shall we start with the launch plan?' 0)",
  "8 room tone 3000 300 0.3",
  "9 both tone 2000 100",
  "10 room $(Say-To 'y1' $me 'Morning. Yes, lets start with the launch.' 1)",
  "14 speakers $(Say-To 'o2' $them 'Priya, can you take the release notes this week?' 0)",
  "19 room $(Say-To 'y2' $me 'Sure, I can take the release notes.' 1)",
  "22 both tone 2000 100",
  "29 speakers $(Say-To 'o3' $them 'Between us, the budget is not final yet.' 0)",
  "31 both tone 5000 400",
  "33 room $(Say-To 'y3' $me 'And the hiring plan is on hold.' 1)",
  "41 speakers $(Say-To 'o4' $them 'Back to the agenda. Any blockers?' 0)",
  "45 room $(Say-To 'y4' $me 'No blockers from me.' 1)",
  "48 both tone 2000 100",
  "51 speakers $(Say-To 'o5' $them 'Thanks all, see you on Monday.' 0)",
  "55 room $(Say-To 'y5' $me 'Bye, see you Monday.' 1)",
  "57 both tone 2000 100"
)
$scriptFile = Join-Path $Out 'call-script.txt'
$script | Set-Content $scriptFile
Get-Content $scriptFile | Out-Host

# The app, started a while before the call, and filmed from just before it.
# Past the first-run pages, as an everyday install is, so Open can show the
# note itself.
$support = Join-Path $env:APPDATA 'com.kapybara\Kapy Notes'
New-Item -ItemType Directory -Force $support | Out-Null
'{"onboarding.v1":1,"setup.v1":true}' | Set-Content -Encoding ascii (Join-Path $support 'kapy-notes.json')
$app = Start-Process $Exe -PassThru
Start-Sleep 25
$ffmpeg = (Get-Command ffmpeg).Source
$film = Join-Path $Out 'film-raw.mp4'
$recorder = Start-Process $ffmpeg -ArgumentList '-y', '-loglevel', 'error', '-f', 'gdigrab', '-framerate', '15', '-draw_mouse', '1', '-i', 'desktop', '-t', '110', '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '26', '-pix_fmt', 'yuv420p', $film -PassThru -WindowStyle Hidden
Start-Sleep 2

$callOut = Join-Path $Out 'call.log'
# The room is its own process, as a person in the room is.
$startAt = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + 1500
$watchLog = Start-Process (Join-Path $Bin 'check.exe') -ArgumentList 'watchlog', (Join-Path $env:RUNNER_TEMP 'watchlog') -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $Out 'watch.log')
$call = Start-Process (Join-Path $Bin 'Call.exe') -ArgumentList '60', $scriptFile, 'call', $startAt -PassThru -RedirectStandardOutput $callOut
$others = Start-Process (Join-Path $Bin 'Call.exe') -ArgumentList '60', $scriptFile, 'speakers', $startAt -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $Out 'speakers.log')
$roomVoice = Start-Process (Join-Path $Bin 'Call.exe') -ArgumentList '60', $scriptFile, 'room', $startAt -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $Out 'room.log')
while ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() -lt $startAt) { Start-Sleep -Milliseconds 5 }
$began = Get-Date
Note 'call starting'
function Control { [KapyScreen]::Find('KapyNotesMeetingControl') }
function Front { [KapyScreen]::Describe([KapyScreen]::GetForegroundWindow()) }
function Until([double] $seconds) {
  $left = $seconds - ((Get-Date) - $began).TotalSeconds
  if ($left -gt 0) { Start-Sleep -Milliseconds ([int]($left * 1000)) }
}
# A button by the name a screen reader is given: through UI Automation, then
# straight through MSAA. Returns its box, or $null.
function Find-Named([string] $name, [double] $within = 6) {
  $deadline = (Get-Date).AddSeconds($within)
  while ((Get-Date) -lt $deadline) {
    $handle = Control
    if ($handle -ne [IntPtr]::Zero) {
      try {
        $root = [System.Windows.Automation.AutomationElement]::FromHandle($handle)
        $condition = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty, $name)
        $found = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $condition)
        if ($found) {
          $r = $found.Current.BoundingRectangle
          return [pscustomobject]@{ By = 'UI Automation'; X = $r.X; Y = $r.Y; W = $r.Width; H = $r.Height }
        }
      } catch { }
      try {
        foreach ($n in [KapyAccess]::List($handle)) {
          if ($n.Name -eq $name) { return [pscustomobject]@{ By = 'MSAA'; X = $n.X; Y = $n.Y; W = $n.W; H = $n.H } }
        }
      } catch { }
    }
    Start-Sleep -Milliseconds 150
  }
  return $null
}
function Dump-Tree([string] $why, [string] $class = 'KapyNotesMeetingControl') {
  $handle = [KapyScreen]::Find($class)
  if ($handle -eq [IntPtr]::Zero) { Note "tree ($why): no $class"; return }
  try {
    $root = [System.Windows.Automation.AutomationElement]::FromHandle($handle)
    $all = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
    Note "tree ($why): $class, UI Automation, $($all.Count) elements"
    foreach ($e in ($all | Select-Object -First 25)) {
      $r = $e.Current.BoundingRectangle
      Note "tree ($why): '$($e.Current.Name)' $($e.Current.ControlType.ProgrammaticName) at $([int]$r.X),$([int]$r.Y) $([int]$r.Width)x$([int]$r.Height)"
    }
  } catch { Note "tree ($why): UI Automation: $_" }
  try {
    $nodes = [KapyAccess]::List($handle)
    Note "tree ($why): $class, MSAA, $($nodes.Count) elements"
    foreach ($n in ($nodes | Select-Object -First 25)) {
      Note "tree ($why): msaa $('  ' * $n.Depth)'$($n.Name)' role $($n.Role) at $($n.X),$($n.Y) $($n.W)x$($n.H)"
    }
  } catch { Note "tree ($why): MSAA: $_" }
}
# $fallback: where the button is from the control's top right, measured from
# an earlier film, for when no name is found.
function Click-Named([string] $name, [double] $within = 6, [int[]] $fallback = $null) {
  $element = Find-Named $name $within
  if ($element) {
    $x = [int]($element.X + $element.W / 2); $y = [int]($element.Y + $element.H / 2)
    [KapyPointer]::Click($x, $y)
    Note "clicked '$name' found through $($element.By) at $x,$y; front: $(Front)"
    return $true
  }
  Note "FAIL no '$name' a screen reader can reach"
  Dump-Tree $name
  if (-not $fallback) { return $false }
  $rect = New-Object KapyScreen+RECT
  [KapyScreen]::GetWindowRect((Control), [ref] $rect) | Out-Null
  $x = $rect.Right - $fallback[0]; $y = $rect.Top + $fallback[1]
  [KapyPointer]::Click($x, $y)
  Note "clicked where '$name' was last time, $x,$y; front: $(Front)"
  return $false
}

# The call in front, full screen, as it would be once someone clicked it.
foreach ($i in 1..40) {
  $standIn = [KapyScreen]::Find('KapyStandInCall')
  if ($standIn -ne [IntPtr]::Zero) { Note "call in front: $([KapyScreen]::BringToFront($standIn)); front: $(Front)"; break }
  Start-Sleep -Milliseconds 50
}

# The question.
$asked = $null
while (((Get-Date) - $began).TotalSeconds -lt 10) {
  $h = Control
  if ($h -ne [IntPtr]::Zero -and [KapyScreen]::IsWindowVisible($h)) { $asked = Get-Date; break }
  Start-Sleep -Milliseconds 50
}
if ($asked) { Note "asked after $([int](($asked - $began).TotalMilliseconds)) ms: $([KapyScreen]::Describe((Control)))" } else { Note 'FAIL no question' }
Dump-Tree 'just asked'
Until 4
[KapyScreen]::Shot((Join-Path $Out 'shot-1-asked.png'))
Dump-Tree 'asked'
Dump-Tree 'the app' 'FLUTTER_RUNNER_WIN32_WINDOW'
Note "front before Record: $(Front)"
Click-Named 'Record' 6 @(63, 36) | Out-Null
Start-Sleep -Milliseconds 900
[KapyScreen]::Shot((Join-Path $Out 'shot-2-first-time.png'))
Dump-Tree 'first time'
Click-Named 'Copy the line and record' 3 | Out-Null
Note 'recording asked for'
# The pointer back to the call, as a person's would go.
[KapyPointer]::SetCursorPos(200, 500) | Out-Null

# CPU and memory while recording, once a second.
$cpu = Join-Path $Out 'cpu.log'
$sampler = Start-Job -ArgumentList $app.Id, $cpu -ScriptBlock {
  param($id, $file)
  $p = Get-Process -Id $id
  $last = $p.TotalProcessorTime; $at = Get-Date
  foreach ($i in 1..55) {
    Start-Sleep 1
    $p.Refresh()
    $now = Get-Date
    $used = ($p.TotalProcessorTime - $last).TotalMilliseconds / ($now - $at).TotalMilliseconds * 100
    "$([int]$used) $([int]($p.WorkingSet64 / 1MB)) $([int]($p.PrivateMemorySize64 / 1MB))" | Add-Content $file
    $last = $p.TotalProcessorTime; $at = $now
  }
}
Until 12
[KapyScreen]::Shot((Join-Path $Out 'shot-3-recording.png'))
Until 20
[KapyScreen]::Shot((Join-Path $Out 'shot-4-pill.png'))
Note "control: $([KapyScreen]::Describe((Control)))"

# Off the record: point at the control so it opens, then the button.
Until 24
$rect = New-Object KapyScreen+RECT
[KapyScreen]::GetWindowRect((Control), [ref] $rect) | Out-Null
[KapyPointer]::SetCursorPos([int](($rect.Left + $rect.Right) / 2), [int](($rect.Top + $rect.Bottom) / 2)) | Out-Null
Start-Sleep -Milliseconds 800
[KapyScreen]::Shot((Join-Path $Out 'shot-5-open.png'))
Dump-Tree 'open'
Click-Named 'Off the record' 3 | Out-Null
Note 'off the record asked for'
Start-Sleep 1
[KapyScreen]::Shot((Join-Path $Out 'shot-6-off.png'))
Until 37
Click-Named 'Resume' 3 | Out-Null
Note 'resume asked for'
[KapyPointer]::SetCursorPos(200, 500) | Out-Null
Until 45
[KapyScreen]::Shot((Join-Path $Out 'shot-7-back.png'))

# The call ends by itself at 60 s; the recording should stop about 5 s later.
$call.WaitForExit()
$roomVoice.WaitForExit()
$others.WaitForExit()
Note 'call ended'
# The control's names as a screen reader gets them, joined.
function Control-Names {
  $h = Control
  if ($h -eq [IntPtr]::Zero -or -not [KapyScreen]::IsWindowVisible($h)) { return '' }
  try { return (([KapyAccess]::List($h) | ForEach-Object { $_.Name }) -join ' | ') } catch { return '' }
}
# After the call: Writing, then Notes are ready (or what the note holds) with
# Open, in the same control. The recording has stopped once either shows.
$ended = $null
$readyAt = $null
$said = @{}
while (((Get-Date) - $began).TotalSeconds -lt 115) {
  $names = Control-Names
  if ($names -and -not $said.ContainsKey($names)) { $said[$names] = $true; Note "control says: $names" }
  if (-not $ended -and ($names -match 'Writing' -or $names -match '(^| \| )Open( \| |$)' -or $names -eq '')) {
    $ended = Get-Date
    [KapyScreen]::Shot((Join-Path $Out 'shot-8-after-call.png'))
  }
  if ($names -match '(^| \| )Open( \| |$)') { $readyAt = Get-Date; break }
  Start-Sleep -Milliseconds 300
}
if ($ended) {
  Note "recording over $([int](($ended - $began).TotalMilliseconds)) ms after the call started"
} else {
  Note "FAIL the recording didn't stop when the call ended"
}
if ($readyAt) {
  Note "ready with Open $([int](($readyAt - $began).TotalMilliseconds)) ms after the call started"
  [KapyScreen]::Shot((Join-Path $Out 'shot-9-ready.png'))
  Dump-Tree 'ready'
  # Another app in front, as there would be: Open has to bring Kapy Notes
  # forward, not find it there.
  $other = Start-Process notepad.exe -PassThru
  $other.WaitForInputIdle(5000) | Out-Null
  Start-Sleep -Milliseconds 500
  $other.Refresh()
  [KapyScreen]::BringToFront($other.MainWindowHandle) | Out-Null
  Start-Sleep -Milliseconds 300
  Note "front before Open: $(Front)"
  Click-Named 'Open' 3 | Out-Null
  Note 'open asked for'
  Start-Sleep -Milliseconds 1500
  $front = [KapyScreen]::GetForegroundWindow()
  $frontPid = 0
  [KapyPid]::GetWindowThreadProcessId($front, [ref] $frontPid) | Out-Null
  Note "front after Open: $(Front), pid $frontPid (app $($app.Id))"
  if ($frontPid -eq $app.Id) { Note 'PASS Open brought the app forward' } else { Note 'FAIL Open left another app in front' }
  $h = Control
  if ($h -eq [IntPtr]::Zero -or -not [KapyScreen]::IsWindowVisible($h)) { Note 'PASS the control went with Open' } else { Note "FAIL the control stayed after Open: $(Control-Names)" }
  $app.Refresh()
  $shown = ''
  try { $shown = (([KapyAccess]::List($app.MainWindowHandle) | ForEach-Object { $_.Name }) -join ' | ') } catch { }
  Note "main window says: $shown"
  if ($shown -match 'Call at') { Note 'PASS Open shows the call''s note' } else { Note 'FAIL the call''s note isn''t in the window' }
  [KapyScreen]::Shot((Join-Path $Out 'shot-10-opened.png'))
  Stop-Process -Id $other.Id -Force -ErrorAction SilentlyContinue
} else {
  Note "FAIL no Open after the call (last said: $(Control-Names))"
}
Start-Sleep 3
$recorder.WaitForExit()
Receive-Job $sampler -Wait | Out-Null
$watchLog.WaitForExit(15000) | Out-Null
Note "front at the end: $(Front)"

Copy-Item (Join-Path $env:TEMP 'kapy-meeting-debug.txt') $Out -ErrorAction SilentlyContinue
# What was kept.
$support = Join-Path $env:APPDATA 'com.kapybara\Kapy Notes\meetings'
Get-ChildItem $support -Recurse -ErrorAction SilentlyContinue | Format-Table FullName, Length | Out-Host
$kept = Join-Path $Out 'kept'
New-Item -ItemType Directory -Force $kept | Out-Null
Get-ChildItem $support -Directory -ErrorAction SilentlyContinue | Select-Object -Last 1 | ForEach-Object { Copy-Item "$($_.FullName)\*" $kept -Recurse }
Stop-Process -Id $app.Id -Force -ErrorAction SilentlyContinue
