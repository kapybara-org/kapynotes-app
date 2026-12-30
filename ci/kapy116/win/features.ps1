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
function Paste([string] $text) { Set-Clipboard -Value $text; Start-Sleep -Milliseconds 300; Keys '^v'; Start-Sleep -Milliseconds 600 }
function Side([string] $tag) {
  $w = Win; $r = New-Object KScreen+RECT; [KScreen]::GetWindowRect($w, [ref]$r) | Out-Null
  $rows = @(Nodes | Where-Object { $_.Name -and $_.W -gt 0 -and $_.H -gt 0 -and $_.X -lt ($r.Left + 470) -and $_.X -gt ($r.Left + 70) } | Sort-Object Y | ForEach-Object { "y$($_.Y)-$($_.Y + $_.H) x$($_.X) '$((($_.Name -replace '\s+', ' ')).Substring(0, [math]::Min(40, $_.Name.Length)))'" } | Select-Object -Unique -First 40)
  Info "Calendar sidebar ($tag, window $($r.Right - $r.Left)x$($r.Bottom - $r.Top), bottom y $($r.Bottom)): $($rows -join ' ; ')"
  $cut = @(Nodes | Where-Object { $_.Name -and $_.H -gt 0 -and $_.X -lt ($r.Left + 470) -and $_.X -gt ($r.Left + 70) -and ($_.Y + $_.H) -gt $r.Bottom + 1 -and $_.Y -lt $r.Bottom })
  Info "Calendar sidebar ($tag): rows cut by the window's bottom edge: $(if ($cut) { ($cut | ForEach-Object { $_.Name }) -join ' | ' } else { 'none' })"
}

Note "==> the app: $AppExe $(Version-Of $AppExe)"
Start-Process $AppExe
$h = Wait-Window 90
Result ($h -ne [IntPtr]::Zero) "started with its window: $([KScreen]::Describe($h))"
Start-Sleep 8; Skip-Welcome; Place-Window; Start-Sleep 2; Shot 'f0-started'

Note '==> Tasks: a first task with a time, then a second'
Keys '^+n'; Start-Sleep 3
Keys 'Pick up the parcel'; Start-Sleep 1
$whenOk = Click-Name @('When') 4
Start-Sleep 2; Dump 'when'; Shot 'f1-when'
$chips = @(Nodes | Where-Object { $_.Name -match '^\d{1,2}(:\d\d)?\s?(AM|PM)?$' -and $_.W -gt 0 })
Info "When's time chips: $(($chips | ForEach-Object { $_.Name }) -join ' | ')"
$chip = $chips | Select-Object -Last 1
if ($chip) { [KScreen]::Click([int]($chip.X + $chip.W / 2), [int]($chip.Y + $chip.H / 2)); Note "clicked time '$($chip.Name)'"; Start-Sleep 1 }
$go = Find-Name @('Add ', 'Save') 3 -Prefix
if ($go -and $go.Name -ne 'Add task') { [KScreen]::Click([int]($go.X + $go.W / 2), [int]($go.Y + $go.H / 2)); Note "clicked '$($go.Name)'" }
Start-Sleep 1
if (-not (Find-Name @('Pick up the parcel') 2 -Contains)) { Keys '{ENTER}'; Note 'the task was not added by When; Enter' }
$toast1 = Toast-Watch 5
Shot 'f2-do-now-time'; Dump 'do now time'
$card = @(Says | Where-Object { $_ -match 'Pick up the parcel|Do now|\d:\d\d' } | Select-Object -First 12)
Info "Tasks after the first task: $($card -join ' | ')"
$dn = Find-Name @('Do now') 2
$timeOnCard = if ($chip) { @(Says | Where-Object { $_ -like "*$($chip.Name)*" }) } else { @() }
Result ([bool]$chip -and [bool]$dn -and $timeOnCard.Count -gt 0) "a first task with a time ($($chip.Name)) is Do now and its card shows the time: $($timeOnCard -join ' | ')"
Result (-not $toast1) "no 'Added to the end of the list' for the task the card shows$(if ($toast1) { ": $toast1" })"
Keys '^+n'; Start-Sleep 2; Keys 'Water the plants'; Start-Sleep 1; Keys '{ENTER}'
$toast2 = Toast-Watch 5
Shot 'f3-second'
Info "Tasks after a second task: $((@(Says | Where-Object { $_ -match 'Water the plants|Pick up the parcel|Which is more' } | Select-Object -First 8)) -join ' | ')"
Result (-not $toast2) "no 'Added to the end of the list' for a second task the page shows$(if ($toast2) { ": $toast2" })"

Note '==> Calendar and its sidebar'
Keys '%6'; Start-Sleep 5
if (-not (Find-Name @('Today') 3 -Prefix)) { Click-Name @('Calendar') 4 | Out-Null; Start-Sleep 4 }
Result ([bool](Find-Name @('Month') 3)) "Calendar opens: $((@(Says | Select-Object -First 6)) -join ' | ')"
Shot 'f4-calendar'; Dump 'calendar'; Side 'normal'
$b = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
[KScreen]::MoveWindow((Win), $b.X, $b.Y, 1000, 500, $true) | Out-Null; Start-Sleep 3
Shot 'f5-calendar-low'; Dump 'calendar low'; Side 'low'
Place-Window

Note '==> Calculator'
Keys '%1'; Start-Sleep 3; Keys '^n'; Start-Sleep 2
Paste "Hotel: 9 nights $([char]0x00D7) $([char]0x20AC)128"; Keys '{ENTER}'
Paste '+ 18% VAT'; Keys '{ENTER}'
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
$recap = Find-Name @('recap', 'Recap') 3 -Contains
if (-not $recap) { Click-Name @('1-day writing streak', 'writing streak') 3 -Contains | Out-Null; Start-Sleep 3; $recap = Find-Name @('recap', 'Recap') 3 -Contains }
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
} else { Info "Kapy AI share: no recap with Ask Kapy AI reachable on this fresh profile (recap: '$($recap.Name)'); left out" }
Info 'Make a post: left out: it needs an account, and this rig does not sign in'
Get-Process kapy_notes -ErrorAction SilentlyContinue | Stop-Process -Force
