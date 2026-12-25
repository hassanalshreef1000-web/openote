; Openote Dev — Windows installer for the patched development build.
;
; **A separate installer from openote.iss, on purpose.** Its own AppId, its own
; folder, its own Start-menu entry. Inno identifies a product by AppId: sharing
; the release one would make installing the dev build replace an Openote
; installation's files and take over its uninstall entry, and uninstalling one
; would remove the other.
;
; **No file associations either.** `.onote` and `.openote` belong to the
; release app, and two installers registering the same ProgIDs is how a
; double-click ends up opening the wrong build.
;
; The notes are not affected by any of this: the app keeps its workspace in
; `%APPDATA%\org.openote\openote-dev\Openote` — `path_provider`'s application
; support folder, keyed on the exe's CompanyName/ProductName, not on where the
; exe lives (see `store/repository.dart`). A copy installed here opens exactly
; the notes the zip already opens.
;
; Built in CI as:
;   iscc /DAppVersion=<x.y.z> /DStageDir=<staged build dir> /O<out dir> openote-dev.iss

#ifndef AppVersion
  #define AppVersion "0.0.0-dev"
#endif
#ifndef StageDir
  #define StageDir "..\..\app\build\windows\x64\runner\Release"
#endif

#define AppName "Openote Dev"
#define AppExe "openote.exe"

[Setup]
; A NEW GUID, never the release one. Never changed once shipped: it is what
; makes an upgrade of the dev build replace the previous dev install, and what
; keeps Add/Remove Programs showing one entry rather than one per install.
AppId={{B7C41E52-9A3D-4E77-8F61-5C0D2A9B7E34}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=Openote
; No VersionInfoVersion: it must be numeric (a.b.c.d) and this build's version
; is "0.0.0-dev", which is the string that is useful in Add/Remove Programs.
; Leaving it out costs nothing; setting it to a string fails the compile.

; Per-user, like the release installer: a student on a university laptop is
; often not an administrator, and this never asks for a password.
; `{autopf}` under `PrivilegesRequired=lowest` is %LOCALAPPDATA%\Programs.
PrivilegesRequired=lowest
DefaultDirName={autopf}\OpenoteDev
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
UninstallDisplayName={#AppName}
UninstallDisplayIcon={app}\{#AppExe}
OutputDir=.
OutputBaseFilename=Openote-Dev-Setup
SetupIconFile=..\..\app\windows\runner\resources\app_icon.ico
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

; Refuse to install over a running copy rather than leaving a half-updated
; directory — the stale-library trap, which this project has already paid for
; once with the Rust core beside the exe.
CloseApplications=yes
CloseApplicationsFilter=*.exe,*.dll
RestartApplications=no
ChangesAssociations=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a &desktop shortcut"; GroupDescription: "Additional shortcuts:"; Flags: unchecked

[Files]
; Everything the workflow built, recursively, by wildcard: Flutter's data/ tree
; and every DLL. The FFI loader looks for onote_core.dll NEXT TO the exe, so the
; flat layout is load-bearing — do not tidy the DLLs into a subfolder.
Source: "{#StageDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{group}\Uninstall {#AppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "Launch {#AppName}"; Flags: nowait postinstall skipifsilent
