#ifndef MyAppVersion
  #define MyAppVersion "0.2.2"
#endif

#ifndef ReleaseDir
  #define ReleaseDir "..\build\windows\x64\runner\Release"
#endif

#ifndef OutputDir
  #define OutputDir "..\build\installer"
#endif

[Setup]
; 固定 AppId：后续覆盖升级时自动定位上一次安装目录
AppId={{7E8B2D4A-9C3F-4B61-A5E2-8D4F6C1B9E03}
AppName=Nier
AppVersion={#MyAppVersion}
AppVerName=Nier {#MyAppVersion}
AppPublisher=MT-Y-TM
AppPublisherURL=https://github.com/MT-Y-TM/Nier
AppSupportURL=https://github.com/MT-Y-TM/Nier/issues
AppUpdatesURL=https://github.com/MT-Y-TM/Nier/releases

; 默认安装到当前用户目录，免管理员弹窗，方便静默自动更新
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
DefaultDirName={localappdata}\Programs\Nier
AppendDefaultDirName=no
DisableDirPage=no
UsePreviousAppDir=yes
UsePreviousGroup=yes
DefaultGroupName=Nier
DisableProgramGroupPage=yes

; 图标与输出文件
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\nier.exe
OutputDir={#OutputDir}
OutputBaseFilename=nier-{#MyAppVersion}-windows-x64-setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern

; 允许检测并关闭占用的进程
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "chinesesimplified"; MessagesFile: "Languages\ChineseSimplified.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
; 排除便携版运行产生的用户数据，覆盖升级时完整保留订阅、主题、覆写与外部资源
Source: "{#ReleaseDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs; Excludes: "data\profiles\*,data\core-win\*,data\resources\*,data\shared_preferences.json,data\current_profile,data\overrides\*,data\theme\*,data\theme_backgrounds\*,data\theme_fonts\*,data\user_fonts\*,*.part,*.bak"

[Icons]
Name: "{autoprograms}\Nier"; Filename: "{app}\nier.exe"
Name: "{autodesktop}\Nier"; Filename: "{app}\nier.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\nier.exe"; Description: "{cm:LaunchProgram,Nier}"; Flags: nowait postinstall skipifsilent

[Code]
function EnsureNierSuffix(const Dir: String): String;
var
  Trimmed: String;
begin
  Trimmed := RemoveBackslashUnlessRoot(Trim(Dir));
  if (Trimmed <> '') and (CompareText(ExtractFileName(Trimmed), 'Nier') <> 0) then
    Result := AddBackslash(Trimmed) + 'Nier'
  else
    Result := Trimmed;
end;

procedure OnDirBrowseClick(Sender: TObject);
var
  SelectedDir: String;
begin
  SelectedDir := WizardForm.DirEdit.Text;
  // 保留“新建文件夹”按钮，并在确认后自动补齐 \Nier 子目录
  if BrowseForFolder(SetupMessage(msgSelectDirBrowseLabel), SelectedDir, True) then
    WizardForm.DirEdit.Text := EnsureNierSuffix(SelectedDir);
end;

procedure InitializeWizard();
begin
  WizardForm.DirBrowseButton.OnClick := @OnDirBrowseClick;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  if CurPageID = wpSelectDir then
    WizardForm.DirEdit.Text := EnsureNierSuffix(WizardForm.DirEdit.Text);
  Result := True;
end;

procedure KillRunningProcesses();
var
  ResultCode: Integer;
  AppDir: String;
  PsCmd: String;
begin
  // 仅关闭当前安装目录下的 Nier 与其自身启动的 mihomo 内核进程，
  // 绝不误伤 Clash Party / Clash Verge 等其它软件正在使用的 mihomo.exe。
  AppDir := RemoveBackslashUnlessRoot(ExpandConstant('{app}'));
  PsCmd := '-NoProfile -ExecutionPolicy Bypass -Command "' +
    '$app = ''' + AppDir + '''; ' +
    '$targets = @(($app + ''\nier.exe'').ToLowerInvariant(), ($app + ''\core\mihomo.exe'').ToLowerInvariant()); ' +
    'Get-CimInstance Win32_Process -Filter \"Name=''nier.exe'' OR Name=''mihomo.exe''\" -ErrorAction SilentlyContinue | ' +
    'Where-Object { $_.ExecutablePath -and ($targets -contains $_.ExecutablePath.ToLowerInvariant()) } | ' +
    'ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; ' +
    '$pidFile = Join-Path $app ''data\core-win\mihomo.pid''; ' +
    'if (Test-Path $pidFile) { ' +
      '$p = 0; if ([int]::TryParse((Get-Content $pidFile -Raw).Trim(), [ref]$p) -and $p -gt 0) { ' +
        '$proc = Get-CimInstance Win32_Process -Filter \"ProcessId=$p\" -ErrorAction SilentlyContinue; ' +
        'if ($proc -and $proc.Name -ieq ''mihomo.exe'') { Stop-Process -Id $p -Force -ErrorAction SilentlyContinue } ' +
      '} ' +
    '}"';
  Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'), PsCmd, '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Sleep(400);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  KillRunningProcesses();
  Result := '';
end;

function InitializeUninstall(): Boolean;
var
  ResultCode: Integer;
begin
  KillRunningProcesses();
  // 卸载时顺便清理可能存在的最高权限开机自启计划任务
  Exec(ExpandConstant('{sys}\schtasks.exe'), '/Delete /TN "Nier" /F', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Result := True;
end;
