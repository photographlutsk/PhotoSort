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
AppPublisher=Володимир Яковлєв (Volodymyr Yakovliev)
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
ukrainian.SecurityGroup=Безпека:
ukrainian.TaskContextMenu=Додати «Відкрити у PhotoSort» у контекстне меню папок
ukrainian.InstallCertShortcut=Встановити локальний сертифікат PhotoSort
ukrainian.ForceUninstallShortcut=Примусове видалення PhotoSort
ukrainian.InstallingCert=Встановлення локального сертифіката довіри...
ukrainian.OpenWithPhotoSort=Відкрити у PhotoSort
ukrainian.ForceUninstallBtn=Примусово видалити PhotoSort
ukrainian.ForceUninstallConfirm=Примусово завершити процеси PhotoSort та повністю видалити програму, ярлики, записи реєстру й локальний сертифікат із цього комп'ютера?
ukrainian.ForceUninstallWorking=Видалення процесів, файлів, ярликів, реєстру та сертифіката PhotoSort...
ukrainian.ForceUninstallDone=Готово! PhotoSort повністю видалено з комп'ютера.
ukrainian.ForceUninstallDoneMsg=PhotoSort повністю видалено! Тепер можете закрити інсталятор або натиснути «Далі» для чистого встановлення.
ukrainian.CleanReinstallCheck=Видалити стару версію перед встановленням (чиста переустановка)
ukrainian.CleanReinstallWorking=Видалення попередньої версії PhotoSort перед встановленням...
english.TaskInstallCert=Install PhotoSort local certificate into Trusted stores (recommended)
english.SecurityGroup=Security:
english.TaskContextMenu=Add "Open in PhotoSort" to folder context menu
english.InstallCertShortcut=Install PhotoSort Local Certificate
english.ForceUninstallShortcut=Force Uninstall PhotoSort
english.InstallingCert=Installing local trust certificate...
english.OpenWithPhotoSort=Open in PhotoSort
english.ForceUninstallBtn=Force Uninstall PhotoSort
english.ForceUninstallConfirm=Force-terminate PhotoSort processes and completely remove the app, shortcuts, registry entries, and local certificate from this computer?
english.ForceUninstallWorking=Removing PhotoSort processes, files, shortcuts, registry entries, and certificate...
english.ForceUninstallDone=Done! PhotoSort has been completely removed from this computer.
english.ForceUninstallDoneMsg=PhotoSort has been completely removed! You may close the installer or click Next for a clean install.
english.CleanReinstallCheck=Uninstall previous PhotoSort version before installing (clean reinstall)
english.CleanReinstallWorking=Uninstalling previous PhotoSort version before installing...

[Tasks]
Name: "installcert"; Description: "{cm:TaskInstallCert}"; GroupDescription: "{cm:SecurityGroup}"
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
Source: "Force-Uninstall-PhotoSort.bat"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\PhotoSort"; Filename: "{app}\PhotoSort.exe"
Name: "{group}\{cm:InstallCertShortcut}"; Filename: "{app}\certs\Install-Certificate.cmd"
Name: "{group}\{cm:ForceUninstallShortcut}"; Filename: "{app}\Force-Uninstall-PhotoSort.bat"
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

[Code]
var
  ForceUninstallBtn: TNewButton;
  ForceUninstallStatusLbl: TNewStaticText;
  CleanReinstallCheck: TNewCheckBox;

function IsExistingInstalled: Boolean;
var
  UninstKey: String;
  WowUninstKey: String;
begin
  UninstKey := 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{8D6B4F43-2C7A-4F8B-9D8A-4D7E2A915F01}_is1';
  WowUninstKey := 'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\{8D6B4F43-2C7A-4F8B-9D8A-4D7E2A915F01}_is1';
  Result :=
    RegKeyExists(HKLM, UninstKey) or
    RegKeyExists(HKLM, WowUninstKey) or
    RegKeyExists(HKCU, UninstKey) or
    DirExists(ExpandConstant('{commonpf64}\PhotoSort')) or
    DirExists(ExpandConstant('{commonpf32}\PhotoSort')) or
    DirExists(ExpandConstant('{localappdata}\Programs\PhotoSort')) or
    DirExists(ExpandConstant('{localappdata}\PhotoSort'));
end;

function HasCmdSwitch(const SwitchName: String): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
  begin
    if CompareText(ParamStr(I), SwitchName) = 0 then
    begin
      Result := True;
      Exit;
    end;
  end;
end;

procedure KillPhotoSortProcesses(IncludeUninstaller: Boolean);
var
  ResultCode: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM "PhotoSort.exe"', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  if IncludeUninstaller then
  begin
    Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM "unins000.exe"', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
    Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM "unins001.exe"', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  end;
  Sleep(350);
