#ifndef Payload
  #error Set Payload to the staged payload directory.
#endif
#ifndef Output
  #error Set Output to the output directory.
#endif

[Setup]
AppId=TTT2UE.InputFix.0.11.0
AppName=TTT2UE Input Fix Pack 0.11.0
AppVersion=0.11.0
DefaultDirName={code:DetectInstall}
DisableProgramGroupPage=yes
DisableWelcomePage=no
DisableDirPage=no
UsePreviousAppDir=no
DirExistsWarning=no
Uninstallable=no
CreateUninstallRegKey=no
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.19045
OutputDir={#Output}
OutputBaseFilename=TTT2UE-Input-Fix-Pack-0.11.0
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
LicenseFile={#Payload}\LICENSE

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"

[Files]
Source: "{#Payload}\source.zip"; Flags: dontcopy
Source: "{#Payload}\base-files.txt"; Flags: dontcopy
Source: "{#Payload}\revision.txt"; Flags: dontcopy
Source: "{#Payload}\Install.ps1"; Flags: dontcopy
Source: "{#Payload}\PackLauncher.py"; Flags: dontcopy

[CustomMessages]
english.Operation=Operation
russian.Operation=Действие
english.OperationDetail=Select what to do with the chosen installation.
russian.OperationDetail=Выберите действие для указанной установки.
english.InstallFix=Build and install input fixes
russian.InstallFix=Собрать и установить исправления управления
english.Restore=Restore the original files
russian.Restore=Восстановить исходные файлы
english.Working=Preparing input fixes
russian.Working=Подготовка исправлений управления
english.WorkDetail=Checking the installation and running the local build or rollback. The build may take several minutes.
russian.WorkDetail=Проверяется установка и выполняется локальная сборка или откат. Сборка может занять несколько минут.
english.Failed=The operation failed. See the log for details:
russian.Failed=Не удалось завершить операцию. Подробности в журнале:

[Code]
var
  Operation: TInputOptionWizardPage;
  Progress: TOutputMarqueeProgressWizardPage;

function DetectInstall(Param: String): String;
var
  Recorded: AnsiString;
begin
  Result := ExpandConstant('{autopf}\TTT2 Ultimate');
  if LoadStringFromFile(GetEnv('LOCALAPPDATA') + '\TTT2Ultimate\installed', Recorded) then
    if DirExists(Trim(String(Recorded))) then
      Result := Trim(String(Recorded));
end;

procedure InitializeWizard;
begin
  Operation := CreateInputOptionPage(wpSelectDir, CustomMessage('Operation'), CustomMessage('OperationDetail'), '', True, False);
  Operation.Add(CustomMessage('InstallFix'));
  Operation.Add(CustomMessage('Restore'));
  if ExpandConstant('{param:ROLLBACK|0}') = '1' then Operation.SelectedValueIndex := 1
  else Operation.SelectedValueIndex := 0;
  Progress := CreateOutputMarqueeProgressPage(CustomMessage('Working'), CustomMessage('WorkDetail'));
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Args, LogPath: String;
  ExitCode: Integer;
begin
  Result := '';
  LogPath := GetEnv('LOCALAPPDATA') + '\TTT2Ultimate\input-fix-0.11.0\setup.log';
  ForceDirectories(ExtractFileDir(LogPath));
  ExtractTemporaryFile('Install.ps1');
  ExtractTemporaryFile('PackLauncher.py');
  ExtractTemporaryFile('revision.txt');
  if Operation.SelectedValueIndex = 0 then begin
    ExtractTemporaryFile('source.zip');
    ExtractTemporaryFile('base-files.txt');
  end;
  Args := '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' +
          ExpandConstant('{tmp}\Install.ps1') + '" -Game "' + WizardDirValue +
          '" -Payload "' + ExpandConstant('{tmp}') + '" -LogPath "' + LogPath + '"';
  if Operation.SelectedValueIndex = 1 then Args := Args + ' -Rollback';
  Progress.SetText(CustomMessage('Working'), LogPath);
  Progress.Show;
  try
    if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'), Args, '', SW_HIDE, ewWaitUntilTerminated, ExitCode) or (ExitCode <> 0) then
      Result := CustomMessage('Failed') + #13#10 + LogPath;
  finally
    Progress.Hide;
  end;
end;
