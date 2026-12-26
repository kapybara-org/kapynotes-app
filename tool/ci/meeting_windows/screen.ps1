# Screenshots and window lookups for the Windows meeting checks (KAP-1009).
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;

public static class KapyScreen {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);
  [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr value);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc proc, IntPtr lParam);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd, StringBuilder name, int max);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hwnd, StringBuilder name, int max);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
  [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr hwnd, int attribute, out int value, int size);

  public static void PerMonitorAware() { SetProcessDpiAwarenessContext(new IntPtr(-4)); }

  public static IntPtr Find(string className) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((hwnd, l) => {
      var name = new StringBuilder(64);
      GetClassName(hwnd, name, name.Capacity);
      if (name.ToString() != className) return true;
      found = hwnd;
      return false;
    }, IntPtr.Zero);
    return found;
  }

  public static string Describe(IntPtr hwnd) {
    if (hwnd == IntPtr.Zero) return "none";
    var name = new StringBuilder(64);
    GetClassName(hwnd, name, name.Capacity);
    var title = new StringBuilder(128);
    GetWindowText(hwnd, title, title.Capacity);
    RECT r; GetWindowRect(hwnd, out r);
    int cloaked; DwmGetWindowAttribute(hwnd, 14, out cloaked, 4);
    return name + " \"" + title + "\" visible=" + IsWindowVisible(hwnd) + " cloaked=" + cloaked +
      " at " + r.Left + "," + r.Top + " " + (r.Right - r.Left) + "x" + (r.Bottom - r.Top);
  }

  public static void Shot(string path) {
    int w = GetSystemMetrics(78), h = GetSystemMetrics(79);
    int x = GetSystemMetrics(76), y = GetSystemMetrics(77);
    using (var bitmap = new Bitmap(w, h))
    using (var g = Graphics.FromImage(bitmap)) {
      g.CopyFromScreen(x, y, 0, 0, new Size(w, h));
      bitmap.Save(path, System.Drawing.Imaging.ImageFormat.Png);
    }
  }
}
'@ -ReferencedAssemblies System.Drawing
[KapyScreen]::PerMonitorAware()
