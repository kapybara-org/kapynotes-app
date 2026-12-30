; Inno Setup script for the Windows build — the counterpart to the macOS DMG.
;
; Built by .github/workflows/desktop-ci.yml on every pull request and by
; desktop-release.yml on a tag, neither of which can run on macOS.
; To build by hand on a Windows box, from the repository root:
;
;   flutter build windows --release
;   powershell -NoProfile -ExecutionPolicy Bypass -File packaging\windows\stage_vc_runtime.ps1
;   iscc packaging\windows\kapynotes.iss
;
; Output: build\release\KapyNotes-<version>-setup.exe, matching the DMG's
; KapyNotes-<version>.dmg. The version comes from pubspec.yaml via /DAppVersion;
; the fallback below only applies when building by hand without that flag.

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif

; `flutter build windows --release` writes here, and stage_vc_runtime.ps1 adds
; the app-local Visual C++ runtime. The exe alone is not runnable: those DLLs,
; flutter_windows.dll, the plugin DLLs and data\ all have to travel with it.
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif

#define AppName "Kapy Notes"
#define AppPublisher "Kapybara LLC"
#define AppUrl "https://kapynotes.com"
#define AppExe "kapy_notes.exe"
#define AppUserModelId "Kapybara.KapyNotes"
#define ToastActivator "A4642D92-2F13-480D-8B6D-A325504AF5CB"

