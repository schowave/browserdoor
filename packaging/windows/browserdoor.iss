; The Windows installer (SPEC 10.5), built with Inno Setup 6 by `.mise/tasks/windows-installer`:
; ISCC /DVersion=1.2.3 /DArch=x64 /DExe=<browserdoor.exe> /O<folder> /F<name> browserdoor.iss
; For the current user, without admin rights. Installs over an earlier version without
; uninstalling it first, so the registration and the login item stay.

#if !Defined(Version) || !Defined(Arch) || !Defined(Exe)
  #error Version, Arch and Exe must be set (see .mise/tasks/windows-installer)
#endif

[Setup]
; Never change AppId: updates, the uninstall entry and winget's ProductCode depend on it.
AppId=io.github.schowave.browserdoor
AppName=Browserdoor
AppVersion={#Version}
AppVerName=Browserdoor {#Version}
AppPublisher=schowave
AppPublisherURL=https://schowave.github.io/browserdoor/
AppSupportURL=https://github.com/schowave/browserdoor/issues
AppUpdatesURL=https://github.com/schowave/browserdoor/releases
VersionInfoVersion={#Version}
MinVersion=10.0.22000
PrivilegesRequired=lowest
#if Arch == "arm64"
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
#else
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
#endif
DefaultDirName={localappdata}\Programs\Browserdoor
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
; The code below ends the running Browserdoor itself.
CloseApplications=no
SetupIconFile=..\..\windows\app\icons\icon.ico
UninstallDisplayIcon={app}\browserdoor.exe
UninstallDisplayName=Browserdoor
WizardStyle=modern
Compression=lzma2
SolidCompression=yes

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "de"; MessagesFile: "compiler:Languages\German.isl"

[CustomMessages]
en.StillRunning=Browserdoor is still running. Quit it from its icon in the notification area, then try again.
de.StillRunning=Browserdoor läuft noch. Beende es über sein Symbol im Infobereich und versuche es dann erneut.

[Files]
Source: "{#Exe}"; DestDir: "{app}"; DestName: "browserdoor.exe"; Flags: ignoreversion
Source: "..\..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{userprograms}\Browserdoor"; Filename: "{app}\browserdoor.exe"

[Run]
Filename: "{app}\browserdoor.exe"; Description: "{cm:LaunchProgram,Browserdoor}"; Flags: nowait postinstall skipifsilent
; A silent update (winget) starts Browserdoor again if it was running.
Filename: "{app}\browserdoor.exe"; Parameters: "--background"; Flags: nowait; Check: RestartSilently

[Code]
var
  WasRunning: Boolean;

{ Whether browserdoor.exe can be replaced: Windows refuses to open a running program for writing. }
function IsFree(Exe: String): Boolean;
var
  Stream: TFileStream;
begin
  Result := not FileExists(Exe);
  if not Result then
    try
      Stream := TFileStream.Create(Exe, fmOpenReadWrite or fmShareDenyNone);
      Stream.Free;
      Result := True;
    except
      Result := False;
    end;
end;

{ Runs the installed browserdoor.exe with Argument, which ends the resident instance, and waits
  up to 15 s until its file is free. }
function EndBrowserdoor(Argument: String): Boolean;
var
  Exe: String;
  Code, Tries: Integer;
begin
  Exe := ExpandConstant('{app}\browserdoor.exe');
  if FileExists(Exe) then
    Exec(Exe, Argument, '', SW_HIDE, ewWaitUntilTerminated, Code);
  Tries := 0;
  while not IsFree(Exe) and (Tries < 30) do
  begin
    Sleep(500);
    Tries := Tries + 1;
  end;
  Result := IsFree(Exe);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  WasRunning := not IsFree(ExpandConstant('{app}\browserdoor.exe'));
  if WasRunning and not EndBrowserdoor('--quit') then
    Result := CustomMessage('StillRunning');
end;

function RestartSilently: Boolean;
begin
  Result := WizardSilent and WasRunning;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  { Before the files go: also removes the registration as a browser and the login item. }
  if CurUninstallStep = usUninstall then
    EndBrowserdoor('--unregister');
end;
