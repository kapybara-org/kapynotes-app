# Installs the Microsoft Store's MSIX of Kapy Notes on a CI runner and checks
# that it behaves inside its package: it starts, keeps its notes where
# setup.exe's copy does, leaves updating to the Store, opens kapynotes://
# links, hands over to a copy already running, starts at login through its
# startup task, lives beside setup.exe's copy and survives that copy's
# uninstall, and uninstalls cleanly.
#
#   pwsh tool/ci/windows_msix_check.ps1 -Msix build\msix\KapyNotes-1.35.49-store.msix `
#     -SetupExe build\release\KapyNotes-1.35.49-setup.exe `
#     -StartupCheck build\startup_task\Release\startup_task_check.exe
#
# It signs with a throwaway certificate it trusts machine-wide, installs and
# removes packages, and deletes the app's data, so it refuses to run anywhere
# but CI.
param(
  [Parameter(Mandatory = $true)] [string] $Msix,
  [Parameter(Mandatory = $true)] [string] $SetupExe,
  [Parameter(Mandatory = $true)] [string] $StartupCheck,
  [string] $Stage = 'build\msix\stage',
  [string] $Identity = 'packaging\windows\msix\StoreIdentity.psd1',
  [string] $WorkDir = 'build\msix-check'
)
$ErrorActionPreference = 'Stop'

if ($env:CI -ne 'true') {
  Write-Error 'windows_msix_check.ps1 is for CI runners: it trusts a test certificate and deletes the app''s data.'
  exit 2
}

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class KapyMsix {
  [ComImport, Guid("2e941141-7f97-4756-ba1d-9decde894a3d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IApplicationActivationManager {
    [PreserveSig] int ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string appUserModelId,
      [MarshalAs(UnmanagedType.LPWStr)] string arguments, int options, out uint processId);
  }
  [ComImport, Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C")] class ApplicationActivationManager {}

  // Starts a packaged app the way Start does, and returns its process id.
  public static uint Activate(string aumid, string arguments) {
    var manager = (IApplicationActivationManager)new ApplicationActivationManager();
    uint pid;
    int hr = manager.ActivateApplication(aumid, arguments, 0, out pid);
    if (hr < 0) Marshal.ThrowExceptionForHR(hr);
    return pid;
  }

  delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc proc, IntPtr lParam);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd, StringBuilder name, int max);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);

  public static IntPtr Window(int pid) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((hwnd, l) => {
      uint owner;
      GetWindowThreadProcessId(hwnd, out owner);
      if (owner != (uint)pid) return true;
      var name = new StringBuilder(64);
      GetClassName(hwnd, name, name.Capacity);
      if (name.ToString() != "FLUTTER_RUNNER_WIN32_WINDOW") return true;
      found = hwnd;
      return false;
    }, IntPtr.Zero);
    return found;
  }
}
'@

$failures = [System.Collections.Generic.List[string]]::new()
function Check([string] $name, [bool] $ok, [string] $detail = '') {
  if ($ok) {
    Write-Host "PASS  $name"
  } else {
    Write-Host "::error::FAIL  $name$(if ($detail) { " — $detail" })"
    $failures.Add($name)
  }
}
function Note([string] $text) { Write-Host "NOTE  $text" }

function Wait-Until([scriptblock] $condition, [int] $seconds) {
  $deadline = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $deadline) {
    $value = & $condition
    if ($value) { return $value }
    Start-Sleep -Milliseconds 250
  }
  return $null
}

function Kapy-Processes {
  @(Get-CimInstance Win32_Process -Filter "Name = 'kapy_notes.exe'")
}
function Stop-Kapy {
  Get-Process kapy_notes -ErrorAction SilentlyContinue | Stop-Process -Force
  Wait-Until { (Kapy-Processes).Count -eq 0 } 15 | Out-Null
}
function Visible-Window([int] $processId, [int] $seconds = 60) {
  Wait-Until {
    $hwnd = [KapyMsix]::Window($processId)
    if ($hwnd -ne [IntPtr]::Zero -and [KapyMsix]::IsWindowVisible($hwnd)) { $hwnd }
  } $seconds
}

