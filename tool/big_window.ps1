# The window of process $args[0], over the whole screen (peaks_test.dart).
Add-Type @'
using System; using System.Runtime.InteropServices; using System.Text;
public static class Big {
  delegate bool Each(IntPtr w, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(Each e, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w, out uint p);
  [DllImport("user32.dll")] static extern int GetClassName(IntPtr w, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr w, int how);
  public static int Make(uint pid) {
    int n = 0;
    EnumWindows((w, l) => {
      uint p; GetWindowThreadProcessId(w, out p);
      var s = new StringBuilder(99); GetClassName(w, s, 99);
      if (p == pid && s.ToString() == "FLUTTER_RUNNER_WIN32_WINDOW") { ShowWindow(w, 3); n++; }
      return true;
    }, IntPtr.Zero);
    return n;
  }
}
'@
"Made big: $([Big]::Make([uint32]$args[0]))."
