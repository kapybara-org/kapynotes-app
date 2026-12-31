# KAPY-116 one-off: one meeting recorded by the installed app, as a person
# meets it, on a GitHub Windows runner. Windows PowerShell 5.1. Needs
# KAPY-299's sound devices (sound.ps1) and check tools (Call.exe), and ffmpeg.
#
#   meeting.ps1 -Bin <check tools> -Out <dir>
#
# 1. The speech model, downloaded through Settings › Voice, as a person
#    without one has to.
# 2. A stand-in call (Call.exe) holds the microphone with its window in front;
#    the others' five sentences play to the speakers, yours into the
#    microphone. The app is left at its defaults: it must notice the call and
#    ask, and Record is clicked on its question by the name a screen reader
#    is given.
# 3. The call ends by itself at 70 s. Pass: the recording stops by itself,
#    the note is written, it holds both sides' words (most of each side's
#    sentences), call.m4a and room.m4a are kept and whole, and Play beside the
#    note plays the sound.
param(
  [Parameter(Mandatory = $true)] [string] $Bin,
  [Parameter(Mandatory = $true)] [string] $Out,
  [int] $ModelMinutes = 20
)
$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'ui.ps1')
. (Join-Path $PSScriptRoot 'icons.ps1')
Add-Type -AssemblyName System.Speech

function Control { [KScreen]::Find($ControlClass, [uint32]$script:AppPid) }
function Control-Says { (Says $ControlClass) -join ' | ' }

Note "==> the app: $AppExe $(Version-Of $AppExe)"
Start-Process $AppExe
$h = Wait-Window 90
Result ($h -ne [IntPtr]::Zero) "started with its window: $([KScreen]::Describe($h))"
Start-Sleep 8
Dump 'started'
Skip-Welcome
Place-Window
Start-Sleep 2
Shot '1-started'

Note '==> 1. the speech model, through Settings › Voice'
$opened = Click-Name @('Settings') 6 -Prefix
if (-not $opened) { Keys '^,' }
Start-Sleep 3
Dump 'settings'
Keys 'offline speech'
Start-Sleep 2
Dump 'settings search'
Keys '{ENTER}'
Start-Sleep 3
if (-not (Find-Name @('Download') 3 -Prefix)) { Click-Name @('Voice notes', 'Voice') 4 -Prefix | Out-Null }
Start-Sleep 2
Dump 'settings voice'
Shot '2-settings-voice'
$download = Find-Name @('Download') 6 -Prefix
$started = $false
if ($download) {
  [KScreen]::Click([int]($download.X + $download.W / 2), [int]($download.Y + $download.H / 2))
  Note "clicked '$($download.Name)'"
  $started = $true
}
Result $started 'Settings › Voice offers the speech model and its Download starts'
$t = Get-Date
$ready = $null
if ($started) {
  while (((Get-Date) - $t).TotalMinutes -lt $ModelMinutes) {
    $ready = Find-Name @('Remove') 10
    if ($ready) { break }
    $row = @(Says | Where-Object { $_ -match 'Offline speech|MB|%|Downloading|Couldn|Try again|Wi-Fi' }) -join ' | '
    if ($row -ne $lastRow) { Note "model: $row"; $lastRow = $row }
    if ($row -match 'Try again') { Note 'model download failed; Try again once'; Click-Name @('Try again') 2 | Out-Null }
  }
}
Shot '3-model'
Result ($null -ne $ready) $(if ($ready) { 'the speech model downloaded in {0:0} s (Remove offered)' -f ((Get-Date) - $t).TotalSeconds } else { "the speech model not downloaded within $ModelMinutes min" })
Dump 'model done'
Keys '{ESC}'
Start-Sleep 2