# What the window shows, for the run's artifact.
function Save-Window([IntPtr] $hwnd, [string] $name) {
  Add-Type -AssemblyName System.Drawing
  [KapyMsix]::SetForegroundWindow($hwnd) | Out-Null
  Start-Sleep -Seconds 2
  $rect = New-Object KapyMsix+RECT
  [KapyMsix]::GetWindowRect($hwnd, [ref]$rect) | Out-Null
  $width = $rect.Right - $rect.Left
  $height = $rect.Bottom - $rect.Top
  if ($width -le 0 -or $height -le 0) { return }
  $bitmap = New-Object System.Drawing.Bitmap $width, $height
  $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
  $graphics.CopyFromScreen($rect.Left, $rect.Top, 0, 0, $bitmap.Size)
  $bitmap.Save((Join-Path $work "$name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
  $graphics.Dispose()
  $bitmap.Dispose()
}

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Set-Location $root
$work = Join-Path $root $WorkDir
if (Test-Path $work) { Remove-Item $work -Recurse -Force }
New-Item -ItemType Directory -Force -Path $work | Out-Null

$id = Import-PowerShellDataFile $Identity
$data = Join-Path $env:APPDATA 'com.kapybara\Kapy Notes'
$localData = Join-Path $env:LOCALAPPDATA 'com.kapybara\Kapy Notes'
$store = Join-Path $data 'kapy-notes.json'
$startupLog = Join-Path $data 'startup.log'

Stop-Kapy
foreach ($dir in $data, $localData) { if (Test-Path $dir) { Remove-Item $dir -Recurse -Force } }

# Activation starts the Store copy with Windows' environment, not this job's,
# so it can't see CI=true: the switch in its notes store keeps every copy this
# check starts from sending a usage count.
New-Item -ItemType Directory -Force -Path $data | Out-Null
[System.IO.File]::WriteAllText($store, '{"shareUsageCounts.v1":false}', (New-Object System.Text.UTF8Encoding $false))
function Store-Keys {
  try { @((Get-Content $store -Raw | ConvertFrom-Json -AsHashtable).Keys) } catch { @() }
}

function Find-SdkTool($name) {
  (Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\$name" |
    Sort-Object { [version]$_.Directory.Parent.Name } -Descending |
    Select-Object -First 1).FullName
}
$signtool = Find-SdkTool 'signtool.exe'
$makeappx = Find-SdkTool 'makeappx.exe'

# A throwaway certificate named exactly as the package's publisher, trusted
# on this runner alone. The Store signs the real one.
$cert = New-SelfSignedCertificate -Type Custom -Subject $id.Publisher -KeyUsage DigitalSignature `
  -FriendlyName 'Kapy Notes MSIX check' -CertStoreLocation 'Cert:\CurrentUser\My' `
  -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}')
$cer = Join-Path $work 'test.cer'
Export-Certificate -Cert $cert -FilePath $cer | Out-Null
Import-Certificate -FilePath $cer -CertStoreLocation 'Cert:\LocalMachine\TrustedPeople' | Out-Null

function Sign-Copy([string] $package, [string] $name) {
  $signed = Join-Path $work $name
  Copy-Item $package $signed
  & $signtool sign /fd SHA256 /sha1 $cert.Thumbprint /s My $signed | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "signtool failed on $name" }
  $signed
}

