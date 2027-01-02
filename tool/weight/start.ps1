# Starts and quits the app built from tool/weight/start.dart, again and
# again, and times it from outside. For a computer made for it (it empties
# Windows' file cache and uses the app's own data folder): perf.yml, 'start'.
param([string]$Exe, [string]$Out, [string]$Name)
$ErrorActionPreference = 'Stop'
Add-Type @'
using System; using System.Diagnostics; using System.Runtime.InteropServices; using System.Text;
public static class Starting {
  delegate bool Each(IntPtr w, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(Each e, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w, out uint p);
  [DllImport("user32.dll")] static extern int GetClassName(IntPtr w, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr w);
  [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr w, uint m, IntPtr a, IntPtr b);
  [DllImport("user32.dll")] static extern bool PostMessage(IntPtr w, uint m, IntPtr a, IntPtr b);
  [DllImport("ntdll.dll")] static extern int NtSetSystemInformation(int what, ref int value, int size);
  [DllImport("advapi32.dll")] static extern bool OpenProcessToken(IntPtr p, uint how, out IntPtr t);
  [DllImport("advapi32.dll", CharSet = CharSet.Unicode)] static extern bool LookupPrivilegeValue(string s, string n, out long id);
  [StructLayout(LayoutKind.Sequential, Pack = 4)] struct Priv { public int Count; public long Id; public int On; }
  [DllImport("advapi32.dll")] static extern bool AdjustTokenPrivileges(IntPtr t, bool off, ref Priv p, int n, IntPtr a, IntPtr b);
  // Windows forgets the files it has read: as after turning the computer on.
  public static int ForgetFiles() {
    IntPtr t; OpenProcessToken(Process.GetCurrentProcess().Handle, 0x28, out t);
    var p = new Priv { Count = 1, On = 2 }; LookupPrivilegeValue(null, "SeProfileSingleProcessPrivilege", out p.Id);
    AdjustTokenPrivileges(t, false, ref p, 0, IntPtr.Zero, IntPtr.Zero);
    int empty = 2, purge = 4; NtSetSystemInformation(80, ref empty, 4); return NtSetSystemInformation(80, ref purge, 4);
  }
  // 1: something of the app shows (the logo). 2: its window does.
  public static int Shows(int pid, out IntPtr window) {
    int seen = 0; IntPtr found = IntPtr.Zero;
    EnumWindows((w, l) => { uint p; GetWindowThreadProcessId(w, out p); if (p != pid) return true;
      var s = new StringBuilder(99); GetClassName(w, s, 99); bool main = s.ToString() == "FLUTTER_RUNNER_WIN32_WINDOW";
      if (main) found = w; if (IsWindowVisible(w)) seen = Math.Max(seen, main ? 2 : 1); return true; }, IntPtr.Zero);
    window = found; return seen;
  }
  public static void Quit(IntPtr w) { SendMessage(w, 0x11, IntPtr.Zero, IntPtr.Zero); PostMessage(w, 0x10, IntPtr.Zero, IntPtr.Zero); }
  public static string Said(string path) {
    using (var f = new System.IO.FileStream(path, System.IO.FileMode.Open, System.IO.FileAccess.Read, System.IO.FileShare.ReadWrite | System.IO.FileShare.Delete))
    using (var r = new System.IO.StreamReader(f)) { var s = r.ReadToEnd(); return s.Substring(0, s.LastIndexOf('\n') + 1); }
  }
}
'@
New-Item -ItemType Directory -Force $Out | Out-Null
$marks = Join-Path (Resolve-Path $Out) "$Name.marks"
$env:SAHUB_WEIGHT = $marks
$data = Join-Path $env:LOCALAPPDATA 'Studies and Awards\ClientTracker'
function Clock { [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() }

if (-not (Test-Path (Join-Path $data 'client_tracker.db'))) {
  Remove-Item $marks -ErrorAction SilentlyContinue
  $env:SAHUB_SEED = '1'; $p = Start-Process $Exe -PassThru; $null = $p.Handle
  if (-not $p.WaitForExit(240000)) { $p.Kill(); throw 'Making the data took too long' }
  Remove-Item env:SAHUB_SEED
  Get-Content $marks
  if ($p.ExitCode -ne 0) { throw "Making the data failed ($($p.ExitCode))" }
}

# One start. $quitAt: ms after Home shows; 0 is once it has said everything.
function Once([string]$how, [int]$quitAt) {
  Remove-Item $marks -ErrorAction SilentlyContinue
  if ($how -match 'day') { Get-ChildItem $data -Directory -Filter '*backup*' | Remove-Item -Recurse -Force }
  if ($how -match 'cold') { $forgot = [Starting]::ForgetFiles(); if ($forgot -ne 0) { Write-Host "(files not forgotten: $forgot)" } }
  Start-Sleep -Seconds 2
  $r = [ordered]@{ how = $how }; $window = [IntPtr]::Zero
  $began = Clock; $app = Start-Process $Exe -PassThru; $null = $app.Handle
  while ($true) {
    if ($app.HasExited) { $r.note = "closed by itself ($($app.ExitCode))"; return [pscustomobject]$r }
    $now = Clock
    if (-not $r.window) {
      $shows = [Starting]::Shows($app.Id, [ref]$window)
      if ($shows -ge 1 -and -not $r.logo) { $r.logo = $now - $began }
      if ($shows -eq 2) { $r.window = $now - $began }
    }
    $said = if (Test-Path $marks) { [Starting]::Said($marks) } else { '' }
    if ($r.window -and $said -match '(?m)^(\d+);home$') {
      if ($quitAt -gt 0 -and $now - [long]$Matches[1] -ge $quitAt) { break }
      if ($said -match ';done') { break }
    }
    if ($now - $began -gt 60000) { $r.note = 'took too long'; $app.Kill(); return [pscustomobject]$r }
    Start-Sleep -Milliseconds 5
  }
  foreach ($line in $said -split "`n") {
    $at, $what, $rest = $line -split ';', 3
    if ($what -in 'dart', 'first picture', 'home') { $r[$what] = [long]$at - $began }
    if ($what -eq 'pauses') { $r.longest, $r.held, $r.settled = $rest -split ';' }
    if ($what -eq 'steps') { $r.steps = "$($r.steps) $rest" }
  }
  $app.Refresh(); $r.cpu = [int]$app.TotalProcessorTime.TotalMilliseconds; $r.MB = [int]($app.PrivateMemorySize64 / 1MB)
  $c = Clock; [Starting]::Quit($window)
  while (-not $app.HasExited -and (Clock) - $c -lt 20000) {
    if (-not $r.gone) { $none = [IntPtr]::Zero; if ([Starting]::Shows($app.Id, [ref]$none) -eq 0) { $r.gone = (Clock) - $c } }
    Start-Sleep -Milliseconds 2
  }
  $r.ended = (Clock) - $c
  if (-not $app.HasExited) { $r.note = 'did not end'; $app.Kill() }
  if (-not $r.gone) { $r.gone = $r.ended }
  $wal = Join-Path $data 'client_tracker.db-wal'
  $r.journal = if (Test-Path $wal) { [int]((Get-Item $wal).Length / 1KB) } else { 0 }
  $r.left = @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $($app.Id)").Count
  Get-ChildItem $data -Filter '*.tmp' -ErrorAction SilentlyContinue | ForEach-Object { $r.note = "$($r.note) left $($_.Name)" }
  [pscustomobject]$r
}
$all = @()
$null = Once 'practice' 0
foreach ($n in 1..3) { $all += Once 'cold, first of the day' 0 }
foreach ($n in 1..4) { $all += Once 'warm' 0 }
foreach ($n in 1..3) { $all += Once 'warm, first of the day, quit at once' 60 }
foreach ($n in 1..2) { $all += Once 'warm, first of the day, quit after 1 s' 1000 }
# (The backups begin 4 s after Home shows.)
foreach ($n in 1..2) { $all += Once 'warm, first of the day, quit during the backups' 4150 }
$what = 'logo', 'dart', 'first picture', 'home', 'window', 'settled', 'longest', 'held', 'cpu', 'MB', 'gone', 'ended', 'journal', 'left'
$lines = @("## $Name", '', 'In ms after starting; settled, longest and held: the pauses over 50 ms in the ten seconds after Home shows. gone, ended: after asking it to quit. journal: KB left in the database journal. left: programs it left running.', '', "| start | $($what -join ' | ') | |", "|---|$('---|' * $what.Count)---|")
foreach ($r in $all) { $lines += "| $($r.how) | $(($what | ForEach-Object { $r.$_ }) -join ' | ') | $($r.note) |" }
$lines += '', 'Steps of each:', ''
$lines += $all | Where-Object { $_.steps } | ForEach-Object { "- $($_.how): $($_.steps)" }
$lines | Set-Content (Join-Path $Out "$Name.md") -Encoding utf8
$lines