Note '==> 2. the call'
$voices = Join-Path $Out 'voices'
New-Item -ItemType Directory -Force $voices | Out-Null
$speech = New-Object System.Speech.Synthesis.SpeechSynthesizer
$installed = @($speech.GetInstalledVoices() | ForEach-Object { $_.VoiceInfo.Name })
Note "voices: $($installed -join ', ')"
$format = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo(16000, [System.Speech.AudioFormat.AudioBitsPerSample]::Sixteen, [System.Speech.AudioFormat.AudioChannel]::Mono)
function Say-To([string] $name, [string] $voice, [string] $text) {
  $path = Join-Path $voices "$name.wav"
  if ($installed -contains $voice) { $speech.SelectVoice($voice) }
  $speech.SetOutputToWaveFile($path, $format)
  $speech.Speak($text)
  $speech.SetOutputToNull()
  return $path
}
$them = $installed[0]
$me = if ($installed.Count -gt 1) { $installed[1] } else { $installed[0] }
$others = @(
  'Good morning everyone, shall we start with the launch plan?',
  'Priya, can you take the release notes this week?',
  'The new pricing page goes live on Thursday.',
  'Any blockers before we wrap up?',
  'Thanks all, see you on Monday.'
)
$mine = @(
  'Morning, yes, let us start with the launch.',
  'Sure, I will take the release notes.',
  'I will check the pricing page with the designers.',
  'No blockers from me today.',
  'Bye, see you Monday.'
)
$othersAt = 4, 18, 32, 46, 58
$mineAt = 11, 25, 39, 52, 63
$lines = @()
for ($i = 0; $i -lt 5; $i++) {
  $lines += "$($othersAt[$i]) speakers $(Say-To "o$i" $them $others[$i])"
  $lines += "$($mineAt[$i]) room $(Say-To "y$i" $me $mine[$i])"
}
$lines = $lines | Sort-Object { [int]($_ -split ' ')[0] }
$scriptFile = Join-Path $Out 'call-script.txt'
$lines | Set-Content $scriptFile
@{ others = $others; mine = $mine } | ConvertTo-Json | Set-Content (Join-Path $Out 'sentences.json') -Encoding UTF8

$startAt = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() + 1500
$call = Start-Process (Join-Path $Bin 'Call.exe') -ArgumentList '70', $scriptFile, 'call', $startAt -PassThru -RedirectStandardOutput (Join-Path $Out 'call.log')
$othersP = Start-Process (Join-Path $Bin 'Call.exe') -ArgumentList '70', $scriptFile, 'speakers', $startAt -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $Out 'speakers.log')
$roomP = Start-Process (Join-Path $Bin 'Call.exe') -ArgumentList '70', $scriptFile, 'room', $startAt -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $Out 'room.log')
while ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() -lt $startAt) { Start-Sleep -Milliseconds 5 }
$began = Get-Date
Note 'call started'
foreach ($i in 1..40) {
  $standIn = [KScreen]::Find('KapyStandInCall', 0)
  if ($standIn -ne [IntPtr]::Zero) { Note "call in front: $([KScreen]::Front($standIn))"; break }
  Start-Sleep -Milliseconds 50
}

# Noticed and asked.
$asked = $null
while (((Get-Date) - $began).TotalSeconds -lt 20) {
  $c = Control
  if ($c -ne [IntPtr]::Zero -and [KScreen]::IsWindowVisible($c)) { $asked = Get-Date; break }
  Start-Sleep -Milliseconds 50
}
Start-Sleep -Milliseconds 1200
Shot '4-asked'
$question = Control-Says
Result ($null -ne $asked) $(if ($asked) { 'noticed and asked {0:0.0} s after the call took the microphone: {1}' -f ($asked - $began).TotalSeconds, $question } else { 'no question within 20 s of the call' })
Dump 'asked' $ControlClass
$recordAt = $null
if (Click-Name @('Record') 6 $ControlClass) { $recordAt = Get-Date }
Start-Sleep 2
Dump 'after record' $ControlClass
Shot '5-after-record'
$first = Find-Name @('Copy the line and record', 'Record') 2 $ControlClass
if ($first) { Note "a second step after Record: '$($first.Name)'"; Click-Name @($first.Name) 2 $ControlClass | Out-Null }
[KScreen]::SetCursorPos(200, 500) | Out-Null
Start-Sleep 6
$saysRecording = Live-Says
Shot '6-recording'
Result ($saysRecording -match 'Recording|\d:\d\d') "recording: the app says $saysRecording"

# The call ends by itself.
$call.WaitForExit(); $othersP.WaitForExit(); $roomP.WaitForExit()
$ended = Get-Date
Note 'call ended (its process let go of the microphone)'
$stopped = $null; $last = ''
while (((Get-Date) - $ended).TotalSeconds -lt 30) {
  $now = Control-Says
  if ($now -ne $last) { Note "control: $now"; $last = $now }
  if ($now -notmatch 'Recording, ' -and $now -match 'kept|Writing|ready|written|Open') { $stopped = Get-Date; break }
  Start-Sleep -Milliseconds 300
}
Shot '7-stopped'
Result ($null -ne $stopped) $(if ($stopped) { 'stopped by itself {0:0.0} s after the call ended: {1}' -f ($stopped - $ended).TotalSeconds, $last } else { "still recording 30 s after the call ended: $last" })
if (-not $stopped) { if (-not (Click-Name @('Stop') 3 $ControlClass)) { Click-Name @('Stop recording') 3 | Out-Null }; Start-Sleep 3 }

