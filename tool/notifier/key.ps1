# The notifier's key in Windows' own store, as the app puts it there, for the
# checks (check.ps1, windows-update-check.yml).
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class Sys {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  struct CREDENTIAL {
    public int Flags, Type; public string TargetName, Comment; public long LastWritten;
    public int BlobSize; public IntPtr Blob; public int Persist, AttributeCount;
    public IntPtr Attributes; public string TargetAlias, UserName;
  }
  [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  static extern bool CredWriteW(ref CREDENTIAL c, int flags);
  [DllImport("advapi32.dll", CharSet = CharSet.Unicode)]
  static extern bool CredReadW(string target, int type, int flags, out IntPtr c);
  [DllImport("advapi32.dll")] static extern void CredFree(IntPtr c);
  [DllImport("advapi32.dll", CharSet = CharSet.Unicode)]
  public static extern bool CredDeleteW(string target, int type, int flags);
  public static void Keep(string target, string text) {
    var bytes = Encoding.UTF8.GetBytes(text);
    var blob = Marshal.AllocHGlobal(bytes.Length);
    Marshal.Copy(bytes, 0, blob, bytes.Length);
    var c = new CREDENTIAL { Type = 1, TargetName = target, UserName = "check",
      BlobSize = bytes.Length, Blob = blob, Persist = 2 };
    var ok = CredWriteW(ref c, 0);
    Marshal.FreeHGlobal(blob);
    if (!ok) throw new Exception("CredWrite " + Marshal.GetLastWin32Error());
  }
  public static bool Kept(string target) {
    IntPtr c; var ok = CredReadW(target, 1, 0, out c);
    if (ok) CredFree(c);
    return ok;
  }
  [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(int access, bool inherit, int id);
  [DllImport("kernel32.dll")] static extern IntPtr CreateRemoteThread(IntPtr p, IntPtr a, IntPtr s, IntPtr start, IntPtr arg, int flags, IntPtr id);
  // A thread that starts nowhere: a real crash.
  public static void Crash(int id) { CreateRemoteThread(OpenProcess(0x1F0FFF, false, id), IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, 0, IntPtr.Zero); }
}
'@
