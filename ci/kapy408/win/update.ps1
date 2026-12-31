# KAPY-116 one-off: a voice note recording in the old version while it
# updates to the new one, on a GitHub Windows runner. Windows PowerShell 5.1.
#
#   update.ps1 -Old <old setup.exe> -New <new setup.exe> -Audio <kapyaudio.exe> -Out <dir> [-Real]
#
# The old version is installed and started on a fresh profile, a note is
# written, and a voice note is recorded with a voice playing into the
# microphone. 25 s in, with the recording still going, the update:
#  - with -Real, the old version's own "Update to <new> and restart" (it must
#    find the published release by itself: release day only);
#  - without it, a stand-in for that click: the new setup.exe started with
#    the arguments the old version's updater gives it, while the old version
#    still records. The installer then closes the app as the update does.
# Pass: one copy, the new version, with its window; the note and its voice
# note are there, the recording as long as it ran, and playable.
param(
  [Parameter(Mandatory = $true)] [string] $Old,
  [Parameter(Mandatory = $true)] [string] $New,
  [Parameter(Mandatory = $true)] [string] $Audio,
  [Parameter(Mandatory = $true)] [string] $Out,
  [string] $NewVersion = '',
  [switch] $Real
)
$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'ui.ps1')
. (Join-Path $PSScriptRoot 'icons.ps1')
Add-Type -AssemblyName System.Speech

Note "old: $Old $((Get-Item $Old).VersionInfo.ProductVersion)"
Note "new: $New $((Get-Item $New).VersionInfo.ProductVersion) sha256 $((Get-FileHash $New).Hash)"
Note "path: $(if ($Real) { 'the old version''s own Update and restart' } else { 'stand-in: the new setup.exe started as the updater starts it' })"

# A minute of a voice, for the microphone.
$wav = Join-Path $Out 'voice.wav'
$speech = New-Object System.Speech.Synthesis.SpeechSynthesizer
$format = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo(48000, [System.Speech.AudioFormat.AudioBitsPerSample]::Sixteen, [System.Speech.AudioFormat.AudioChannel]::Mono)
$speech.SetOutputToWaveFile($wav, $format)
$speech.Speak(('This voice note is recorded while Kapy Notes updates itself. It must still be here afterwards, all of it. ' * 6))
$speech.SetOutputToNull(); $speech.Dispose()

Note '==> the old version, installed (its installer starts it)'
Install $Old old @('/TASKS=desktopicon') | Out-Null
$h = Wait-Window 90
if ($h -eq [IntPtr]::Zero) { Note 'not started by the installer; starting it'; Start-Process $AppExe; $h = Wait-Window 90 }
Result ($h -ne [IntPtr]::Zero) "old version up with its window: $([KScreen]::Describe($h)), version $(Version-Of $AppExe)"
$oldPid = $script:AppPid
Start-Sleep 8
Dump 'old started'
Skip-Welcome
Place-Window
Start-Sleep 2
Keys '^n'
Start-Sleep 2
Keys 'Kept over the update'
Start-Sleep 1
Keys '{ENTER}'
Shot '1-old-note'
Icon-Shots 'old'