# Written: "Writing", then "ready" with Open. A recording that couldn't be
# written down says "kept in a note" with Open instead: opened at once.
$open = $null; $written = $false; $t = Get-Date
while (((Get-Date) - $t).TotalMinutes -lt 15) {
  $now = Control-Says
  if ($now -ne $last) { Note "control: $now"; $last = $now }
  if ($now -match 'ready|written|kept') {
    $open = Find-Name @('Open') 1 $ControlClass
    if ($open) { $written = $now -notmatch 'kept in a note'; break }
  }
  # Writing steps aside after 30 s when it can't say how long; Notes are
  # ready comes back up when the note is done.
  Start-Sleep -Milliseconds 300
}
Shot '8-ready'
Result $written $(if ($written) { 'the note was written {0:0} s after the call ended: {1}' -f ((Get-Date) - $ended).TotalSeconds, $last } else { "the note was not written: $last" })
if ($open) { [KScreen]::Click([int]($open.X + $open.W / 2), [int]($open.Y + $open.H / 2)); Note "clicked '$($open.Name)'" } else { [KScreen]::Front((Win)) | Out-Null }
Start-Sleep 4
Shot '9-note'
Dump 'note'
Click-Name @('Show what was said') 4 -Contains | Out-Null
Start-Sleep 2
Shot '10-words'
Dump 'note words'
$says = Says
$says | Set-Content (Join-Path $Out 'note-says.txt') -Encoding UTF8
$text = ($says -join ' ').ToLowerInvariant() -replace "[^a-z0-9' ]", ' '
function Heard([string] $sentence) {
  $words = @(($sentence.ToLowerInvariant() -replace "[^a-z0-9' ]", ' ') -split '\s+' | Where-Object { $_.Length -gt 2 })
  $found = @($words | Where-Object { $text -match "\b$([regex]::Escape($_))\b" }).Count
  return [double]$found / [math]::Max(1, $words.Count)
}
$othersHeard = @($others | Where-Object { (Heard $_) -ge 0.6 }).Count
$mineHeard = @($mine | Where-Object { (Heard $_) -ge 0.6 }).Count
foreach ($x in $others) { Note ("  others {0:P0}: {1}" -f (Heard $x), $x) }
foreach ($x in $mine) { Note ("  you    {0:P0}: {1}" -f (Heard $x), $x) }
Result ($othersHeard -ge 3) "the others' words in the note: $othersHeard of 5 sentences"
Result ($mineHeard -ge 3) "your words in the note: $mineHeard of 5 sentences"
$sides = @($says | Where-Object { $_ -match '^(The others|You)\b' } | ForEach-Object { ($_ -split ' ')[0..1] -join ' ' } | ForEach-Object { if ($_ -like 'You*') { 'You' } else { 'The others' } } | Select-Object -Unique)
Info "sides named in the transcript: $($sides -join ', '). The rig has one cable, so both voices reach both tracks: which side a sentence is put under can't be judged here"

# The sound beside it.
$folder = Get-ChildItem (Join-Path $Support 'meetings') -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1
$kept = New-Item -ItemType Directory -Force (Join-Path $Out 'kept')
if ($folder) {
  Copy-Item "$($folder.FullName)\*" $kept -Recurse
  foreach ($track in 'call.m4a', 'room.m4a') {
    $f = Join-Path $folder.FullName $track
    if (Test-Path $f) {
      $p = Probe $f
      Result ($p.Seconds -ge 50 -and $p.DecodeErrors -eq 0) ("{0}: {1:0.0} s, {2}, decode errors {3}" -f $track, $p.Seconds, $p.Volume, $p.DecodeErrors)
    } else { Result $false "$track not in $($folder.FullName)" }
  }
} else { Result $false "no meeting folder in $Support\meetings" }

# Play beside the note, heard on the speakers' cable.
$play = Find-Name @('Play') 4 -Prefix
if ($play) {
  $heard = Play-And-Listen $play 'meeting'
  if ($heard) { Result ($heard.While -gt -50 -and $heard.While -gt $heard.Before + 10) "Play beside the note plays the sound: peak $($heard.While) dB, $($heard.Before) dB before" }
  else { Info 'no cable to listen on: Play pressed, not measured' }
} else { Dump 'no play'; Result $false 'no Play beside the note' }

