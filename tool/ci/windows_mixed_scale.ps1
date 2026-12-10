# Gives a Windows runner the desktop on which the window used to open past
# every screen: a 150% monitor as the primary, with a 100% monitor to its
# right. The runner has one display, so the second is Amyuni's virtual display
# driver (usbmmidd), which becomes the 150% primary.
#
#   pwsh tool/ci/windows_mixed_scale.ps1
#
# It installs a driver and rearranges the displays, so it refuses to run
# anywhere but CI.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

if ($env:CI -ne 'true') {
  Write-Error 'windows_mixed_scale.ps1 is for CI runners: it installs a display driver.'
  exit 2
}

$zip = Join-Path $env:RUNNER_TEMP 'usbmmidd_v2.zip'
$dir = Join-Path $env:RUNNER_TEMP 'usbmmidd'
# Amyuni's site is the one thing here outside GitHub. When it cannot be
# reached the check carries on with the runner's one display, and says so.
$downloaded = $false
foreach ($attempt in 1..5) {
  try {
    Invoke-WebRequest 'https://www.amyuni.com/downloads/usbmmidd_v2.zip' -OutFile $zip -TimeoutSec 60
    $downloaded = $true
    break
  } catch {
    Write-Host "Download attempt $attempt failed: $($_.Exception.Message)"
    if ($attempt -lt 5) { Start-Sleep -Seconds 20 }
  }
}
if (-not $downloaded) {
  Write-Host '::warning::Skipped the mixed-scale desktop: the virtual display driver could not be downloaded.'
  exit 0
}
$expected = '629B51E9944762BAE73948171C65D09A79595CF4C771A82EBC003FBBA5B24F51'
if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $expected) {
  throw "$zip is not the usbmmidd build this was written against"
}
Expand-Archive $zip -DestinationPath $dir -Force
$installer = Get-ChildItem $dir -Recurse -Filter deviceinstaller64.exe | Select-Object -First 1
Push-Location $installer.DirectoryName
& .\deviceinstaller64.exe install usbmmidd.inf usbmmidd | Out-Host
& .\deviceinstaller64.exe enableidd 1 | Out-Host
Pop-Location
Start-Sleep -Seconds 5

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class MixedScale {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  public struct DISPLAY_DEVICE {
    public int cb;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
    public int StateFlags;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
  }

  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  public struct DEVMODE {
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
    public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
    public int dmFields;
    public int dmPositionX, dmPositionY;
    public int dmDisplayOrientation, dmDisplayFixedOutput;
    public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
    public short dmLogPixels;
    public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
    public int dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
  }

  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplayDevices(string device, int index, ref DISPLAY_DEVICE info, int flags);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettings(string device, int mode, ref DEVMODE info);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettingsEx(string device, ref DEVMODE mode, IntPtr hwnd, int flags, IntPtr param);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettingsEx(string device, IntPtr mode, IntPtr hwnd, int flags, IntPtr param);

  [StructLayout(LayoutKind.Sequential)] struct LUID { public uint Low; public int High; }
  [StructLayout(LayoutKind.Sequential)] struct PATH_SOURCE { public LUID adapterId; public uint id; public uint modeInfoIdx; public uint statusFlags; }
  [StructLayout(LayoutKind.Sequential)] struct PATH_TARGET { public LUID adapterId; public uint id; public uint modeInfoIdx; public int outputTechnology; public int rotation; public int scaling; public uint refreshNum; public uint refreshDen; public int scanLineOrdering; public bool targetAvailable; public uint statusFlags; }
  [StructLayout(LayoutKind.Sequential)] struct PATH_INFO { public PATH_SOURCE sourceInfo; public PATH_TARGET targetInfo; public uint flags; }
  [StructLayout(LayoutKind.Sequential)] struct MODE_INFO { public int infoType; public uint id; public LUID adapterId; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 48)] public byte[] info; }
  [StructLayout(LayoutKind.Sequential)] struct HEADER { public int type; public int size; public LUID adapterId; public uint id; }
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct SOURCE_NAME { public HEADER header; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string viewGdiDeviceName; }
  [StructLayout(LayoutKind.Sequential)] struct GET_DPI { public HEADER header; public int minScaleRel; public int curScaleRel; public int maxScaleRel; }
  [StructLayout(LayoutKind.Sequential)] struct SET_DPI { public HEADER header; public int scaleRel; }

  [DllImport("user32.dll")] static extern int GetDisplayConfigBufferSizes(uint flags, out uint paths, out uint modes);
  [DllImport("user32.dll")] static extern int QueryDisplayConfig(uint flags, ref uint paths, [Out] PATH_INFO[] pathArray, ref uint modes, [Out] MODE_INFO[] modeArray, IntPtr topology);
  [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(ref SOURCE_NAME packet);
  [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(ref GET_DPI packet);
  [DllImport("user32.dll")] static extern int DisplayConfigSetDeviceInfo(ref SET_DPI packet);

  static readonly int[] Scales = { 100, 125, 150, 175, 200, 225, 250, 300, 350, 400, 450, 500 };

  public static List<string> Attached() {
    var names = new List<string>();
    for (int i = 0; ; i++) {
      var d = new DISPLAY_DEVICE(); d.cb = Marshal.SizeOf(d);
      if (!EnumDisplayDevices(null, i, ref d, 0)) break;
      Console.WriteLine("  " + d.DeviceName + " '" + d.DeviceString + "' flags " + d.StateFlags);
      if ((d.StateFlags & 1) != 0 || d.DeviceString.Contains("USB Mobile Monitor")) names.Add(d.DeviceName + "|" + d.DeviceString);
    }
    return names;
  }

  public static int Arrange(string primary, int width, int height, string secondary, int secondaryWidth) {
    var mode = new DEVMODE(); mode.dmSize = (short)Marshal.SizeOf(mode);
    EnumDisplaySettings(primary, -1, ref mode);
    mode.dmPelsWidth = width; mode.dmPelsHeight = height; mode.dmPositionX = 0; mode.dmPositionY = 0;
    mode.dmFields = 0x20 | 0x80000 | 0x100000;
    int a = ChangeDisplaySettingsEx(primary, ref mode, IntPtr.Zero, 0x1 | 0x10 | 0x10000000, IntPtr.Zero);
    var other = new DEVMODE(); other.dmSize = (short)Marshal.SizeOf(other);
    EnumDisplaySettings(secondary, -1, ref other);
    other.dmPositionX = width; other.dmPositionY = 0;
    other.dmFields = 0x20;
    int b = ChangeDisplaySettingsEx(secondary, ref other, IntPtr.Zero, 0x1 | 0x10000000, IntPtr.Zero);
    int c = ChangeDisplaySettingsEx(null, IntPtr.Zero, IntPtr.Zero, 0, IntPtr.Zero);
    return a * 10000 + b * 100 + c;
  }

  public static string SetScale(string gdiName, int percent) {
    uint paths, modes;
    GetDisplayConfigBufferSizes(2, out paths, out modes);
    var pathArray = new PATH_INFO[paths]; var modeArray = new MODE_INFO[modes];
    int q = QueryDisplayConfig(2, ref paths, pathArray, ref modes, modeArray, IntPtr.Zero);
    if (q != 0) return "QueryDisplayConfig " + q;
    foreach (var path in pathArray) {
      var name = new SOURCE_NAME();
      name.header.type = 1; name.header.size = Marshal.SizeOf(name);
      name.header.adapterId = path.sourceInfo.adapterId; name.header.id = path.sourceInfo.id;
      DisplayConfigGetDeviceInfo(ref name);
      if (name.viewGdiDeviceName != gdiName) continue;
      var get = new GET_DPI();
      get.header.type = -3; get.header.size = Marshal.SizeOf(get);
      get.header.adapterId = path.sourceInfo.adapterId; get.header.id = path.sourceInfo.id;
      DisplayConfigGetDeviceInfo(ref get);
      int recommended = Math.Abs(get.minScaleRel);
      int wanted = Array.IndexOf(Scales, percent);
      var set = new SET_DPI();
      set.header.type = -4; set.header.size = Marshal.SizeOf(set);
      set.header.adapterId = path.sourceInfo.adapterId; set.header.id = path.sourceInfo.id;
      set.scaleRel = wanted - recommended;
      int r = DisplayConfigSetDeviceInfo(ref set);
      return gdiName + " range " + get.minScaleRel + ".." + get.maxScaleRel + " was " + get.curScaleRel + ", set " + set.scaleRel + " -> " + r;
    }
    return gdiName + " not found";
  }
}
'@

Write-Host 'Display devices:'
$attached = [MixedScale]::Attached()
$virtual = $attached | Where-Object { $_ -like '*USB Mobile Monitor*' } | Select-Object -First 1
$basic = $attached | Where-Object { $_ -notlike '*USB Mobile Monitor*' } | Select-Object -First 1
if (-not $virtual) { throw 'The virtual display did not appear' }
$virtualName = $virtual.Split('|')[0]
$basicName = $basic.Split('|')[0]
Write-Host "Arrange: $([MixedScale]::Arrange($virtualName, 1920, 1080, $basicName, 1024))"
Start-Sleep -Seconds 3
Write-Host "Scale: $([MixedScale]::SetScale($virtualName, 150))"
Write-Host "Scale: $([MixedScale]::SetScale($basicName, 100))"
Start-Sleep -Seconds 3
