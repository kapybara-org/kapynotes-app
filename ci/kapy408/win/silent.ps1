# KAPY-408 one-off, dot-sourced by meeting.ps1 after byhand.ps1: a meeting
# recorded by hand in which nothing at all is heard (1.43.0). Nothing plays
# and nobody speaks. Pass: with another app in front the control says "Not
# hearing anything yet"; at Stop it says "Nothing was heard"; no recording
# and no note is left.
function Meetings { @(Get-ChildItem (Join-Path $Support 'meetings') -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.Name }) }
function Meeting-Notes { @(Says | Where-Object { $_ -match '^(Meeting|Call) at \d' } | Select-Object -Unique) }
Note '==> 5. A meeting that hears nothing'
[KScreen]::Front((Win)) | Out-Null; Keys '{ESC}'; Start-Sleep 12
$hadFolders = Meetings; $hadNotes = Meeting-Notes
Quick 'Record meeting'
$rec = Wait-Says 'Recording, ' 10
Result ([bool]$rec) "silent meeting: it records: $rec"
$np = Start-Process notepad -PassThru; Start-Sleep 3
$nh = (Get-Process notepad -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1).MainWindowHandle
if ($nh) { [KScreen]::Front($nh) | Out-Null }
$yet = $null; $t = Get-Date; $last = ''
while (((Get-Date) - $t).TotalSeconds -lt 30) { $s = Control-Says; if ($s -ne $last) { Note "control: $s"; $last = $s }; if ($s -match 'Not hearing anything yet') { $yet = $s; break }; Start-Sleep -Milliseconds 300 }
Shot 's1-not-hearing'; Start-Sleep 2; Shot 's1b-not-hearing'; Dump 'silent control' $ControlClass
Result ([bool]$yet) "silent meeting, another app in front: the control says $(if ($yet) { $yet } else { $last })"
Start-Sleep 5
Get-Process notepad -ErrorAction SilentlyContinue | Stop-Process -Force
Quick 'Stop recording'
$none = $null; $t = Get-Date; $last = ''
while (((Get-Date) - $t).TotalSeconds -lt 12) { $s = Control-Says; if ($s -ne $last) { Note "control: $s"; $last = $s }; if ($s -match 'Nothing was heard') { $none = $s; break }; Start-Sleep -Milliseconds 200 }
Shot 's2-nothing-heard'
Result ([bool]$none) "silent meeting, at the end: the control says $(if ($none) { $none } else { $last })"
Start-Sleep 14
$newFolders = @(Meetings | Where-Object { $hadFolders -notcontains $_ }); $newNotes = @(Meeting-Notes | Where-Object { $hadNotes -notcontains $_ })
Shot 's3-after'; Dump 'silent after'
Result ($newFolders.Count -eq 0) "silent meeting: no recording is left ($($hadFolders.Count) before; new: $(if ($newFolders) { $newFolders -join ', ' } else { 'none' }))"
Result ($newNotes.Count -eq 0) "silent meeting: no note is left (new: $(if ($newNotes) { $newNotes -join ', ' } else { 'none' }))"
