# The notifier (windows/notifier), for real, against a made-up online
# database (server.mjs): what it shows, when, and what it costs. Needs
# Windows PowerShell 5.1 (pwsh can't read Windows' list of notifications).
#   powershell -File tool\notifier\check.ps1 <sahub_notifier.exe>
# It takes the notifier's place on this computer: not for one where S&A Hub
# is used.
param([Parameter(Mandatory)] [string] $Exe)
$ErrorActionPreference = 'Stop'
$Exe = (Resolve-Path $Exe).Path
$port = 8787
$at = "http://127.0.0.1:$port"
$key = 'HKCU:\Software\StudiesAndAwards\SAHub\Notifier'
$appId = 'StudiesAndAwards.SAHub'
$target = 'StudiesAndAwards.SAHub.Notifier'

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
[void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]

function Need($what, $ok) {
  if ($ok) { Write-Host "ok: $what" } else { throw "FAILED: $what" }
}
function Until($seconds, [scriptblock] $test) {
  $end = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $end) {
    if (& $test) { return $true }
    Start-Sleep -Milliseconds 200
  }
  return $false
}
function Tell($what) {
  [void](Invoke-RestMethod "$at/set" -Method Post -ContentType 'application/json' -Body (ConvertTo-Json $what -Depth 5 -Compress))
}
function Seen { Invoke-RestMethod "$at/seen" }
function Asked { @((Seen).asked).Count }
function Status { (Get-ItemProperty $key -ErrorAction SilentlyContinue).Status }
function Last { (Get-ItemProperty $key -ErrorAction SilentlyContinue).Last }
function Running { @(Get-Process sahub_notifier -ErrorAction SilentlyContinue) }
function Toasts { @([Windows.UI.Notifications.ToastNotificationManager]::History.GetHistory($appId)) }
function Tags { (@(Toasts | ForEach-Object { $_.Tag }) | Sort-Object) -join ',' }
function Keep($mine, $sound = 'system') {
  [Sys]::Keep($target, (ConvertTo-Json @{ url = $at; apikey = 'public'; key = $mine; sound = $sound } -Compress))
}
function Event-On($name) { [void][Threading.EventWaitHandle]::OpenExisting("Local\$appId.Notifier.$name").Set() }
function Cost($p) {
  $p.Refresh()
  '{0:n1} MB of its own, {1:n1} MB in use, {2} handles, {3} threads' -f ($p.PrivateMemorySize64 / 1MB), ($p.WorkingSet64 / 1MB), $p.HandleCount, $p.Threads.Count
}

$notes = @()
function Add-Note([int[]] $ids) {
  foreach ($id in $ids) { $script:notes += @{ id = $id; title = "Tasks: Jem <b> & 'co' $id"; body = 'Visa file' } }
  Tell @{ notes = @($script:notes) }
}

