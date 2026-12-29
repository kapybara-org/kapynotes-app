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
Start-Sleep 2
Shot '1-started'

Note '==> 1. the speech model, through Settings › Voice'
$opened = Click-Name @('Settings') 6 -Prefix
if (-not $opened) { Keys '^,' }
Start-Sleep 3
Dump 'settings'
Click-Name @('Voice', 'Voice notes', 'Voice and meetings', 'Voice & meetings') 6 -Prefix | Out-Null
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
if ($started) { $ready = Find-Name @('Remove') ($ModelMinutes * 60) -Prefix }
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
$saysRecording = Control-Says
Shot '6-recording'
Result ($saysRecording -match 'Recording|\d:\d\d') "recording: the control says $saysRecording"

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
if (-not $stopped) { Click-Name @('Stop') 3 $ControlClass | Out-Null; Start-Sleep 3 }

# Written: wait for "ready" with Open.
$open = $null; $t = Get-Date
while (((Get-Date) - $t).TotalMinutes -lt 15) {
  $now = Control-Says
  if ($now -ne $last) { Note "control: $now"; $last = $now }
  if ($now -match 'ready|written') { $open = Find-Name @('Open') 1 $ControlClass; if ($open) { break } }
  if ((Control) -eq [IntPtr]::Zero -or -not [KScreen]::IsWindowVisible((Control))) { Note 'the control went away'; break }
  Start-Sleep 1
}
Shot '8-ready'
Result ($null -ne $open) $(if ($open) { 'the note was written {0:0} s after the call ended; the control offers Open' -f ((Get-Date) - $ended).TotalSeconds } else { "no 'notes are ready' with Open: $last" })
if ($open) { Click-Name @('Open') 2 $ControlClass | Out-Null } else { [KScreen]::Front((Win)) | Out-Null }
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

# Play, heard on the speakers' cable (its output is the microphone device).
$cable = (& ffmpeg -hide_banner -list_devices true -f dshow -i dummy 2>&1 | Select-String '"(CABLE Output[^"]*)"' | Select-Object -First 1)
$device = if ($cable) { $cable.Matches[0].Groups[1].Value } else { '' }
function Listen([string] $name, [int] $seconds) {
  $file = Join-Path $Out "$name.wav"
  & ffmpeg -hide_banner -loglevel error -y -f dshow -i "audio=$device" -t $seconds $file 2>&1 | Out-Null
  (& ffmpeg -hide_banner -nostats -i $file -af volumedetect -f null NUL 2>&1 | Select-String 'max_volume' | ForEach-Object { [double](($_.Line -split 'max_volume: ')[-1] -replace ' dB', '') }) | Select-Object -First 1
}
if ($device) {
  $quiet = Listen 'before-play' 3
  $play = Find-Name @('Play') 4 -Prefix
  if ($play) {
    $job = Start-Job -ArgumentList $device, (Join-Path $Out 'playing.wav') -ScriptBlock { param($d, $f) & ffmpeg -hide_banner -loglevel error -y -f dshow -i "audio=$d" -t 8 $f 2>&1 | Out-Null }
    Start-Sleep -Milliseconds 800
    [KScreen]::Click([int]($play.X + $play.W / 2), [int]($play.Y + $play.H / 2))
    Note "clicked '$($play.Name)'"
    Start-Sleep 3
    Shot '11-playing'
    Receive-Job $job -Wait | Out-Null
    $loud = (& ffmpeg -hide_banner -nostats -i (Join-Path $Out 'playing.wav') -af volumedetect -f null NUL 2>&1 | Select-String 'max_volume' | ForEach-Object { [double](($_.Line -split 'max_volume: ')[-1] -replace ' dB', '') }) | Select-Object -First 1
    Result ($loud -gt -50 -and $loud -gt $quiet + 10) "Play beside the note plays the sound: peak $loud dB, $quiet dB before"
  } else { Dump 'no play'; Result $false 'no Play beside the note' }
} else { Info 'no cable to listen on: Play not measured' }

Get-Process kapy_notes -ErrorAction SilentlyContinue | Stop-Process -Force
$failed = @(Get-Content $script:Results | Where-Object { $_ -like 'FAIL*' }).Count
Note "== $failed failed"
exit [int]($failed -ne 0)
