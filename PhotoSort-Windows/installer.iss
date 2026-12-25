#ifndef AppVersion
  #define AppVersion "1.2.0"
#endif
#ifndef Arch
  #define Arch "x64"
#endif
#ifndef DistX64
  #define DistX64 "dist\x64\PhotoSort"
#endif
#ifndef DistArm64
  #define DistArm64 "dist\arm64\PhotoSort"
#endif
#ifndef CertFile
  #define CertFile "certs\PhotoSort-LocalCert.cer"
#endif

[Setup]
AppId={{8D6B4F43-2C7A-4F8B-9D8A-4D7E2A915F01}
AppName=PhotoSort
AppVersion={#AppVersion}
AppVerName=PhotoSort {#AppVersion}
AppPublisher=PhotoSort
DefaultDirName={autopf}\PhotoSort
DefaultGroupName=PhotoSort
DisableProgramGroupPage=yes
PrivilegesRequired=admin
OutputDir=dist\installers
SetupIconFile=assets\PhotoSort.ico
UninstallDisplayIcon={app}\PhotoSort.exe
Compression=lzma2/max
WizardStyle=modern

#if Arch == "universal"
  ArchitecturesAllowed=x64compatible arm64
  ArchitecturesInstallIn64BitMode=x64compatible arm64
  OutputBaseFilename=PhotoSort-{#AppVersion}-Setup-Universal-x64-ARM64
  SolidCompression=no
#elif Arch == "arm64"
  ArchitecturesAllowed=arm64
  ArchitecturesInstallIn64BitMode=arm64
  OutputBaseFilename=PhotoSort-{#AppVersion}-Setup-ARM64
  SolidCompression=yes
#else
  ArchitecturesAllowed=x64compatible
  ArchitecturesInstallIn64BitMode=x64compatible
  OutputBaseFilename=PhotoSort-{#AppVersion}-Setup-x64-Intel-AMD
  SolidCompression=yes
#endif

[Languages]
Name: "ukrainian"; MessagesFile: "compiler:Languages\Ukrainian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
ukrainian.TaskInstallCert=Встановити локальний сертифікат PhotoSort у довірені (рекомендовано)
ukrainian.TaskContextMenu=Додати «Відкрити у PhotoSort» у контекстне меню папок
ukrainian.InstallCertShortcut=Встановити локальний сертифікат PhotoSort
ukrainian.InstallingCert=Встановлення локального сертифіката довіри...
ukrainian.OpenWithPhotoSort=Відкрити у PhotoSort
english.TaskInstallCert=Install PhotoSort local certificate into Trusted stores (recommended)
english.TaskContextMenu=Add "Open in PhotoSort" to folder context menu
english.InstallCertShortcut=Install PhotoSort Local Certificate
english.InstallingCert=Installing local trust certificate...
english.OpenWithPhotoSort=Open in PhotoSort

[Tasks]
Name: "installcert"; Description: "{cm:TaskInstallCert}"; GroupDescription: "Безпека:"
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
Name: "contextmenu"; Description: "{cm:TaskContextMenu}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
#if Arch == "universal"
  Source: "{#DistArm64}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs solidbreak; Check: IsArm64
  Source: "{#DistX64}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs; Check: not IsArm64
#elif Arch == "arm64"
  Source: "{#DistArm64}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
#else
  Source: "{#DistX64}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
#endif
Source: "{#CertFile}"; DestDir: "{app}\certs"; DestName: "PhotoSort-LocalCert.cer"; Flags: ignoreversion
Source: "certs\Install-Certificate.cmd"; DestDir: "{app}\certs"; Flags: ignoreversion
Source: "certs\Uninstall-Certificate.cmd"; DestDir: "{app}\certs"; Flags: ignoreversion

[Icons]
Name: "{group}\PhotoSort"; Filename: "{app}\PhotoSort.exe"
Name: "{group}\{cm:InstallCertShortcut}"; Filename: "{app}\certs\Install-Certificate.cmd"
Name: "{group}\{cm:UninstallProgram,PhotoSort}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\PhotoSort"; Filename: "{app}\PhotoSort.exe"; Tasks: desktopicon

[Registry]
Root: HKCR; Subkey: "Directory\shell\PhotoSort"; ValueType: string; ValueData: "{cm:OpenWithPhotoSort}"; Tasks: contextmenu; Flags: uninsdeletekey
Root: HKCR; Subkey: "Directory\shell\PhotoSort"; ValueType: string; ValueName: "Icon"; ValueData: """{app}\PhotoSort.exe"",0"; Tasks: contextmenu
Root: HKCR; Subkey: "Directory\shell\PhotoSort\command"; ValueType: string; ValueData: """{app}\PhotoSort.exe"" ""%1"""; Tasks: contextmenu
Root: HKCR; Subkey: "Directory\Background\shell\PhotoSort"; ValueType: string; ValueData: "{cm:OpenWithPhotoSort}"; Tasks: contextmenu; Flags: uninsdeletekey
Root: HKCR; Subkey: "Directory\Background\shell\PhotoSort"; ValueType: string; ValueName: "Icon"; ValueData: """{app}\PhotoSort.exe"",0"; Tasks: contextmenu
Root: HKCR; Subkey: "Directory\Background\shell\PhotoSort\command"; ValueType: string; ValueData: """{app}\PhotoSort.exe"" ""%V"""; Tasks: contextmenu

[Run]
Filename: "{sys}\certutil.exe"; Parameters: "-addstore -f Root ""{app}\certs\PhotoSort-LocalCert.cer"""; StatusMsg: "{cm:InstallingCert}"; Flags: runhidden waituntilterminated; Tasks: installcert
Filename: "{sys}\certutil.exe"; Parameters: "-addstore -f TrustedPublisher ""{app}\certs\PhotoSort-LocalCert.cer"""; StatusMsg: "{cm:InstallingCert}"; Flags: runhidden waituntilterminated; Tasks: installcert
Filename: "{app}\PhotoSort.exe"; Description: "{cm:LaunchProgram,PhotoSort}"; Flags: nowait postinstall skipifsilent