Note '==> a voice note, with a voice on the microphone'
$voice = Start-Process $Audio -ArgumentList 'wav', "`"$wav`"", $env:KAPY_ROOM_OUT -PassThru -WindowStyle Hidden
Start-Sleep 1
Keys '^+r'
$began = Get-Date
Start-Sleep 4
Dump 'recording'
Shot '2-recording'
$recording = Find-Name @('Stop', 'Stop recording', 'Recording') 4 -Prefix
Result ($null -ne $recording) "a voice note is recording ('$($recording.Name)')"
$wait = 25 - ((Get-Date) - $began).TotalSeconds
if ($wait -gt 0) { Start-Sleep -Milliseconds ([int]($wait * 1000)) }

Note '==> the update, 25 s into the recording'
$before = Get-Date
if ($Real) {
  $button = Find-Name @('Update to') 240 -Prefix
  if (-not $button) { Dump 'no update button'; Shot '3-no-update'; Result $false 'the old version offered "Update to … and restart" within 240 s' }
  else {
    Result $true "the old version offered '$($button.Name)'"
    Shot '3-update-offered'
    $before = Get-Date
    [KScreen]::Click([int]($button.X + $button.W / 2), [int]($button.Y + $button.H / 2))
    Note "clicked '$($button.Name)' $([int]($before - $began).TotalSeconds) s into the recording"
  }
} else {
  Start-Process $New -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=$(Join-Path $Out 'new.log')" | Out-Null
  Note "started the new setup.exe as the updater does, $([int]($before - $began).TotalSeconds) s into the recording"
}
$recordedFor = ($before - $began).TotalSeconds
$gone = $null
foreach ($i in 1..240) {
  if (-not (Get-Process -Id $oldPid -ErrorAction SilentlyContinue)) { $gone = Get-Date; break }
  Start-Sleep -Milliseconds 500
}
Result ($null -ne $gone) "the old copy quit $(if ($gone) { '{0:0.0} s after the update began' -f ($gone - $before).TotalSeconds } else { '(still running after 120 s)' })"
Stop-Process -Id $voice.Id -Force -ErrorAction SilentlyContinue
$script:AppPid = 0
$deadline = (Get-Date).AddSeconds(180)
$h = [IntPtr]::Zero
while ((Get-Date) -lt $deadline) {
  $h = Wait-Window 5
  if ($h -ne [IntPtr]::Zero -and $script:AppPid -ne $oldPid) { break }
  $h = [IntPtr]::Zero
}
$back = Get-Date
Start-Sleep 10
$copies = Copies
$version = Version-Of $AppExe
Result ($h -ne [IntPtr]::Zero) "the new version came back with its window $(if ($h -ne [IntPtr]::Zero) { '{0:0.0} s after the update began' -f ($back - $before).TotalSeconds } else { '(no window in 180 s)' })"
Result ($copies.Count -eq 1) "copies running: $($copies.Count) ($(($copies | ForEach-Object { "$($_.Id) $(Version-Of $_.Path)" }) -join '; '))"
if ($NewVersion) { Result ($version -eq $NewVersion) "installed version $version (expected $NewVersion)" } else { Info "installed version $version" }
Shot '4-after-update'
Dump 'after update'

Note '==> the recording'
$recent = @()
foreach ($root in @($Support, (Join-Path $env:LOCALAPPDATA 'com.kapybara'))) {
  if (-not (Test-Path -LiteralPath $root)) { continue }
  $recent += @(Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object { $_ -is [System.IO.FileInfo] -and $_.LastWriteTime -gt $began.AddSeconds(-5) })
}
$recent | Select-Object -First 30 | ForEach-Object { Note "  written since: $($_.FullName) $($_.Length) bytes at $($_.LastWriteTime.ToString('HH:mm:ss'))" }
$exts = @('.m4a', '.aac', '.wav', '.mp4', '.opus', '.ogg', '.webm')
$voiceFiles = @($recent | Where-Object { ($_.Length -gt 20000) -and ($_.FullName -notlike '*meetings*') -and ($exts -contains $_.Extension.ToLowerInvariant()) })
Note "audio files: $($voiceFiles.Count)"
$kept = New-Item -ItemType Directory -Force (Join-Path $Out 'kept')
$best = $null
foreach ($f in $voiceFiles) {
  $p = Probe $f.FullName
  if ($p.Seconds -le 0) { Note "  no length read from $($f.FullName)"; continue }
  Note "  $(Split-Path $f.FullName -Leaf): $('{0:0.0}' -f $p.Seconds) s, $($p.Volume), decode errors $($p.DecodeErrors)"
  if (-not $best -or $p.Seconds -gt $best.Seconds) { $best = $p }
  Copy-Item $f.FullName $kept -ErrorAction SilentlyContinue
}
if ($best) {
  Result ($best.Seconds -ge ($recordedFor - 3)) ("the voice note kept {0:0.0} s of the {1:0.0} s recorded before the update" -f $best.Seconds, $recordedFor)
  Result ($best.DecodeErrors -eq 0 -and $best.Volume -notmatch 'mean_volume: -9[0-9]') "it decodes whole and isn't silence ($($best.Volume))"
} else { Result $false 'no recording file written since the recording began' }
$text = Says
$text | Set-Content (Join-Path $Out 'after-update-says.txt') -Encoding UTF8
Result (@($text | Where-Object { $_ -like '*Kept over the update*' }).Count -gt 0) 'the note "Kept over the update" is there'
$chip = @($text | Where-Object { $_ -match 'voice|recording|\d:\d\d' }) | Select-Object -First 8
Info "voice note as the app shows it: $($chip -join ' | ')"
$play = Find-Name @('Play') 4 -Prefix
if ($play) {
  $heard = Play-And-Listen $play 'voice-note'
  if ($heard) { Result ($heard.While -gt -50 -and $heard.While -gt $heard.Before + 10) "Play on the voice note plays it: peak $($heard.While) dB, $($heard.Before) dB before" }
  else { Info 'no cable to listen on: Play pressed, not measured'; Shot '5-playing' }
} else { Dump 'no play'; Result $false 'no Play on the voice note after the update' }
Icon-Shots 'updated'
Get-Process kapy_notes -ErrorAction SilentlyContinue | Stop-Process -Force
$failed = @(Get-Content $script:Results | Where-Object { $_ -like 'FAIL*' }).Count
Note "== $failed failed"
exit [int]($failed -ne 0)
