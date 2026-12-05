; Machine-wide installer for Windows 11. Build with scripts/build-intune.ps1.
#define EnterpriseKey "Software\Clicksmith\Enterprise"
#define EnterpriseAppId "{{C0992B75-C755-4D7B-BFC1-B541F78A14C8}"

[Setup]
AppId={#EnterpriseAppId}
AppName=Clicksmith
AppVersion={#AppVersion}
AppVerName=Clicksmith {#AppVersion} (managed)
AppPublisher=Clicksmith contributors
AppPublisherURL=https://github.com/samuelort/clicksmith
VersionInfoVersion={#NumericVersion}
MinVersion=10.0.22000
DefaultDirName={commonpf64}\Clicksmith
DefaultGroupName=Clicksmith
DisableDirPage=yes
DisableProgramGroupPage=yes
UsePreviousAppDir=no
UsePreviousTasks=no
DisableStartupPrompt=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible or arm64
ArchitecturesInstallIn64BitMode=x64compatible or arm64
OutputDir={#OutputDir}
OutputBaseFilename=Clicksmith-Enterprise
UninstallDisplayName=Clicksmith (managed)
UninstallDisplayIcon={app}\Clicksmith.exe
SetupIconFile=..\assets\clicksmith.ico
Compression=lzma2
SolidCompression=yes
CloseApplications=force
RestartApplications=no
SetupLogging=yes
#ifdef SignRelease
SignTool=Clicksmith
SignedUninstaller=yes
#endif

[Tasks]
Name: "startengine"; Description: "Start Clicksmith Engine at user sign-in"; Flags: unchecked

[Files]
Source: "{#Stage}\win-x64\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion; Check: not IsArm64
Source: "{#Stage}\win-arm64\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion; Check: IsArm64

[Icons]
Name: "{commonprograms}\Clicksmith"; Filename: "{app}\Clicksmith.exe"; WorkingDir: "{app}"
Name: "{commonstartup}\Clicksmith Engine (managed)"; Filename: "{app}\Clicksmith.Engine.exe"; WorkingDir: "{app}"; Tasks: startengine

[InstallDelete]
Type: files; Name: "{commonstartup}\Clicksmith Engine (managed).lnk"; Check: not WizardIsTaskSelected('startengine')

[Registry]
Root: HKLM64; Subkey: "{#EnterpriseKey}"; ValueType: string; ValueName: "InstallLocation"; ValueData: "{app}"; Flags: uninsdeletekey
Root: HKLM64; Subkey: "{#EnterpriseKey}"; ValueType: string; ValueName: "Version"; ValueData: "{#AppVersion}"

[UninstallRun]
Filename: "{app}\Clicksmith.Engine.exe"; Parameters: "--stop-installed-processes"; Flags: runhidden waituntilterminated skipifdoesntexist; RunOnceId: "StopClicksmith"