[Setup]
; Identifies the app to Windows across upgrades and uninstalls. Never change
; it — a new GUID makes 1.0.1 install alongside 1.0.0 instead of replacing it.
AppId={{F6B274FD-6C52-4DEB-90BF-ED8551F7AE61}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
VersionInfoVersion={#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppUrl}
AppSupportURL={#AppUrl}/support
AppUpdatesURL={#AppUrl}

; Per-user install under %LOCALAPPDATA%\Programs. This is what keeps the
; installer from raising a UAC prompt: a notes app has no business asking for
; administrator rights, and a machine-wide install would need them.
PrivilegesRequired=lowest
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes

; Flutter only produces a 64-bit Windows binary.
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

OutputDir=..\..\build\release
OutputBaseFilename=KapyNotes-{#AppVersion}-setup
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
WizardStyle=modern

; The wizard's own artwork, so installing looks like this app rather than like
; Inno. The small mark rides the top right of every page; the tall panel is the
; left of the Setup Completed page — and of the Welcome page, for anyone who
; ever turns that back on with DisableWelcomePage=no. It is off by default in
; Inno 6, and worth leaving off: a page whose only job is to be looked at is
; still a click.
;
; Both are drawn at Inno's 250% DPI sizes, and Inno scales them down for
; everything below that: the small mark by tool/generate_brand_icons.py with
; the app icons, the tall panel by tool/generate_windows_installer_art.swift. Relative to
; this script, like SetupIconFile above. PNG — rather than the .bmp this used
; to have to be — needs Inno Setup 6.3 or newer.
WizardImageFile=wizard-image.png
WizardSmallImageFile=wizard-small.png
Compression=lzma2/max
SolidCompression=yes
; Closes a running copy before replacing the files it holds open, through
; Windows Restart Manager.
;
; "force" rather than "yes" because of what "yes" leaves behind. Restart
; Manager asks a window to close, and a copy set to keep running in the
; background answers that by hiding to the tray: the window goes, the process
; stays, the DLLs stay locked and the install fails. "force" still asks
; politely first and only terminates after thirty seconds of being ignored —
; which is exactly the grace an older build needs, since the copy being
; replaced is always the one built before the runner learned to answer.
CloseApplications=force
; Restart Manager will not put the app back. It only restarts applications
; that registered themselves with RegisterApplicationRestart, and this one has
; no reason to: the [Run] entry below does the same job for every install,
; silent or not, and one mechanism that always works beats two that half do.
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; Flutter's Windows host is dynamically linked to Microsoft's Visual C++
; runtime. stage_vc_runtime.ps1 stages the matching app-local copies so a
; clean PC can run Kapy Notes without a separate download or an administrator
; prompt. Name Flutter's three required DLLs explicitly: ISCC will then refuse
; to produce a broken installer if that staging ever regresses. Any companion
; CRT DLLs selected by that script still travel through the wildcard below.
Source: "{#SourceDir}\msvcp140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\vcruntime140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\vcruntime140_1.dll"; DestDir: "{app}"; Flags: ignoreversion

; printing's PDFium, installed beside the exe by windows/CMakeLists.txt. The
; plugin DLL imports it, so without it the app does not start. Named here for
; the same reason as the runtime above: ISCC fails if it is missing.
Source: "{#SourceDir}\pdfium.dll"; DestDir: "{app}"; Flags: ignoreversion

; Everything Flutter put in the build directory, minus the Intel NPU stack the
; on-device summariser's runtime carries for Lunar Lake and Panther Lake
; laptops: OpenVINO, its NPU plugin and compiler, TBB, and the LiteRT dispatch
; bridge that loads them. Around a hundred megabytes on disk, and the app never
; asks for that backend — GemmaSummarizer opens the model on the GPU, and the
; runtime falls back to the CPU by itself. Mirrors what the iOS build does with
; the whole runtime and Android does with Play Feature Delivery: nobody pays
; for on-device code they never turn on. Patterns without a path match on the
; file name wherever it is in the tree.
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs; Excludes: "msvcp140.dll,vcruntime140.dll,vcruntime140_1.dll,pdfium.dll,openvino*.dll,tbb*.dll,LiteRtDispatch.dll"

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Registry]
; "Open at login" is written by the app itself, into the per-user autorun list.
; Setup creates nothing here — ValueType none sees to that — and only claims
; the value so uninstalling takes it away too. Without this, removing the app
; would leave Windows starting a path that no longer exists.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "{#AppName}"; Flags: uninsdeletevalue

; kapynotes://join/<token> and kapynotes://space/<token>, which the "Open in
; Kapy Notes" button on kapynotes.com opens. Per user, like everything else
; this installer writes, and deleted on uninstall so Windows is not left
; offering to open links with a program that is gone. A second copy started by
; a link hands it to the one already running: see HandOverToRunningInstance.
Root: HKCU; Subkey: "Software\Classes\kapynotes"; ValueType: string; ValueName: ""; ValueData: "URL:Kapy Notes"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\kapynotes"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\kapynotes\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExe}"",0"
Root: HKCU; Subkey: "Software\Classes\kapynotes\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExe}"" ""%1"""

; Reminders. A click on a toast while the app is closed starts it through
; this COM server, which Windows launches with -Embedding; the app then takes
; the click as it registers its activator. The AppUserModelId key is written
; by the app on each start (flutter_local_notifications) and only claimed
; here, so uninstalling takes it away. Both ids match
; lib/notify/plugin_reminder_host.dart; change them together. Neither goes
; on the shortcuts: a taskbar pin made before reminders would stop grouping
; with the window.
Root: HKCU; Subkey: "Software\Classes\CLSID\{{{#ToastActivator}}"; ValueType: string; ValueName: ""; ValueData: "{#AppName}"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\CLSID\{{{#ToastActivator}}\LocalServer32"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExe}"""
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\{#AppUserModelId}"; ValueType: none; Flags: uninsdeletekey

[Run]
; The checkbox on the Setup Completed page, for someone who ran this by hand.
; runasoriginaluser so that an installer started elevated — which is a
; tempting way past the SmartScreen warning — does not hand the user an app
; running as administrator.
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#StringChange(AppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent runasoriginaluser
; And the same thing for an update. The app runs this installer with
; /VERYSILENT — as WinSparkle did before it — so there is no Setup Completed
; page for that checkbox to live on and the entry above is skipped, which
; used to leave every in-app update finishing with the app closed and nothing
; bringing it back.
;
; Harmless if something else got there first: the runner holds a single
; instance mutex, so a second copy hands over to the one already running and
; exits.
Filename: "{app}\{#AppExe}"; Flags: nowait runasoriginaluser; Check: WizardSilent

[InstallDelete]
; WinSparkle, which updated the builds before the app downloaded its own
; updates. Nothing loads it any more, and [Files] only ever adds.
Type: files; Name: "{app}\WinSparkle.dll"

[UninstallDelete]
; Notes live in %APPDATA% (path_provider) and are deliberately left behind on
; uninstall. Only the app's own installed files go.
Type: dirifempty; Name: "{app}"
; And any update the app downloaded and never installed. Local rather than
; roaming app data: see WindowsUpdateInstaller.
Type: filesandordirs; Name: "{localappdata}\com.kapybara\Kapy Notes\Updates"