# --- Contents -------------------------------------------------------------
# What setup.exe installs (kapynotes.iss) and build_msix.ps1 packs keep the
# same list: the runtime and PDFium in, the unused Intel NPU stack out.
$staged = Get-ChildItem (Resolve-Path $Stage) -Recurse -File | ForEach-Object Name
$missing = @('kapy_notes.exe', 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll', 'pdfium.dll') | Where-Object { $_ -notin $staged }
Check 'packs the app, its Visual C++ runtime and PDFium' ($missing.Count -eq 0) ($missing -join ', ')
$unwanted = $staged | Where-Object { $_ -like 'openvino*.dll' -or $_ -like 'tbb*.dll' -or $_ -eq 'LiteRtDispatch.dll' }
Check 'leaves out the Intel NPU stack' ($unwanted.Count -eq 0) ($unwanted -join ', ')

# --- Install --------------------------------------------------------------
$signed = Sign-Copy (Resolve-Path $Msix) 'store-signed.msix'
Add-AppxPackage -Path $signed
$pkg = Get-AppxPackage -Name $id.IdentityName
Check 'installs' ($null -ne $pkg -and $pkg.Status -eq 'Ok') "$($pkg.Status)"
$pfn = $pkg.PackageFamilyName
$aumid = "$pfn!KapyNotes"
$install = $pkg.InstallLocation
Note "installed $($pkg.PackageFullName) at $install"
Check 'installs under WindowsApps' ($install -like '*\WindowsApps\*') $install

# --- First launch ---------------------------------------------------------
$appPid = [int][KapyMsix]::Activate($aumid, '')
$window = Visible-Window $appPid
Check 'opens a visible window' ($null -ne $window)
if ($window) { Save-Window $window 'store-first-launch' }
$process = Get-Process -Id $appPid -ErrorAction SilentlyContinue
Check 'runs from its package' ($process -and $process.Path -like "$install\*") "$($process.Path)"

# Native writes (the runner's startup log) and Dart's (the notes store) land
# in the real AppData, not in the package's private copy of it.
Check 'native code writes the real AppData' ([bool](Wait-Until { Test-Path $startupLog } 30)) $startupLog
Check 'the notes store is in the real AppData' ([bool](Wait-Until { (Store-Keys) -contains 'notes.v2' } 60)) $store
$private = Join-Path $env:LOCALAPPDATA "Packages\$pfn\LocalCache"
$redirected = @(Get-ChildItem $private -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.FullName -like '*com.kapybara*' })
Check 'nothing is redirected into the package' ($redirected.Count -eq 0) (($redirected | ForEach-Object FullName) -join ', ')

# The update check runs 5 s after launch. Give it four times that.
Start-Sleep -Seconds 20
$saved = if (Test-Path $store) { Get-Content $store -Raw | ConvertFrom-Json -AsHashtable } else { @{} }
Check 'checks for no updates of its own' (-not $saved.ContainsKey('updates.v1'))
Check 'downloads no installer' (-not (Test-Path (Join-Path $localData 'Updates')))
Check 'sends no usage count from CI' ($saved['shareUsageCounts.v1'] -eq $false -and -not $saved.ContainsKey('usageCounts.v1'))

# A second start hands over to the copy already running.
$second = [int][KapyMsix]::Activate($aumid, '')
$gone = Wait-Until { -not (Get-Process -Id $second -ErrorAction SilentlyContinue) } 40
Check 'a second start hands over to the first' ($gone -and (Get-Process -Id $appPid -ErrorAction SilentlyContinue)) `
  "processes: $((Kapy-Processes).Count)"
Stop-Kapy

# --- Connected apps -------------------------------------------------------
# What Codex, Claude Code and the other connected apps reach: the app's
# connection on 127.0.0.1, which an app outside the package calls with the
# key Kapy Notes gave it. The key's record is put where setup.exe's copy keeps
# it, in the secure storage file (DPAPI, current user) beside the notes, so
# this also shows the Store copy reads what that copy wrote.
Add-Type -AssemblyName System.Security
$port = 47823
$token = "ci-check-$([guid]::NewGuid().ToString('N'))"
$sha = [System.Security.Cryptography.SHA256]::Create()
$hash = -join ($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($token)) | ForEach-Object { $_.ToString('x2') })
$connections = ConvertTo-Json -Compress @(@{ kind = 'codex'; hash = $hash; created = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() })
$secrets = ConvertTo-Json -Compress @{ 'mcp.clients.v1' = $connections }
$sealed = [System.Security.Cryptography.ProtectedData]::Protect(
  [System.Text.Encoding]::UTF8.GetBytes($secrets), $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
[System.IO.File]::WriteAllBytes((Join-Path $data 'flutter_secure_storage.dat'), $sealed)
$saved = if (Test-Path $store) { Get-Content $store -Raw | ConvertFrom-Json -AsHashtable } else { @{} }
$saved['mcp.v1'] = @{ enabled = $true; port = $port; levels = @{ codex = 'read' } }
[System.IO.File]::WriteAllText($store, (ConvertTo-Json $saved -Depth 32 -Compress), (New-Object System.Text.UTF8Encoding $false))

$appPid = [int][KapyMsix]::Activate($aumid, '')
Visible-Window $appPid | Out-Null
function Call-Connection([hashtable] $headers) {
  try {
    $response = Invoke-WebRequest -Uri "http://127.0.0.1:$port/mcp" -Method Post -SkipHttpErrorCheck -TimeoutSec 10 `
      -ContentType 'application/json' -Headers $headers `
      -Body '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"ci-check","version":"1"}}}'
    $response
  } catch { $null }
}
$answer = Wait-Until { Call-Connection @{ Accept = 'application/json, text/event-stream' } } 60
Check 'connected apps reach the Store copy on this computer, and a call without a key is refused' ($answer -and $answer.StatusCode -eq 401) "$($answer.StatusCode)"
$answer = Call-Connection @{ Accept = 'application/json, text/event-stream'; Authorization = "Bearer $token" }
$body = if ($answer) { "$($answer.Content)" } else { '' }
Check 'a connected app''s key, kept in secure storage, is accepted' ($answer -and $answer.StatusCode -eq 200 -and $body -like '*serverInfo*') `
  "$($answer.StatusCode) $($body.Substring(0, [math]::Min(300, $body.Length)))"
