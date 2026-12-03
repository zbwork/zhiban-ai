; F18 桌面更新 · ReadyAgent Windows 安装器（Inno Setup）。
;
; 用法（在 Windows 上，已装 Inno Setup 6）：
;   iscc /DMyAppVersion=1.0.0 installer.iss
;   产出：Output\ReadyAgent_1.0.0_windows_x64.exe
;
; 该安装器由 WinSparkle 在检测到更新后下载并运行，完成自动更新。
; 默认从 ..\..\build\windows\x64\runner\Release 取 flutter build windows --release 的产物。
; 可用 /DMySourceDir=<目录> 覆盖产物路径。
;
; 版本号默认自动从已构建的 ReadyAgent.exe 读取（含构建号，如 1.0.0.10008），GUI 点 Compile
; 也能拿到真实版本；如需自定义版本字符串：iscc /DMyAppVersion=1.0.1 installer.iss

#ifndef MySourceDir
  #define MySourceDir AddBackslash(ExtractFileDir(ExtractFileDir(RemoveBackslash(SourcePath)))) + "build\windows\x64\runner\Release"
#endif

#if !FileExists(MySourceDir + "\readyagent-local-bridge.exe")
  #error 缺少 readyagent-local-bridge.exe，请先运行 flutter build windows --release（Go 需加入 PATH）
#endif

#if !FileExists(MySourceDir + "\WinSparkle.dll")
  #error 缺少 WinSparkle.dll，请配置 Windows 更新 SDK 后重新运行 flutter build windows --release
#endif

#if !FileExists(MySourceDir + "\msvcp140.dll") || !FileExists(MySourceDir + "\vcruntime140.dll") || !FileExists(MySourceDir + "\vcruntime140_1.dll")
  #error 缺少 Release VC++ 运行库，请重新运行 flutter build windows --release；运行库必须随应用分发
#endif

#define HelperDir "community-runtime"
#if !FileExists(MySourceDir + "\local-agent\community-runtime\dist\desktop\community.js")
  #error 缺少社区运行组件，请重新构建桌面端
#endif
#if !FileExists(MySourceDir + "\local-agent\manifest.json") || !FileExists(MySourceDir + "\local-agent\node\node.exe") || !FileExists(MySourceDir + "\local-agent\" + HelperDir + "\native\readyagent-local-sandbox.exe") || !FileExists(MySourceDir + "\local-agent\" + HelperDir + "\native\readyagent-windows-path.node")
  #error 缺少 Local Agent 运行组件，请重新运行 flutter build windows --release
#endif
#if !FileExists(MySourceDir + "\data\flutter_assets\packages\readyagent_client\assets\file_preview\viewer.html") || !FileExists(MySourceDir + "\WebView2Loader.dll")
  #error 缺少文件预览组件，请重新运行 flutter build windows --release
#endif

#ifndef MyWebView2Installer
  #define MyWebView2Installer "..\..\build\windows-dependencies\MicrosoftEdgeWebview2Setup.exe"
#endif
#if !FileExists(MyWebView2Installer)
  #error 缺少 WebView2 在线安装引导程序，请先运行 scripts/prepare_webview2_windows.ps1
#endif

#ifndef MyAppVersion
  #define MyAppExeFull MySourceDir + "\ReadyAgent.exe"
  #if !FileExists(MyAppExeFull)
    #error 找不到 ReadyAgent.exe，请先运行 flutter build windows --release（或用 /DMyAppVersion=x.y.z 指定版本）
  #endif
  #define MyAppVersion GetFileVersion(MyAppExeFull)
#endif

#define MyAppName "ReadyAgent"
#define MyAppPublisher "LightArrives"
#define MyAppExeName "ReadyAgent.exe"

