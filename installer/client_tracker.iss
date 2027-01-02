; Windows installer for S&A Hub (Inno Setup 6), built by CI:
;   ISCC.exe /DAppVersion=1.1.0 installer\client_tracker.iss
; Installs for the current user (no admin rights needed), with Start menu
; and optional desktop shortcuts and an uninstaller. Running a newer
; installer upgrades in place. The app's data lives in the user's application data
; folder, not here, so upgrading or uninstalling never touches it.

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif

[Setup]
; Fixed id: every version of the installer upgrades the same app.
AppId={{5B7E2C64-8F3A-4C2D-9E1B-6A4D0C3F7A21}
AppName=S&A Hub
AppVersion={#AppVersion}
AppVerName=S&A Hub {#AppVersion}
AppPublisher=Studies and Awards Limited
; An existing install keeps its folder (same AppId), so upgrades land in place.
DefaultDirName={autopf}\SA Hub
DefaultGroupName=S&A Hub
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=Output
OutputBaseFilename=SAHubSetup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\client_tracker.exe
UninstallDisplayName=S&A Hub
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
; Close a running copy before replacing its files, and reopen it after.
CloseApplications=yes
RestartApplications=no
#ifdef Sign
; Signed by CI with the company's code-signing certificate ("sahub" is
; the sign tool defined on the ISCC command line): the installer and the
; uninstaller both carry the publisher's name.
SignTool=sahub
SignedUninstaller=yes
#endif

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts:"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

; Clear the application DLLs so retired plugin binaries do not survive upgrades.
; The app used to be called Client Tracker: remove its old shortcuts.
[InstallDelete]
Type: files; Name: "{app}\flutter_windows.dll"
Type: files; Name: "{app}\desktop_drop_plugin.dll"
Type: files; Name: "{app}\pasteboard_plugin.dll"
Type: files; Name: "{app}\sqlite3_flutter_libs_plugin.dll"
Type: files; Name: "{app}\sqlite3.dll"
Type: files; Name: "{app}\flutter_secure_storage_windows_plugin.dll"
Type: files; Name: "{autoprograms}\Client Tracker.lnk"
Type: files; Name: "{autodesktop}\Client Tracker.lnk"

[Icons]
; The comment is what Windows shows when the mouse rests on the shortcut;
; without one it shows where the program is, under its old name.
Name: "{autoprograms}\S&A Hub"; Filename: "{app}\client_tracker.exe"; Comment: "S&A Hub, by Studies and Awards"
Name: "{autodesktop}\S&A Hub"; Filename: "{app}\client_tracker.exe"; Comment: "S&A Hub, by Studies and Awards"; Tasks: desktopicon

[Run]
Filename: "{app}\client_tracker.exe"; Description: "Open S&A Hub"; Flags: nowait postinstall skipifsilent
; Updating itself ("Restart" in the app): the new version opens.
Filename: "{app}\client_tracker.exe"; Flags: nowait; Check: ByTheApp

; "Start with Windows" (in Settings, Notifications) is written by the app
; itself; uninstalling removes it.
[Registry]
; sahub:// links (a task, student, client or page) open S&A Hub.
Root: HKCU; Subkey: "Software\Classes\sahub"; ValueType: string; ValueName: ""; ValueData: "URL:S&A Hub link"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\sahub"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\sahub\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\client_tracker.exe,0"
Root: HKCU; Subkey: "Software\Classes\sahub\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\client_tracker.exe"" ""%1"""
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "S&A Hub"; Flags: uninsdeletevalue dontcreatekey

[UninstallRun]
; The notifier (docs/windows-agent.md): stopped, and its key forgotten.
Filename: "{app}\sahub_notifier.exe"; Parameters: "--remove"; RunOnceId: "Notifier"; Flags: runhidden skipifdoesntexist

; The app updating itself (lib/services/update_installer_io.dart) runs this
; without windows, and with /SAHUBUPDATE=<file>:
;   1. The file is written: the installer is running, so the app closes.
;   2. Nothing is replaced until the app has closed. If it doesn't within a
;      minute (it changed its mind, say) the installer stops, having changed
;      nothing: an app in use is never closed from here.
;   3. The app is opened again whatever happened, so a failure never leaves
;      someone without it. It says so and offers to try again.
[Code]
const
  RunningApp = 'Local\StudiesAndAwards.SAHub'; // windows/runner/main.cpp
  RunningNotifier = 'Local\StudiesAndAwards.SAHub.Notifier'; // windows/notifier/shared.h
  Installed = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{5B7E2C64-8F3A-4C2D-9E1B-6A4D0C3F7A21}_is1';

var
  Finished: Boolean;
  NotifierRan: Boolean;

function StartedFile: String;
begin
  Result := ExpandConstant('{param:SAHUBUPDATE|}');
end;

function ByTheApp: Boolean;
begin
  Result := StartedFile <> '';
end;

function InitializeSetup: Boolean;
begin
  Result := True;
  if ByTheApp then
    Result := SaveStringToFile(StartedFile, 'started', False);
end;

// The notifier runs by itself, also with the app closed, so its file is in
// use. The app starts it again; if it ran here, so does this installer.
procedure StopNotifier;
var
  Folder: String;
  Code: Integer;
begin
  NotifierRan := CheckForMutexes(RunningNotifier);
  if NotifierRan and
     RegQueryStringValue(HKCU, Installed, 'InstallLocation', Folder) then
    Exec(AddBackslash(Folder) + 'sahub_notifier.exe', '--stop', Folder, SW_HIDE, ewWaitUntilTerminated, Code);
end;

procedure StartNotifier(Folder: String);
var
  Code: Integer;
begin
  if NotifierRan then
    Exec(AddBackslash(Folder) + 'sahub_notifier.exe', '', Folder, SW_HIDE, ewNoWait, Code);
  NotifierRan := False;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Waited: Integer;
begin
  Result := '';
  if not ByTheApp then
  begin
    StopNotifier;
    Exit;
  end;
  Waited := 0;
  while CheckForMutexes(RunningApp) and (Waited < 60000) do
  begin
    Sleep(100);
    Waited := Waited + 100;
  end;
  if CheckForMutexes(RunningApp) then
    Result := 'S&A Hub is still open.'
  else
  begin
    StopNotifier;
    // Its files are let go a moment after the app itself.
    Sleep(500);
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
    StartNotifier(ExpandConstant('{app}'));
  if CurStep = ssDone then
    Finished := True;
end;

procedure DeinitializeSetup;
var
  Folder: String;
  Code: Integer;
begin
  // (Given up on after all: the notifier goes on with the files it had.)
  if NotifierRan and RegQueryStringValue(HKCU, Installed, 'InstallLocation', Folder) then
    StartNotifier(Folder);
  if Finished or not ByTheApp or CheckForMutexes(RunningApp) then
    Exit;
  if RegQueryStringValue(HKCU, Installed, 'InstallLocation', Folder) then
    Exec(AddBackslash(Folder) + 'client_tracker.exe', '', Folder, SW_SHOWNORMAL, ewNoWait, Code);
end;