Stop-Kapy

# --- Links ----------------------------------------------------------------
function Opened-By([string] $link, [int] $seconds = 30) {
  Wait-Until {
    Kapy-Processes | Where-Object { $_.CommandLine -like "*$link*" } | Select-Object -First 1
  } $seconds
}
$link = 'kapynotes://join/ci-check-store'
Start-Process $link
$opened = Opened-By $link
Check 'opens kapynotes:// links with the link on its command line' ($opened -and $opened.ExecutablePath -like "$install\*") `
  "$($opened.ExecutablePath) $($opened.CommandLine)"
Stop-Kapy

# --- Beside setup.exe -----------------------------------------------------
# A per-user install, which starts its copy when silent (kapynotes.iss).
& $SetupExe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CURRENTUSER | Out-Null
$programs = Join-Path $env:LOCALAPPDATA 'Programs\Kapy Notes'
$classic = Wait-Until { Kapy-Processes | Where-Object { $_.ExecutablePath -like "$programs\*" } | Select-Object -First 1 } 60
Check 'setup.exe installs beside it and starts' ($null -ne $classic)
$classicChecked = Wait-Until {
  (Test-Path $store) -and (Get-Content $store -Raw | ConvertFrom-Json -AsHashtable).ContainsKey('updates.v1')
} 60
Check 'setup.exe''s copy still checks for updates, in the same notes store' ([bool]$classicChecked)

$storePid = [int][KapyMsix]::Activate($aumid, '')
$handed = Wait-Until { -not (Get-Process -Id $storePid -ErrorAction SilentlyContinue) } 40
Check 'the Store copy hands over to setup.exe''s copy rather than open the same notes twice' `
  ($handed -and (Kapy-Processes).Count -eq 1)
Stop-Kapy

$bothLink = 'kapynotes://join/ci-check-both'
Start-Process $bothLink
$bothOpened = Opened-By $bothLink 20
if ($bothOpened) {
  Note "with both installed, kapynotes:// opened $($bothOpened.ExecutablePath)"
} else {
  Note 'with both installed, kapynotes:// opened neither copy within 20 s (Windows may be asking which app to use)'
}
Stop-Kapy
Get-Process OpenWith -ErrorAction SilentlyContinue | Stop-Process -Force

& (Join-Path $programs 'unins000.exe') /VERYSILENT /SUPPRESSMSGBOXES /NORESTART | Out-Null
Wait-Until { -not (Test-Path (Join-Path $programs 'kapy_notes.exe')) } 60 | Out-Null
Check 'setup.exe''s copy uninstalls' (-not (Test-Path (Join-Path $programs 'kapy_notes.exe')))
Check 'notes stay after setup.exe''s copy is gone' (Test-Path $store)

