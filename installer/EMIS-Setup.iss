#ifndef AppArch
  #define AppArch "x64"
#endif

#if AppArch == "arm64"
  #define BuildArch "arm64"
  #define ReleaseDir "..\build\windows\arm64\runner\Release"
  #define VCRedistName "vc_redist.arm64.exe"
  #define AllowedArchitectures "arm64"
  #define Install64Mode "arm64"
  #define MinimumWindows "10.0.22000"
#else
  #define BuildArch "x64"
  #define ReleaseDir "..\build\windows\x64\runner\Release"
  #define VCRedistName "vc_redist.x64.exe"
  #define AllowedArchitectures "x64compatible and not arm64"
  #define Install64Mode "x64compatible and not arm64"
  #define MinimumWindows "10.0.17763"
#endif

#define MyAppName "مساعد EMIS"
#define MyAppVersion "1.0.0.18"
#define MyAppPublisher "EMIS"
#define MyAppExeName "iraq_emis.exe"

[Setup]
AppId={{D72C6F91-2F44-4F16-9F25-000000000018}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={autopf}\EMIS Assistant
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
OutputDir=..\installer-output
OutputBaseFilename=EMIS-Setup-{#BuildArch}
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
ArchitecturesAllowed={#AllowedArchitectures}
ArchitecturesInstallIn64BitMode={#Install64Mode}
MinVersion={#MinimumWindows}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=admin
CloseApplications=yes
RestartApplications=no

[Tasks]
Name: "desktopicon"; Description: "إنشاء اختصار على سطح المكتب"; GroupDescription: "اختصارات إضافية:"; Flags: checkedonce

[Files]
Source: "{#ReleaseDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\windows\runner\resources\app_icon.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\installer\redist\{#VCRedistName}"; DestDir: "{tmp}"; Flags: dontcopy
Source: "..\installer\redist\MicrosoftEdgeWebView2Setup.exe"; DestDir: "{tmp}"; Flags: dontcopy

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\app_icon.ico"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\app_icon.ico"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "تشغيل {#MyAppName}"; Flags: nowait postinstall skipifsilent

[Code]
function RunPrerequisite(const FileName, Parameters, DisplayName: String; var NeedsRestart: Boolean): String;
var
  ResultCode: Integer;
begin
  Result := '';
  ExtractTemporaryFile(FileName);
  if not Exec(ExpandConstant('{tmp}\' + FileName), Parameters, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
  begin
    Result := 'تعذر تشغيل مثبت المتطلب: ' + DisplayName;
    exit;
  end;

  if (ResultCode = 0) or (ResultCode = 1638) then
    exit;
  if (ResultCode = 3010) or (ResultCode = 1641) then
  begin
    NeedsRestart := True;
    exit;
  end;

  Result := DisplayName + ' لم يكتمل التثبيت. رمز الخطأ: ' + IntToStr(ResultCode);
end;

function IsWebView2RuntimeInstalled: Boolean;
begin
  Result :=
    DirExists(ExpandConstant('{pf}\Microsoft\EdgeWebView\Application')) or
    DirExists(ExpandConstant('{pf32}\Microsoft\EdgeWebView\Application')) or
    DirExists(ExpandConstant('{localappdata}\Microsoft\EdgeWebView\Application'));
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := RunPrerequisite('{#VCRedistName}', '/install /quiet /norestart', 'Microsoft Visual C++ Runtime', NeedsRestart);
  if Result <> '' then
    exit;

  // The Evergreen bootstrapper downloads the runtime when it is absent.
  // Avoid running it on every reinstall when WebView2 is already present.
  if not IsWebView2RuntimeInstalled then
    Result := RunPrerequisite('MicrosoftEdgeWebView2Setup.exe', '/silent /install', 'Microsoft Edge WebView2 Runtime', NeedsRestart)
  else
    Result := '';
end;
