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
Name: "{autoprograms}\S&A Hub"; Filename: "{app}\client_tracker.exe"
Name: "{autodesktop}\S&A Hub"; Filename: "{app}\client_tracker.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\client_tracker.exe"; Description: "Open S&A Hub"; Flags: nowait postinstall skipifsilent

; "Start with Windows" (in Settings, Notifications) is written by the app
; itself; uninstalling removes it.
[Registry]
; sahub:// links (a task, student, client or page) open S&A Hub.
Root: HKCU; Subkey: "Software\Classes\sahub"; ValueType: string; ValueName: ""; ValueData: "URL:S&A Hub link"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\sahub"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\sahub\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\client_tracker.exe,0"
Root: HKCU; Subkey: "Software\Classes\sahub\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\client_tracker.exe"" ""%1"""
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "S&A Hub"; Flags: uninsdeletevalue dontcreatekey