# KAPY_VANISH: the first run's steps after Play at its timing, about 10 rounds:
# Esc about 9 s after Play, Ctrl+K, type "Record meeting", Esc to clear quick
# find; after each round only: is the process alive and its window visible?
if ($env:KAPY_VANISH) {
  Note '==> rounds: Play, Esc about 9 s later, Ctrl+K, "Record meeting", Esc'
  $bad = ''
  foreach ($round in 1..10) {
    if ($round -gt 1) {
      [KScreen]::Front((Win)) | Out-Null; Start-Sleep -Milliseconds 400
      Click-Name @('Show what was said') 4 -Contains | Out-Null; Start-Sleep 2
      $pl = Find-Name @('Play') 4 -Prefix
      if (-not $pl) { Dump "round $round no play"; Info "round $($round): no Play to press"; continue }
      [KScreen]::Click([int]($pl.X + $pl.W / 2), [int]($pl.Y + $pl.H / 2)); Note "round $($round): clicked '$($pl.Name)'"
      Start-Sleep -Milliseconds 9000
    }
    Keys '{ESC}'
    [KScreen]::Front((Win)) | Out-Null; Start-Sleep -Milliseconds 400
    Keys '^k'; Start-Sleep 2
    Keys 'Record meeting'; Start-Sleep 2
    Keys '{ESC}'; Start-Sleep 1
    $p = Get-Process -Id $script:AppPid -ErrorAction SilentlyContinue
    $up = [bool]($p -and -not $p.HasExited)
    $h = Win
    $seen = $h -ne [IntPtr]::Zero
    Info ("round {0}: process {1} {2}, window {3}" -f $round, $script:AppPid, $(if ($up) { 'alive' } else { 'GONE' }), $(if ($seen) { 'visible' } else { 'NOT VISIBLE' }))
    if (-not ($up -and $seen)) {
      Shot "round-$round-gone"
      if (-not $up) { try { Info "exit code $($p.ExitCode)" } catch {} ; $bad = "round $($round): the process is gone" } else { $bad = "round $($round): the process is alive but its window is not visible" }
      break
    }
    if ($round -eq 1 -or $round -eq 10) { Shot "round-$round" }
  }
  Result ($bad -eq '') "the app stays up and in view through 10 rounds of Play, Esc, Ctrl+K and typing$(if ($bad) { ": $bad" })"
  Get-Process kapy_notes -ErrorAction SilentlyContinue | Stop-Process -Force
  $failed = @(Get-Content $script:Results | Where-Object { $_ -like 'FAIL*' }).Count
  Note "== $failed failed"
  exit [int]($failed -ne 0)
}

# Is the app still there after Play, after ESC while it plays, and after Ctrl+K?
function Alive([string] $why) {
  $p = Get-Process -Id $script:AppPid -ErrorAction SilentlyContinue
  $all = @(Get-Process kapy_notes -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
  $seen = (Win) -ne [IntPtr]::Zero
  $up = [bool]($p -and -not $p.HasExited) -and $seen
  Info ("process {0} {1}: {2} (kapy_notes pids now: {3})" -f $script:AppPid, $why, $(if ($up) { 'alive, window visible' } elseif ($seen) { 'GONE' } else { 'NO WINDOW' }), $(if ($all) { $all -join ', ' } else { 'none' }))
  return $up
}
Note '==> the app after Play, ESC while it plays, and Ctrl+K'
$upPlay = Alive 'right after Play'
Start-Sleep 3
$upPlay = (Alive '3 s after Play') -and $upPlay
Shot 'p0-before-esc'
if ($upPlay) { [KScreen]::Front((Win)) | Out-Null; Start-Sleep -Milliseconds 400 }
Keys '{ESC}'
$upEsc = $true
foreach ($i in 1..10) { Start-Sleep -Milliseconds 500; if (-not (Get-Process -Id $script:AppPid -ErrorAction SilentlyContinue)) { $upEsc = $false; Info ("process {0}: gone {1:0.0} s after ESC" -f $script:AppPid, ($i / 2)); break } }
$upEsc = (Alive '5 s after ESC') -and $upEsc
Shot 'p1-after-esc'
Keys '^k'
Start-Sleep 3
$upK = Alive '3 s after Ctrl+K'
Shot 'p2-after-ctrl-k'
if ($upK) { Dump 'after ctrl k' }
Keys '{ESC}'; Start-Sleep 2
$step = if (-not $upPlay) { 'after Play, before ESC' } elseif (-not $upEsc) { 'after ESC while it plays' } elseif (-not $upK) { 'after Ctrl+K' } else { '' }
Result ($step -eq '') "the app stays up through Play beside the note, ESC while it plays, and Ctrl+K$(if ($step) { ": GONE $step" })"
if ($step) {
  Start-Process $AppExe
  $h = Wait-Window 90
  Info "started again for what follows: $([KScreen]::Describe($h))"
  Start-Sleep 8; Skip-Welcome; Place-Window; Start-Sleep 2
}

if ($env:KAPY_OLD) { Info 'by-hand recording: not in 1.41.0; left out' } else { . (Join-Path $PSScriptRoot 'byhand.ps1'); . (Join-Path $PSScriptRoot 'silent.ps1') }

Get-Process kapy_notes -ErrorAction SilentlyContinue | Stop-Process -Force
$failed = @(Get-Content $script:Results | Where-Object { $_ -like 'FAIL*' }).Count
Note "== $failed failed"
exit [int]($failed -ne 0)
