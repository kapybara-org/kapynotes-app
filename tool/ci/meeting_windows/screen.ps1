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

  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hwnd);
  [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
  // Brings a window to the front as a click on it would: Windows lets a
  // process do that just after a key press.
  public static bool BringToFront(IntPtr hwnd) {
    keybd_event(0x12, 0, 0, UIntPtr.Zero);
    keybd_event(0x12, 0, 2, UIntPtr.Zero);
    return SetForegroundWindow(hwnd);
  }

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

// What a screen reader is given: Flutter on Windows answers through MSAA.
public static class KapyAccess {
  public class Node { public string Name; public int Role, Depth, X, Y, W, H; }
  [DllImport("oleacc.dll")] static extern int AccessibleObjectFromWindow(IntPtr hwnd, int id, ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object found);
  [DllImport("oleacc.dll")] static extern int AccessibleChildren(Accessibility.IAccessible parent, int start, int count, [Out] object[] children, out int obtained);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string className, string title);

  public static System.Collections.Generic.List<Node> List(IntPtr top) {
    var list = new System.Collections.Generic.List<Node>();
    IntPtr view = FindWindowEx(top, IntPtr.Zero, "FLUTTERVIEW", null);
    if (view == IntPtr.Zero) view = top;
    var iid = new Guid("618736E0-3C3D-11CF-810C-00AA00389B71");
    object found;
    if (AccessibleObjectFromWindow(view, -4, ref iid, out found) != 0 || found == null) return list;
    Walk((Accessibility.IAccessible)found, 0, list);
    return list;
  }

  static void Walk(Accessibility.IAccessible parent, int depth, System.Collections.Generic.List<Node> list) {
    if (depth > 40 || list.Count > 400) return;
    int count = 0;
    try { count = parent.accChildCount; } catch { }
    if (count <= 0) return;
    var children = new object[count];
    int got;
    if (AccessibleChildren(parent, 0, count, children, out got) != 0) return;
    for (int i = 0; i < got; i++) {
      var child = children[i] as Accessibility.IAccessible;
      var owner = child ?? parent;
      object id = child != null ? (object)0 : children[i];
      var node = new Node { Depth = depth };
      try { node.Name = owner.get_accName(id); } catch { }
      try { node.Role = Convert.ToInt32(owner.get_accRole(id)); } catch { }
      try { owner.accLocation(out node.X, out node.Y, out node.W, out node.H, id); } catch { }
      list.Add(node);
      if (child != null) Walk(child, depth + 1, list);
    }
  }
}
'@ -ReferencedAssemblies System.Drawing, Accessibility
[KapyScreen]::PerMonitorAware()