[Setup]
; 社区版专用稳定 AppId；社区升级保持此值，不与商业版共用。
AppId={{B9176F5C-0428-51DC-8398-2B43190465AE}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={autopf}\{#MyAppName}
PrivilegesRequired=admin
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
OutputDir=Output
OutputBaseFilename=ReadyAgent_{#MyAppVersion}_windows_x64
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
; 升级时关闭/重启正在运行的应用，避免文件占用导致更新失败。
CloseApplications=yes
RestartApplications=yes
SetupLogging=yes
; 把版本号写进生成的 setup.exe 文件属性（资源管理器 → 属性 → 详细信息 → 文件版本）。
; VersionInfoVersion 需为数字版本（如 1.0.1）；MyAppVersion 含非数字后缀时此处会报错。
VersionInfoVersion={#MyAppVersion}
VersionInfoProductVersion={#MyAppVersion}
VersionInfoProductName={#MyAppName}
VersionInfoCompany={#MyAppPublisher}
VersionInfoDescription={#MyAppName} Setup
; 未做 Authenticode 代码签名：安装/更新首启会触发 SmartScreen「未知发布者」提示（见 F18 §6.2）。

[Languages]
Name: "chinesesimplified"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[InstallDelete]
Type: filesandordirs; Name: "{app}\local-agent\community-runtime\node_modules\tesseract.js"
Type: filesandordirs; Name: "{app}\local-agent\community-runtime\node_modules\tesseract.js-core"
Type: filesandordirs; Name: "{app}\local-agent\community-runtime\native\python-win32-x64"
Type: filesandordirs; Name: "{app}\local-agent\community-runtime\native\ms-playwright-win32-x64"
Type: filesandordirs; Name: "{app}\local-agent\community-runtime\node_modules\@deepseek-ai"
; Remove only the retired helper in the program installation on upgrade.
Type: filesandordirs; Name: "{app}\local-agent\dsh-runtime"

[Files]
Source: "{#MySourceDir}\*"; DestDir: "{app}"; Excludes: "\local-agent\dsh-runtime\*,\.local-agent-*"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#MyWebView2Installer}"; DestDir: "{tmp}"; DestName: "MicrosoftEdgeWebview2Setup.exe"; Flags: dontcopy

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
; 更新器退出旧客户端后，在原用户的会话中启动新版。
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; Flags: nowait postinstall skipifsilent

; Launch from the interactive desktop after a silent updater installation.
Filename: "{win}\explorer.exe"; Parameters: """{app}\{#MyAppExeName}"""; Flags: nowait runasoriginaluser; Check: IsUpdaterInstall

[Code]
function IsUpdaterInstall: Boolean;
begin
  Result := WizardSilent and (ExpandConstant('{param:READYAGENTUPDATE|0}') = '1');
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  RuntimeDir: String;
  ExitCode: Integer;
begin
  if CurStep <> ssPostInstall then Exit;
  RuntimeDir := ExpandConstant('{app}\local-agent');
  { Only public, bundled program files. Users' workspaces/credentials are outside
    this tree. AppContainers need their own read/execute ACE; Users RX does not
    suffice, and ordinary users cannot set DACLs on administrator-owned installs.
    Numeric SID avoids localized group names. Preserve all other permissions. }
  if not DirExists(RuntimeDir) then
    RaiseException('本地运行组件目录缺失，安装无法完成。');
  if not Exec(ExpandConstant('{sys}\icacls.exe'),
      '"' + RuntimeDir + '" /grant "*S-1-15-2-1:(OI)(CI)(RX)" /Q',
      '', SW_HIDE, ewWaitUntilTerminated, ExitCode) then
    RaiseException('无法设置本地运行组件读取权限，安装无法完成。');
  if ExitCode <> 0 then
    RaiseException('设置本地运行组件读取权限失败（' + IntToStr(ExitCode) + '），安装无法完成。');
end;

const
  { Keep the tested runtime version, immutable Microsoft URL and SHA-256 together. }
  WebView2UpgradeUrl = 'https://msedge.sf.dl.delivery.mp.microsoft.com/filestreamingservice/files/58f85fae-b5f5-4443-9b8d-6d4cf627d6f6/MicrosoftEdgeWebView2RuntimeInstallerX64.exe';
  WebView2UpgradeHash = '45769D66809A9652050F8A91AB5329881B65CC4123FE7C733841DEEFBEF91BF6';
  WebView2UpgradeFile = 'MicrosoftEdgeWebView2RuntimeInstallerX64.exe';

function MachineWebView2Version: Int64;
var
  Version: String;
begin
  { HKCU could belong to a different account after elevation. }
  Result := 0;
  if RegQueryStringValue(HKLM32,
      'SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
      'pv', Version) then
    if not StrToVersion(Version, Result) then Result := 0;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Installed, Tested: Int64;
  Installer: String;
  ExitCode: Integer;
begin
  Result := '';
  Installed := MachineWebView2Version;
  Tested := PackVersionComponents(158, 0, 4370, 45);
  if ComparePackedVersion(Installed, Tested) >= 0 then Exit;
  if Installed = 0 then begin
    Installer := 'MicrosoftEdgeWebview2Setup.exe';
    ExtractTemporaryFile(Installer);
  end else begin
    Installer := WebView2UpgradeFile;
    WizardForm.PreparingLabel.Caption := '正在从 Microsoft 下载 WebView2 运行组件更新…';
    try
      DownloadTemporaryFile(WebView2UpgradeUrl, Installer, WebView2UpgradeHash, nil);
    except
      Result := '无法下载或校验 WebView2 更新，请检查网络后重试。' + #13#10 + GetExceptionMessage;
      Exit;
    end;
  end;
  if not Exec(ExpandConstant('{tmp}\') + Installer, '/silent /install',
      '', SW_HIDE, ewWaitUntilTerminated, ExitCode) then begin
    Result := '无法启动 Microsoft WebView2 安装程序，请重试。';
    Exit;
  end;
  if ExitCode = 3010 then begin
    NeedsRestart := True;
    Result := 'WebView2 更新需要重启 Windows 后继续安装。';
    Exit;
  end;
  { A concurrent Evergreen update can also have supplied the required version. }
  if ComparePackedVersion(MachineWebView2Version, Tested) < 0 then
    Result := 'WebView2 运行组件未更新完成（' + IntToStr(ExitCode) +
              '），请检查网络或设备更新策略后重试安装。';
end;
