# Runs the app built from tool/weight/app.dart and weighs it from outside.
# $exe, how sharp, where to write, its name; $env:SAHUB_* go to the app.
param([string]$Exe, [string]$Sharp = '1', [int]$W = 1920, [int]$H = 1040, [string]$Out, [string]$Name)
$ErrorActionPreference = 'Stop'
Add-Type @'
using System; using System.Collections.Generic; using System.Diagnostics; using System.Runtime.InteropServices; using System.Text;
public static class Scale {
  [StructLayout(LayoutKind.Sequential)] struct MBI { public IntPtr Base, AllocBase; public uint AllocProtect; public uint pad; public IntPtr Size; public uint State, Protect, Type; public uint pad2; }
  [DllImport("kernel32.dll")] static extern IntPtr VirtualQueryEx(IntPtr p, IntPtr a, out MBI m, IntPtr n);
  delegate bool Each(IntPtr w, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(Each e, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w, out uint p);
  [DllImport("user32.dll")] static extern int GetClassName(IntPtr w, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr w, IntPtr a, int x, int y, int cx, int cy, uint f);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr w, IntPtr dc, uint how);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr w, int how);
  [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr w, uint m, IntPtr a, IntPtr b);
  [DllImport("user32.dll")] static extern bool PostMessage(IntPtr w, uint m, IntPtr a, IntPtr b);
  // Windows asks whether it may go (the app then closes for good), then the X.
  public static void Quit(IntPtr w) { SendMessage(w, 0x11, IntPtr.Zero, IntPtr.Zero); PostMessage(w, 0x10, IntPtr.Zero, IntPtr.Zero); }
  public static IntPtr Find(int pid) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((w, l) => { uint p; GetWindowThreadProcessId(w, out p); var s = new StringBuilder(99); GetClassName(w, s, 99);
      if (p == pid && s.ToString() == "FLUTTER_RUNNER_WIN32_WINDOW") { found = w; return false; } return true; }, IntPtr.Zero);
    return found;
  }
  // Read while the app may be writing in it; only whole lines.
  public static string[] Said(string path) {
    using (var f = new System.IO.FileStream(path, System.IO.FileMode.Open, System.IO.FileAccess.Read, System.IO.FileShare.ReadWrite | System.IO.FileShare.Delete))
    using (var r = new System.IO.StreamReader(f)) { var s = r.ReadToEnd(); int end = s.LastIndexOf('\n'); return end < 0 ? new string[0] : s.Substring(0, end).Split('\n'); }
  }
  public static void Big(IntPtr w, int x, int y) { SetWindowPos(w, IntPtr.Zero, 0, 0, x, y, 0x0414); }
  // What its own memory is made of: whole allocations by size.
  public static string Look(Process p) {
    var all = new Dictionary<long, long>(); long a = 0; MBI m; long image = 0, mapped = 0;
    while (VirtualQueryEx(p.Handle, (IntPtr)a, out m, (IntPtr)Marshal.SizeOf(typeof(MBI))) != IntPtr.Zero) {
      long s = (long)m.Size;
      if (m.State == 0x1000) {
        if (m.Type == 0x20000) { long b = (long)m.AllocBase, v; all.TryGetValue(b, out v); all[b] = v + s; }
        else if (m.Type == 0x1000000) image += s; else mapped += s;
      }
      a = (long)m.Base + s; if (s <= 0 || a < 0) break;
    }
    long[] top = { 256L << 10, 600L << 10, 4L << 20, 20L << 20, 30L << 20, long.MaxValue }; long[] sum = new long[6]; int[] n = new int[6];
    foreach (var v in all.Values) for (int i = 0; i < 6; i++) if (v <= top[i]) { sum[i] += v; n[i]++; break; }
    string[] what = { "to 256K", "to 600K", "to 4M", "to 20M", "to 30M", "over 30M" }; var o = new StringBuilder();
    for (int i = 0; i < 6; i++) o.Append(what[i] + ": " + (sum[i] >> 20) + " MB in " + n[i] + "; ");
    return o + "programs " + (image >> 20) + ", mapped " + (mapped >> 20);
  }
}
'@
New-Item -ItemType Directory -Force $Out | Out-Null
$marks = Join-Path $Out "$Name.marks"; Remove-Item $marks -ErrorAction SilentlyContinue
$env:SAHUB_WEIGHT = $marks; $env:SAHUB_SHARP = $Sharp
$began = Get-Date
$app = Start-Process $Exe -PassThru
$null = $app.Handle
Add-Type -AssemblyName System.Drawing
# How it looks, kept beside the figures.
function Picture($what) {
  $p = New-Object System.Drawing.Bitmap $W, $H; $g = [System.Drawing.Graphics]::FromImage($p); $dc = $g.GetHdc()
  $null = [Scale]::PrintWindow($window, $dc, 2); $g.ReleaseHdc($dc); $p.Save((Join-Path $Out "$Name-$what.png")); $g.Dispose(); $p.Dispose()
}
$lines = @("## $Name, $W x $H at ${Sharp}x", '', '| stage | own (private) MB | in RAM MB | highest own MB | processor % of a core | pictures drawn |', '|---|---|---|---|---|---|')
$looks = @()
$stage = 'starting'; $high = 0; $cpu = 0.0; $at = Get-Date; $drawn = 0; $seen = 0; $window = [IntPtr]::Zero; $own = 0; $ram = 0
while (-not $app.HasExited) {
  if ($window -eq [IntPtr]::Zero) { $window = [Scale]::Find($app.Id); if ($window -ne [IntPtr]::Zero) { [Scale]::Big($window, $W, $H) } }
  $app.Refresh(); $own = $app.PrivateMemorySize64 / 1MB; $ram = $app.WorkingSet64 / 1MB; if ($own -gt $high) { $high = $own }
  $said = @(if (Test-Path $marks) { [Scale]::Said($marks) })
  while ($seen -lt $said.Count) {
    $ms, $next, $frames = $said[$seen] -split ';'; $seen++
    $now = Get-Date; $used = $app.TotalProcessorTime.TotalMilliseconds
    $share = ($used - $cpu) / [Math]::Max(1, ($now - $at).TotalMilliseconds) * 100
    $lines += "| $stage | {0:n0} | {1:n0} | {2:n0} | {3:n1} | $([int]$frames - $drawn) |" -f $own, $ram, $high, $share
    if ($stage -match 'rest|after|asleep|minimised|shown|opened') { $looks += "- ${stage}: $([Scale]::Look($app))" }
    if ($next -eq 'first picture') { $lines += "| (first picture $([int]($now - $began).TotalMilliseconds) ms after starting) | | | | | |" }
    if ($next -eq 'minimised') { [Scale]::ShowWindow($window, 6) | Out-Null }
    if ($next -eq 'shown again') { [Scale]::ShowWindow($window, 9) | Out-Null }
    if ($next -in 'resting', '2 dailyReports', '2 tables', '2 inbox', 'end') { $due = $now.AddMilliseconds(900); $of = $next.Replace(' ', '-') }
    $stage = $next; $high = 0; $cpu = $used; $at = $now; $drawn = [int]$frames
  }
  # Once it's drawn, not as it is asked for.
  if ($due -and (Get-Date) -gt $due) { Picture $of; $due = $null }
  if ($stage -eq 'end' -and -not $due) { break }
  if (((Get-Date) - $began).TotalMinutes -gt 8) { $lines += '(stopped: it took too long)'; break }
  Start-Sleep -Milliseconds 50
}
if ($app.HasExited) { $lines += "(it closed by itself: $($app.ExitCode))" } else {
  # The X keeps it by the clock; then "Quit", as the tray's menu does it.
  $null = $app.CloseMainWindow(); Start-Sleep -Seconds 15; $app.Refresh()
  $was = $app.TotalProcessorTime; Start-Sleep -Seconds 15; $app.Refresh()
  $busy = ($app.TotalProcessorTime - $was).TotalMilliseconds / 15000 * 100
  $lines += "| by the clock | {0:n0} | {1:n0} | | {2:n1} | |" -f ($app.PrivateMemorySize64 / 1MB), ($app.WorkingSet64 / 1MB), $busy
  $threads = $app.Threads.Count; $c = Get-Date; [Scale]::Quit($window); $gone = $app.WaitForExit(8000)
  $lines += "", "Threads: $threads. Quitting: $(if ($gone) { [int]((Get-Date) - $c).TotalMilliseconds } else { 'over 8000' }) ms."
  if (-not $gone) { $app.Kill() }
}
$lines + '' + 'What its own memory is made of:' + $looks | Set-Content (Join-Path $Out "$Name.md") -Encoding utf8
Get-Content (Join-Path $Out "$Name.md")