end;

procedure RemoveShortcutIfExists(const FilePath: String);
begin
  if FileExists(FilePath) then
    DeleteFile(FilePath);
end;

procedure SafeDelDir(const DirPath: String);
var
  CleanDir: String;
begin
  CleanDir := Trim(DirPath);
  if CleanDir = '' then
    Exit;
  CleanDir := RemoveBackslashUnlessRoot(CleanDir);
  if (Length(CleanDir) <= 3) or (not DirExists(CleanDir)) then
    Exit;
  DelTree(CleanDir, True, True, True);
  if DirExists(CleanDir) then
  begin
    Sleep(250);
    DelTree(CleanDir, True, True, True);
  end;
end;

procedure CollectRegisteredInstallDirs(RootKey: Integer; const SubKey: String);
var
  DirVal: String;
begin
  if RegQueryStringValue(RootKey, SubKey, 'InstallLocation', DirVal) then
    SafeDelDir(DirVal);
  if RegQueryStringValue(RootKey, SubKey, 'Inno Setup: App Path', DirVal) then
    SafeDelDir(DirVal);
end;

procedure RunForceUninstall(SilentMode: Boolean);
var
  ResultCode: Integer;
  OneDriveDir: String;
  UninstKey: String;
  WowUninstKey: String;
  PsCmd: String;
begin
  if (not SilentMode) then
  begin
    if MsgBox(ExpandConstant('{cm:ForceUninstallConfirm}'), mbConfirmation, MB_YESNO) <> IDYES then
      Exit;
  end;

  if ForceUninstallStatusLbl <> nil then
    ForceUninstallStatusLbl.Caption := ExpandConstant('{cm:ForceUninstallWorking}');
  if ForceUninstallBtn <> nil then
    ForceUninstallBtn.Enabled := False;

  KillPhotoSortProcesses(True);

  UninstKey := 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{8D6B4F43-2C7A-4F8B-9D8A-4D7E2A915F01}_is1';
  WowUninstKey := 'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\{8D6B4F43-2C7A-4F8B-9D8A-4D7E2A915F01}_is1';

  CollectRegisteredInstallDirs(HKLM, UninstKey);
  CollectRegisteredInstallDirs(HKLM, WowUninstKey);
  CollectRegisteredInstallDirs(HKCU, UninstKey);

  SafeDelDir(ExpandConstant('{commonpf64}\PhotoSort'));
  SafeDelDir(ExpandConstant('{commonpf32}\PhotoSort'));
  SafeDelDir(ExpandConstant('{localappdata}\Programs\PhotoSort'));
  SafeDelDir(ExpandConstant('{localappdata}\PhotoSort'));
  SafeDelDir(ExpandConstant('{userappdata}\PhotoSort'));

  RemoveShortcutIfExists(ExpandConstant('{userdesktop}\PhotoSort.lnk'));
  RemoveShortcutIfExists(ExpandConstant('{commondesktop}\PhotoSort.lnk'));
  OneDriveDir := GetEnv('OneDrive');
  if OneDriveDir <> '' then
    RemoveShortcutIfExists(OneDriveDir + '\Desktop\PhotoSort.lnk');
  OneDriveDir := GetEnv('OneDriveConsumer');
  if OneDriveDir <> '' then
    RemoveShortcutIfExists(OneDriveDir + '\Desktop\PhotoSort.lnk');
  OneDriveDir := GetEnv('OneDriveCommercial');
  if OneDriveDir <> '' then
    RemoveShortcutIfExists(OneDriveDir + '\Desktop\PhotoSort.lnk');

  SafeDelDir(ExpandConstant('{commonprograms}\PhotoSort'));
  SafeDelDir(ExpandConstant('{userprograms}\PhotoSort'));
  RemoveShortcutIfExists(ExpandConstant('{commonprograms}\PhotoSort.lnk'));
  RemoveShortcutIfExists(ExpandConstant('{userprograms}\PhotoSort.lnk'));

  RegDeleteKeyIncludingSubkeys(HKLM, UninstKey);
  RegDeleteKeyIncludingSubkeys(HKLM, WowUninstKey);
  RegDeleteKeyIncludingSubkeys(HKCU, UninstKey);
  RegDeleteKeyIncludingSubkeys(HKCR, 'Directory\shell\PhotoSort');
  RegDeleteKeyIncludingSubkeys(HKCR, 'Directory\Background\shell\PhotoSort');
  RegDeleteKeyIncludingSubkeys(HKCU, 'Software\Classes\Directory\shell\PhotoSort');
  RegDeleteKeyIncludingSubkeys(HKCU, 'Software\Classes\Directory\Background\shell\PhotoSort');
  RegDeleteKeyIncludingSubkeys(HKCU, 'Software\PhotoSort');
  RegDeleteKeyIncludingSubkeys(HKLM, 'SOFTWARE\PhotoSort');

  PsCmd := '-NoProfile -ExecutionPolicy Bypass -Command "Get-ChildItem Cert:\LocalMachine\Root, Cert:\LocalMachine\TrustedPublisher, Cert:\CurrentUser\Root, Cert:\CurrentUser\TrustedPublisher -ErrorAction SilentlyContinue | Where-Object { $_.Subject -like ''*PhotoSort Local Code Signing*'' } | ForEach-Object { Remove-Item -Path $_.PSPath -Force -ErrorAction SilentlyContinue }"';
  Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'), PsCmd, '', SW_HIDE, ewWaitUntilTerminated, ResultCode);

  if ForceUninstallStatusLbl <> nil then
    ForceUninstallStatusLbl.Caption := ExpandConstant('{cm:ForceUninstallDone}');
  if ForceUninstallBtn <> nil then
    ForceUninstallBtn.Enabled := True;

  if not SilentMode then
    MsgBox(ExpandConstant('{cm:ForceUninstallDoneMsg}'), mbInformation, MB_OK);
