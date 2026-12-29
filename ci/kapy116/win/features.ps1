# KAPY-116 one-off: 1.41.0's new parts once each on the installed app, as a
# person reaches them. Windows PowerShell 5.1. Prints and takes pictures; the
# PASS and FAIL lines are only for what a screen reader can tell.
#
#   features.ps1 -Out <dir>
#
# Tasks: two tasks added (Ctrl+Shift+N), Just added, Do now on the second,
# Find a task (Ctrl+F). Calendar (Alt+6): its look, and a click on an empty
# place ("Add on ...") that makes a task. Share on a note (More > Share): what
# its one sheet offers. Kapy AI (Alt+J): the large view.
param([Parameter(Mandatory = $true)] [string] $Out)
$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'ui.ps1')

function Lines([int] $max = 30) { @(Says | Where-Object { $_ -and $_.Length -lt 200 } | Select-Object -Unique -First $max) }
function Y($n) { if ($n) { [int]$n.Y } else { -1 } }

Note "==> the app: $AppExe $(Version-Of $AppExe)"
Start-Process $AppExe
$h = Wait-Window 90
Result ($h -ne [IntPtr]::Zero) "started with its window: $([KScreen]::Describe($h))"
Start-Sleep 8
Skip-Welcome
Place-Window
Start-Sleep 2
Shot 'f0-started'

Note '==> Tasks'
Keys '^+n'; Start-Sleep 3
Dump 'tasks-open'
Keys 'Release check task one'; Start-Sleep 1; Keys '{ENTER}'; Start-Sleep 3
Keys '^+n'; Start-Sleep 2
Keys 'Release check task two'; Start-Sleep 1; Keys '{ENTER}'; Start-Sleep 3
# Two tasks make the pair Tasks asks about; the third is the one Just added holds.
Keys '^+n'; Start-Sleep 2
Keys 'Release check task three'; Start-Sleep 1; Keys '{ENTER}'; Start-Sleep 4
Dump 'tasks-added'; Shot 'f1-just-added'
$ja = Find-Name @('Just added') 4
$one = Find-Name @('Release check task one') 3 -Contains
$two = Find-Name @('Release check task two') 3 -Contains
$three = Find-Name @('Release check task three') 3 -Contains
Result ([bool]$one -and [bool]$two -and [bool]$three) "three tasks added: '$($one.Name)', '$($two.Name)', '$($three.Name)'"
Result ([bool]$ja -and (Y $three) -gt (Y $ja)) "the third new task sits under Just added (heading y $(Y $ja), task three y $(Y $three))"
$dn = Find-Name @('Do now, Release check task three') 4 -Prefix
Result ([bool]$dn) "Just added's row offers 'Do now, Release check task three'"
if ($dn) { [KScreen]::Click([int]($dn.X + $dn.W / 2), [int]($dn.Y + $dn.H / 2)); Note "clicked '$($dn.Name)'" }
Start-Sleep 4
Dump 'tasks-do-now'; Shot 'f2-do-now'
$two2 = Find-Name @('Release check task three') 3 -Contains
$card = Find-Name @('Do now') 3
$done = Find-Name @('Done') 3 -Prefix
Info "after Do now: 'Do now' label at y $(Y $card), Done $(if ($done) { "'$($done.Name)' at y $(Y $done)" } else { 'not seen' }), task three at y $(Y $two2) (was $(Y $three)), Just added at y $(Y (Find-Name @('Just added') 2))"
Result ([bool]$card -and [bool]$two2 -and (Y $two2) -lt (Y $three)) "Do now takes task three up: it moved up into the Do now card"
Keys '^f'; Start-Sleep 2
Keys 'task one'; Start-Sleep 3
Dump 'tasks-find'; Shot 'f3-find'
$f1 = Find-Name @('Release check task one') 3 -Contains
$f2 = Find-Name @('Release check task two') 2 -Contains
$field = Find-Name @('Find a task') 2 -Prefix
Result ([bool]$f1) "Find a task (Ctrl+F, 'task one') finds task one$(if ($field) { " (field '$($field.Name)')" })"
Info "Find a task: task two $(if ($f2) { 'still shown' } else { 'not shown' })"
Keys '{ESC}'; Start-Sleep 2

Note '==> Calendar'
Keys '%6'; Start-Sleep 5
if (-not (Find-Name @('Today') 3 -Prefix)) { Click-Name @('Calendar') 4 | Out-Null; Start-Sleep 4 }
Dump 'calendar'; Shot 'f4-calendar'
Info "Calendar, top of the page: $((Lines 12) -join ' | ')"
$add = Find-Name @('Add on ') 4 -Prefix
Result ([bool]$add) "Calendar offers an empty place to click: '$($add.Name)'"
if ($add) { [KScreen]::Click([int]($add.X + $add.W / 2), [int]($add.Y + $add.H / 2)); Note "clicked '$($add.Name)'" }
Start-Sleep 3
Dump 'calendar-when'; Shot 'f5-when'
Info "after the click: $((Lines 40 | Where-Object { $_ -match 'Task|Note|When|title|Add|day' } | Select-Object -First 8) -join ' | ')"
Keys 'Calendar click task'; Start-Sleep 1; Keys '{ENTER}'; Start-Sleep 4
Dump 'calendar-added'; Shot 'f6-added'
$ct = Find-Name @('Calendar click task') 4 -Contains
Result ([bool]$ct) "the click made a task: '$($ct.Name)'"

Note '==> Share on a note'
Keys '%1'; Start-Sleep 3
Keys '^n'; Start-Sleep 2
Keys 'Shared from the 1.41.0 check'; Start-Sleep 3
$opened = $false
if (Click-Name @('More.') 4 -Prefix) { Start-Sleep 2; Dump 'more-menu'; $opened = Click-Name @('Share') 4; if (-not $opened) { $opened = Click-Name @('Share.', 'Share ') 3 -Prefix } }
Start-Sleep 4
Dump 'share'; Shot 'f7-share'
Result $opened "Share opens from the note's More menu"
Info "the Share sheet says: $((Lines 40 | Where-Object { $_ -notmatch '^Shared from the 1.41.0 check$' }) -join ' | ')"
Keys '{ESC}'; Start-Sleep 2

Note '==> Kapy AI, large view'
Keys '%j'; Start-Sleep 5
Dump 'kapy-ai-large'; Shot 'f8-kapy-ai-large'
Info "Kapy AI large view says: $((Lines 40 | Where-Object { $_ -match 'Kapy|chat|Ask|draft|Sign|Set up|model|Large|Close' } | Select-Object -First 12) -join ' | ')"
Keys '{ESC}'
Info 'Make a post: left out: it needs an account, and this rig does not sign in'
Get-Process kapy_notes -ErrorAction SilentlyContinue | Stop-Process -Force
