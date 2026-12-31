# KAPY-408 one-off, dot-sourced after ui.ps1: the app's icon as Windows shows
# it. Icon-Shots <tag> saves icon-<tag>-{exe,taskbar,desktop,start,search}.png.
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class KIcon {
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern uint PrivateExtractIcons(string f, int i, int cx, int cy, IntPtr[] h, uint[] id, uint n, uint fl);
  [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
  public static void Win() { keybd_event(0x5B, 0, 1, UIntPtr.Zero); System.Threading.Thread.Sleep(60); keybd_event(0x5B, 0, 3, UIntPtr.Zero); }
}
"@
# Out from under Show hidden icons, as a person drags it.
function Promote-Tray {
  $n = 0
  foreach ($k in @(Get-ChildItem 'HKCU:\Control Panel\NotifyIconSettings' -ErrorAction SilentlyContinue)) {
    if ((Get-ItemProperty $k.PSPath).ExecutablePath -like '*kapy_notes*') { Set-ItemProperty $k.PSPath -Name IsPromoted -Value 1 -Type DWord; $n++ }
  }
  Note "tray: $n icon entries of the app shown on the taskbar"; Start-Sleep 2
}
function Crop([string] $from, [string] $to, [int] $x, [int] $y, [int] $w, [int] $h, [int] $scale) {
  try {
    $src = New-Object System.Drawing.Bitmap (Join-Path $Out "$from.png")
    $dst = New-Object System.Drawing.Bitmap ($w * $scale), ($h * $scale)
    $g = [System.Drawing.Graphics]::FromImage($dst); $g.InterpolationMode = 'NearestNeighbor'; $g.PixelOffsetMode = 'Half'
    $g.DrawImage($src, (New-Object System.Drawing.Rectangle 0, 0, ($w * $scale), ($h * $scale)), (New-Object System.Drawing.Rectangle $x, $y, $w, $h), 'Pixel')
    $g.Dispose(); $src.Dispose(); $dst.Save((Join-Path $Out "$to.png"), [System.Drawing.Imaging.ImageFormat]::Png); $dst.Dispose()
  } catch { Note "no crop $to ($_)" }
}
function Icon-Shots([string] $tag) {
  Note "==> the app's icon as Windows shows it ($tag)"
  $h = New-Object IntPtr[] 1; $id = New-Object uint32[] 1
  if ([KIcon]::PrivateExtractIcons($AppExe, 0, 256, 256, $h, $id, 1, 0) -gt 0 -and $h[0] -ne [IntPtr]::Zero) { [System.Drawing.Icon]::FromHandle($h[0]).ToBitmap().Save((Join-Path $Out "icon-$tag-exe.png")) }
  Promote-Tray
  $s = [System.Windows.Forms.Screen]::PrimaryScreen; $b = $s.Bounds; $a = $s.WorkingArea
  $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Kapy Notes.lnk'
  Info "desktop shortcut ($tag): $(Test-Path $lnk)"
  [KScreen]::MoveWindow((Win), 420, 0, ($a.Width - 420), $a.Height, $true) | Out-Null; Start-Sleep 2
  Shot "icon-$tag-desktop"
  $bar = $b.Height - $a.Height; if ($bar -lt 20) { $bar = 48 }
  Crop "icon-$tag-desktop" "icon-$tag-taskbar-left" 0 ($b.Height - $bar) ([int]($b.Width / 2)) $bar 3
  Crop "icon-$tag-desktop" "icon-$tag-taskbar-right" ([int]($b.Width / 2)) ($b.Height - $bar) ([int]($b.Width / 2)) $bar 3
  [KIcon]::Win(); Start-Sleep 4; Shot "icon-$tag-start"
  [System.Windows.Forms.SendKeys]::SendWait('Kapy'); Start-Sleep 6; Shot "icon-$tag-search"
  [System.Windows.Forms.SendKeys]::SendWait('{ESC}'); Start-Sleep 1
  [System.Windows.Forms.SendKeys]::SendWait('{ESC}'); Start-Sleep 1
  [KScreen]::Front((Win)) | Out-Null; Place-Window
}