end;

procedure DoForceUninstall(Sender: TObject);
begin
  RunForceUninstall(False);
end;

function InitializeSetup: Boolean;
begin
  if HasCmdSwitch('/FORCEUNINSTALL') then
  begin
    RunForceUninstall(WizardSilent);
    Result := False;
    Exit;
  end;
  KillPhotoSortProcesses(False);
  Result := True;
end;

procedure InitializeWizard;
var
  BtnTop: Integer;
  ChkTop: Integer;
begin
  BtnTop := WizardForm.WelcomePage.Height - ScaleY(76);
  ChkTop := BtnTop - ScaleY(36);
  if WizardForm.WelcomeLabel2.Top + WizardForm.WelcomeLabel2.Height > ChkTop - ScaleY(8) then
    WizardForm.WelcomeLabel2.Height := ChkTop - WizardForm.WelcomeLabel2.Top - ScaleY(8);

  CleanReinstallCheck := TNewCheckBox.Create(WizardForm);
  CleanReinstallCheck.Parent := WizardForm.WelcomePage;
  CleanReinstallCheck.Left := WizardForm.WelcomeLabel2.Left;
  CleanReinstallCheck.Top := ChkTop;
  CleanReinstallCheck.Width := WizardForm.WelcomeLabel2.Width;
  CleanReinstallCheck.Height := ScaleY(30);
  CleanReinstallCheck.Caption := ExpandConstant('{cm:CleanReinstallCheck}');
  CleanReinstallCheck.Checked := IsExistingInstalled or HasCmdSwitch('/CLEANREINSTALL');

  ForceUninstallBtn := TNewButton.Create(WizardForm);
  ForceUninstallBtn.Parent := WizardForm.WelcomePage;
  ForceUninstallBtn.Left := WizardForm.WelcomeLabel2.Left;
  ForceUninstallBtn.Top := BtnTop;
  ForceUninstallBtn.Width := ScaleX(235);
  ForceUninstallBtn.Height := ScaleY(28);
  ForceUninstallBtn.Caption := ExpandConstant('{cm:ForceUninstallBtn}');
  ForceUninstallBtn.OnClick := @DoForceUninstall;

  ForceUninstallStatusLbl := TNewStaticText.Create(WizardForm);
  ForceUninstallStatusLbl.Parent := WizardForm.WelcomePage;
  ForceUninstallStatusLbl.Left := ForceUninstallBtn.Left;
  ForceUninstallStatusLbl.Top := ForceUninstallBtn.Top + ForceUninstallBtn.Height + ScaleY(6);
  ForceUninstallStatusLbl.Width := WizardForm.WelcomeLabel2.Width;
  ForceUninstallStatusLbl.Height := ScaleY(34);
  ForceUninstallStatusLbl.WordWrap := True;
  ForceUninstallStatusLbl.Caption := '';
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssInstall then
  begin
    if ((CleanReinstallCheck <> nil) and CleanReinstallCheck.Checked) or HasCmdSwitch('/CLEANREINSTALL') then
    begin
      WizardForm.StatusLabel.Caption := ExpandConstant('{cm:CleanReinstallWorking}');
      RunForceUninstall(True);
      SafeDelDir(ExpandConstant('{app}'));
    end;
  end;
end;

function InitializeUninstall: Boolean;
begin
  KillPhotoSortProcesses(False);
  Result := True;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usPostUninstall then
  begin
    KillPhotoSortProcesses(False);
    SafeDelDir(ExpandConstant('{app}'));
  end;
end;
