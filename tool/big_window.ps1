# The window of process $args[0], 3000 by 2000 (peaks_test.dart). Bigger than
# the screen: Windows only allows that when the window isn't asked (0x0400).
Add-Type @'
using System; using System.Runtime.InteropServices; using System.Text;
public static class Big {
  delegate bool Each(IntPtr w, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(Each e, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w, out uint p);
  [DllImport("user32.dll")] static extern int GetClassName(IntPtr w, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr w, IntPtr a, int x, int y, int cx, int cy, uint f);
  public static int Make(uint pid) {
    int n = 0;
    EnumWindows((w, l) => {
      uint p; GetWindowThreadProcessId(w, out p);
      var s = new StringBuilder(99); GetClassName(w, s, 99);
      if (p == pid && s.ToString() == "FLUTTER_RUNNER_WIN32_WINDOW") { if (SetWindowPos(w, IntPtr.Zero, 0, 0, 3000, 2000, 0x0414)) n++; }
      return true;
    }, IntPtr.Zero);
    return n;
  }
}
'@
"Made big: $([Big]::Make([uint32]$args[0]))."