$app = $null
$server = Start-Process node -ArgumentList "`"$PSScriptRoot\server.mjs`" $port" -PassThru -WindowStyle Hidden
try {
  Need 'the made-up database answers' (Until 20 { try { Seen; $true } catch { $false } })
  Remove-Item $key -Recurse -ErrorAction SilentlyContinue
  Add-Note 1, 2

  # Nobody signed in: nothing to do, so it isn't there.
  $p = Start-Process $Exe -PassThru
  Need 'without a key it ends' ($p.WaitForExit(8000))
  [Sys]::Keep($target, 'not { json')
  $p = Start-Process $Exe -PassThru
  Need 'nor does a damaged one trouble it' ($p.WaitForExit(8000) -and $p.ExitCode -eq 0)

  # The app is open: that one says what is new.
  Keep 'key-1'
  $app = New-Object Threading.Mutex($true, "Local\$appId")
  $all = 1..5 | ForEach-Object { Start-Process $Exe -PassThru }
  Need 'started five times, it runs once' (Until 15 { (Running).Count -eq 1 })
  Need 'it stands by while the app is open' (Until 8 { (Status) -eq 'app' })
  Tell @{ ring = 3 }
  Start-Sleep 3
  Need 'and asks nothing' ((Asked) -eq 0 -and (Seen).bells -eq 0)
  Write-Host "   standing by: $(Cost (Running)[0])"

  # The app closes.
  $app.ReleaseMutex(); $app.Dispose(); $app = $null
  Need 'it takes over when the app closes' (Until 20 { (Status) -eq 'live' })
  Need 'what was there before isn''t shown' ((Tags) -eq '' -and (Last) -eq 2)
  Need 'it gives its own key' (@((Seen).asked)[0].p_key -eq 'key-1')

  Add-Note 3
  $clock = [Diagnostics.Stopwatch]::StartNew()
  Tell @{ ring = 1 }
  Need 'a new one is shown' (Until 10 { (Tags) -eq 'n3' })
  Write-Host ('   after {0:n1} seconds' -f $clock.Elapsed.TotalSeconds)
  $xml = (Toasts)[0].Content.GetXml()
  Need 'with its words' ($xml -match 'Jem &lt;b&gt; &amp; .co. 3' -and $xml -match 'Visa file')
  Need 'and a click opens it in the app' ($xml -match 'launch="sahub://notification/3"' -and $xml -match 'activationType="protocol"')

  Tell @{ clear = $true; ring = 12 }
  Start-Sleep 4
  Need 'rung twelve times over: asked a few times, shown once' ((Asked) -ge 1 -and (Asked) -le 4 -and (Tags) -eq 'n3')
  Tell @{ clear = $true; typing = 10 }
  Start-Sleep 3
  Need 'someone writing wakes nothing' ((Asked) -eq 0)

  # A to-do with a time.
  Tell @{ next_todo = 4; ring = 1; clear = $true }
  Start-Sleep 2
  Tell @{ next_todo = $null; clear = $true }
  Need 'it asks again when the next to-do is due' (Until 8 { (Asked) -ge 1 })

  # No internet, or the online database is out.
  Tell @{ down = $true; clear = $true }
  Need 'it notices it is offline' (Until 130 { Tell @{ ring = 1 }; (Seen).tries -ge 1 })
  $from = (Seen).tries
  Start-Sleep 45
  $tried = (Seen).tries - $from
  Write-Host "   tried $tried times in 45 seconds"
  Need 'it doesn''t hammer' ($tried -ge 1 -and $tried -le 12)
  Add-Note 4, 5, 6, 7, 8
  Tell @{ down = $false }
  Need 'back: what came meanwhile, as one' (Until 90 { (Tags) -eq 'many,n3' })
  Need 'and it listens again' (Until 90 { (Status) -eq 'live' -and (Seen).bells -eq 1 })

  # Only the live connection doesn't get through: it asks by itself.
  Tell @{ live = $false }
  Need 'it goes on without the live connection' (Until 20 { (Status) -eq 'waiting' })
  Tell @{ live = $true }
  Need 'until that is back' (Until 120 { (Seen).bells -eq 1 })

  # Settings changed in the app: a new key.
  Keep 'key-2' 'off'
  Tell @{ clear = $true }
  Event-On 'Look'
  Need 'a changed account is used at once' (Until 10 { @((Seen).asked | Where-Object { $_.p_key -eq 'key-2' }).Count -ge 1 })

  # Killed: what came meanwhile is shown once it runs again.
  Stop-Process (Running) -Force
  Add-Note 9
  Start-Sleep 1
  [void](Start-Process $Exe)
  Need 'killed and started again: nothing missed' (Until 15 { (Tags) -eq 'many,n3,n9' })
  Need 'live again' (Until 15 { (Status) -eq 'live' })

  # What it costs, a minute of doing nothing and after a busy spell.
  $it = (Running)[0]
  Start-Sleep 5
  $it.Refresh(); $cpu = $it.TotalProcessorTime.TotalMilliseconds; $handles = $it.HandleCount
  Start-Sleep 60
  $it.Refresh()
  Write-Host ('   waiting: {0}, {1:n0} ms of processor in a minute' -f (Cost $it), ($it.TotalProcessorTime.TotalMilliseconds - $cpu))
  Need 'under 15 MB of its own' ($it.PrivateMemorySize64 -lt 15MB)
  Need 'next to no processor' (($it.TotalProcessorTime.TotalMilliseconds - $cpu) -lt 200)
  1..25 | ForEach-Object { Tell @{ ring = 1 }; Start-Sleep -Milliseconds 1100 }
  Start-Sleep 2
  Write-Host "   after asking 25 times: $(Cost $it)"
  Need 'it doesn''t grow' ($it.HandleCount -lt $handles + 60 -and $it.PrivateMemorySize64 -lt 18MB)

  # A real crash.
  $was = $it.Id
  [Sys]::Crash($was)
  Need 'crashed, it starts itself again' (Until 20 { $r = Running; $r.Count -eq 1 -and $r[0].Id -ne $was })
  Need 'and carries on' (Until 20 { (Status) -eq 'live' })
  Add-Note 10
  Tell @{ ring = 1 }
  Need 'without repeating anything' (Until 10 { (Tags) -eq 'many,n10,n3,n9' })

  # Notifications are off in Windows: nothing breaks.
  $own = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\$appId"
  [void](New-Item $own -Force)
  Set-ItemProperty $own Enabled 0 -Type DWord
  Add-Note 11
  Tell @{ ring = 1 }
  Need 'switched off in Windows, it keeps its place' (Until 10 { (Last) -eq 11 })
  Need 'and keeps running' ((Running).Count -eq 1)
  # (As Windows' own settings do it.)
  Set-ItemProperty $own Enabled 1 -Type DWord
  Need 'switched on again, a new one is shown' (Until 30 {
    $script:next = 1 + [Math]::Max(11, [int]$script:next)
    Add-Note $script:next
    Tell @{ ring = 1 }
    Until 5 { (Tags) -match "n$($script:next)" }
  })

  # The app opens again: one of them, not both.
  $app = New-Object Threading.Mutex($true, "Local\$appId")
  Event-On 'Look'
  Need 'the app opens: it stands by' (Until 8 { (Status) -eq 'app' -and (Seen).bells -eq 0 })
  $app.ReleaseMutex(); $app.Dispose(); $app = $null
  Need 'and back' (Until 20 { (Status) -eq 'live' })

  # The sign-in ran out, or was ended from another device.
  Tell @{ ok = $false; ring = 1 }
  Need 'the sign-in ended: it says so and ends' (Until 15 { (Running).Count -eq 0 })
  Need 'once, and the old ones are gone' (Until 5 { (Tags) -eq 'signed-out' })
  Need 'its key is forgotten' (-not [Sys]::Kept($target))
  Need 'the app can tell' ((Status) -eq 'signed_out')

  # Uninstalling.
  Tell @{ ok = $true }
  Keep 'key-3'
  [void](Start-Process $Exe)
  Need 'it runs with a new sign-in' (Until 15 { (Status) -eq 'live' })
  $p = Start-Process $Exe -ArgumentList '--stop' -PassThru -Wait
  Need 'the installer can stop it' ((Running).Count -eq 0)
  [void](Start-Process $Exe)
  Need 'and it starts again' (Until 15 { (Running).Count -eq 1 })
  $p = Start-Process $Exe -ArgumentList '--remove' -PassThru -Wait
  Need 'removed, nothing of it stays' ((Running).Count -eq 0 -and -not [Sys]::Kept($target) -and -not (Test-Path $key))
  Write-Host ('All good. The program is {0:n0} KB.' -f ((Get-Item $Exe).Length / 1KB))
} catch {
  Write-Host "$_"
  Write-Host "status: $(Status), last: $(Last), shown: $(Tags), running: $((Running).Count)"
  try { Seen | ConvertTo-Json -Depth 5 | Write-Host } catch { }
  exit 1
} finally {
  if ($app) { $app.Dispose() }
  Stop-Process -Name sahub_notifier -Force -ErrorAction SilentlyContinue
  Stop-Process $server -Force -ErrorAction SilentlyContinue
  [void][Sys]::CredDeleteW($target, 1, 0)
}