$afterLink = 'kapynotes://join/ci-check-after'
Start-Process $afterLink
$afterOpened = Opened-By $afterLink
Check 'links open the Store copy once setup.exe''s copy is gone' ($afterOpened -and $afterOpened.ExecutablePath -like "$install\*") `
  "$($afterOpened.ExecutablePath)"
$afterWindow = if ($afterOpened) { Visible-Window ([int]$afterOpened.ProcessId) } else { $null }
Check 'the Store copy opens with setup.exe''s notes' ($null -ne $afterWindow)
Stop-Kapy

# --- Start at login -------------------------------------------------------
# The app's own startup-task code, run from inside a copy of the package
# whose kapy_notes.exe is tool/ci/startup_task's check, so it runs as the
# application that declares the task. Same identity and version, so the Store
# copy comes off first.
Remove-AppxPackage -Package $pkg.PackageFullName
$checkStage = Join-Path $work 'check-stage'
Copy-Item (Resolve-Path $Stage) $checkStage -Recurse
Copy-Item (Resolve-Path $StartupCheck) (Join-Path $checkStage 'kapy_notes.exe') -Force
$checkPackage = Join-Path $work 'check.msix'
& $makeappx pack /d $checkStage /p $checkPackage /o | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'makeappx could not pack the check package' }
Add-AppxPackage -Path (Sign-Copy $checkPackage 'check-signed.msix')
$checkPkg = Get-AppxPackage -Name $id.IdentityName

$taskKey = "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData\$pfn\KapyNotesStartup"
function Task-State { (Get-ItemProperty $taskKey -Name State -ErrorAction SilentlyContinue).State }
function Run-StartupCheck([string] $action) {
  $result = Join-Path $work "startup-$action-$([guid]::NewGuid()).txt"
  $checkPid = [int][KapyMsix]::Activate($aumid, "$action `"$result`"")
  $process = Get-Process -Id $checkPid -ErrorAction SilentlyContinue
  if ($process) { $process.WaitForExit(30000) | Out-Null }
  $line = Wait-Until { if (Test-Path $result) { (Get-Content $result -Raw).Trim() } } 10
  $exit = if ($process -and $process.HasExited) { '0x{0:X}' -f $process.ExitCode } else { 'unknown' }
  Note "startup task $action -> $line (pid $checkPid, exit $exit, registry State $(Task-State))"
  "$line"
}

# The check itself, outside the package first: it runs, and without package
# identity it finds no startup task.
$outside = Join-Path $work 'startup-outside.txt'
$direct = Start-Process (Resolve-Path $StartupCheck) -ArgumentList 'state', "`"$outside`"" -Wait -PassThru
Note "outside the package: exit $($direct.ExitCode), $(if (Test-Path $outside) { (Get-Content $outside -Raw).Trim() })"

$line = Run-StartupCheck 'state'
Check 'the startup task is there, off, and the app has package identity' ($line -eq 'identity=1 before=off answer= after=off') $line
$line = Run-StartupCheck 'on'
Check 'Open at login turns the startup task on' ($line -like '*answer=ok after=on' -and (Task-State) -eq 2) $line
$line = Run-StartupCheck 'off'
Check 'Open at login turns it off again' ($line -like '*answer=ok after=off' -and (Task-State) -ne 2) $line

# Turned off in Windows' Startup apps: the app can't turn it back on, and
# says where to.
Set-ItemProperty $taskKey -Name State -Value 1
$line = Run-StartupCheck 'on'
Check 'turned off by the person in Windows, the app says where to turn it on' `
  ($line -like '*answer=Kapy Notes is turned off in Startup apps*after=off') $line

# --- Uninstall ------------------------------------------------------------
Stop-Kapy
Remove-AppxPackage -Package $checkPkg.PackageFullName
Check 'uninstalls' ($null -eq (Get-AppxPackage -Name $id.IdentityName))
Check 'its files are gone' (-not (Test-Path $install)) $install
Check 'its startup task is gone' (-not (Test-Path (Split-Path $taskKey))) (Split-Path $taskKey)
Check 'nothing still answers kapynotes:// links' (-not (Test-Path 'HKCU:\Software\Classes\kapynotes'))
Check 'notes stay, as after setup.exe''s uninstall' (Test-Path $store)
Check 'no copy it started sent a usage count' ((Store-Keys) -notcontains 'usageCounts.v1')
Note "left in $data`: $((Get-ChildItem $data -Name) -join ', ')"

Remove-Item "Cert:\CurrentUser\My\$($cert.Thumbprint)" -ErrorAction SilentlyContinue
Get-ChildItem 'Cert:\LocalMachine\TrustedPeople' | Where-Object Thumbprint -eq $cert.Thumbprint | Remove-Item

if ($failures.Count -gt 0) {
  Write-Host "::error::$($failures.Count) MSIX check(s) failed: $($failures -join '; ')"
  exit 1
}
Write-Host 'Every MSIX check passed.'
