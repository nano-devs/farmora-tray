; Farmora Setup: one wizard that prepares a Farmora client PC.
;
; It bundles scripts\Setup-ClientPC.ps1 with the installers next to this file in payload\
; (64-bit Chrome Enterprise MSI, Farmora Tray Setup.exe files; filled by the Setup kit workflow)
; and the printer drivers in drivers\. On the PC it unpacks them to
; %ProgramData%\FarmoraSetup, runs the script once elevated for the machine-wide steps and
; once as the user who started the wizard for the per-user steps, shows the results and
; deletes the unpacked files.
;
; A drivers\ folder next to FarmoraSetup.exe (e.g. on the USB stick) is added to the
; bundled drivers, so new drivers do not need a new build.
;
; Build: ISCC.exe /DKitVersion=1.2.3 installer\FarmoraSetup.iss  ->  installer\Output\FarmoraSetup.exe

#ifndef KitVersion
  #define KitVersion "0.0.0-dev"
#endif
#define DefaultUrl "https://prima.harten.id"

[Setup]
AppId={{8F2B6C1E-4C1A-4B8E-9E2D-5A7F3C9B1D20}
AppName=Farmora Setup
AppVersion={#KitVersion}
AppVerName=Farmora Setup {#KitVersion}
AppPublisher=Farmora
CreateAppDir=no
Uninstallable=no
PrivilegesRequired=admin
DisableWelcomePage=no
DisableReadyPage=no
OutputDir=Output
OutputBaseFilename=FarmoraSetup
SetupIconFile=..\src\FarmoraTray\FarmoraTray.ico
WizardStyle=modern
; The payload (MSI, Setup.exe, driver packages) is already compressed.
Compression=lzma2/fast
SolidCompression=no
MinVersion=10.0
ArchitecturesAllowed=x86compatible
; 64-bit mode on 64-bit Windows: {sys} is the real System32, so the script runs in 64-bit
; PowerShell (pnputil, 64-bit registry view for policies).
ArchitecturesInstallIn64BitMode=x64compatible
SetupLogging=yes

[Messages]
WelcomeLabel2=This prepares this PC for Farmora:%n%n- time zone, clock and region Indonesia%n- taskbar search and Cortana hidden%n- printer drivers%n- Google Chrome and the Farmora app%n- Farmora Tray%n%nBefore you continue:%n- Sign in to Windows as the CASHIER account. Region, taskbar and Farmora Tray are set for the Windows user who starts this setup.%n- Plug in the USB printers.%n- Chrome will be closed while it updates.
FinishedLabelNoIcons=Farmora Setup has finished.%n%nNext: open Chrome once so it installs the Farmora app (a Farmora icon appears on the desktop), paste the Farmora Tray API key into Farmora's printer settings, then sign out and back in so every app uses the new date format (dd/mm/yyyy).

[Tasks]
Name: timezone; Description: "Set the time zone and sync the clock"; GroupDescription: "This PC:"
Name: drivers;  Description: "Install printer drivers"; GroupDescription: "This PC:"
Name: chrome;   Description: "Install or update Google Chrome"; GroupDescription: "This PC:"
Name: pwa;      Description: "Install the Farmora app in Chrome, with a desktop icon"; GroupDescription: "This PC:"
Name: region;   Description: "Region Indonesia, format English (Indonesia), dates dd/mm/yyyy"; GroupDescription: "The Windows user who started this setup:"
Name: taskbar;  Description: "Hide taskbar search and Cortana"; GroupDescription: "The Windows user who started this setup:"
Name: tray;     Description: "Install Farmora Tray"; GroupDescription: "The Windows user who started this setup:"

[Dirs]
; Readable and writable by the cashier, who runs the per-user half.
Name: "{commonappdata}\FarmoraSetup"; Permissions: users-modify

[Files]
Source: "..\scripts\Setup-ClientPC.ps1"; DestDir: "{commonappdata}\FarmoraSetup"; Flags: ignoreversion
Source: "payload\*"; DestDir: "{commonappdata}\FarmoraSetup"; Flags: ignoreversion recursesubdirs createallsubdirs skipifsourcedoesntexist
Source: "drivers\*"; Excludes: "README.md"; DestDir: "{commonappdata}\FarmoraSetup\drivers"; Flags: ignoreversion recursesubdirs createallsubdirs skipifsourcedoesntexist
Source: "{src}\drivers\*"; DestDir: "{commonappdata}\FarmoraSetup\drivers"; Flags: external ignoreversion recursesubdirs createallsubdirs skipifsourcedoesntexist

[Code]
var
  UrlPage: TInputQueryWizardPage;
  ZonePage: TInputOptionWizardPage;
  ResultsPage: TOutputMsgMemoWizardPage;
  SummaryText: String;

function KitDir: String;
begin
  Result := ExpandConstant('{commonappdata}\FarmoraSetup');
end;

function AppUrl: String;
begin
  Result := Trim(UrlPage.Values[0]);
end;

function TimeZoneId: String;
begin
  case ZonePage.SelectedValueIndex of
    0: Result := 'SE Asia Standard Time';
    2: Result := 'Tokyo Standard Time';
  else
    Result := 'Singapore Standard Time';
  end;
end;

procedure InitializeWizard;
var
  Url: String;
begin
  UrlPage := CreateInputQueryPage(wpSelectTasks, 'Farmora app',
    'Which Farmora site does this PC use?',
    'Chrome installs this address as the Farmora app, with a desktop icon. Use the same address the shop opens Farmora with.');
  UrlPage.Add('Farmora URL:', False);
  Url := ExpandConstant('{param:URL}');
  if Url = '' then
    Url := '{#DefaultUrl}';
  UrlPage.Values[0] := Url;

  ZonePage := CreateInputOptionPage(UrlPage.ID, 'Time zone',
    'Which time zone is this shop in?', '', True, False);
  ZonePage.Add('WIB  (UTC+7): Sumatra, Java, West and Central Kalimantan');
  ZonePage.Add('WITA (UTC+8): Bali, Nusa Tenggara, South, East and North Kalimantan, Sulawesi');
  ZonePage.Add('WIT  (UTC+9): Maluku, Papua');
  ZonePage.SelectedValueIndex := 1;

  ResultsPage := CreateOutputMsgMemoPage(wpInfoAfter, 'Results',
    'What was done on this PC',
    'Lines starting with FAILED need attention. Fix the cause and run Farmora Setup again: finished steps are skipped or redone safely.', '');
  ResultsPage.RichEditViewer.Font.Name := 'Consolas';
end;

function ShouldSkipPage(PageID: Integer): Boolean;
begin
  Result := False;
  if PageID = UrlPage.ID then
    Result := not WizardIsTaskSelected('pwa')
  else if PageID = ZonePage.ID then
    Result := not WizardIsTaskSelected('timezone');
end;

function NextButtonClick(CurPageID: Integer): Boolean;
var
  Url: String;
begin
  Result := True;
  if CurPageID = UrlPage.ID then
  begin
    Url := AppUrl;
    if ((Pos('https://', Lowercase(Url)) <> 1) and (Pos('http://', Lowercase(Url)) <> 1))
       or (Pos('"', Url) > 0) or (Pos(' ', Url) > 0) then
    begin
      MsgBox('Enter the full Farmora address, starting with https://', mbError, MB_OK);
      Result := False;
    end;
  end;
end;

function UpdateReadyMemo(Space, NewLine, MemoUserInfoInfo, MemoDirInfo, MemoTypeInfo,
  MemoComponentsInfo, MemoGroupInfo, MemoTasksInfo: String): String;
begin
  Result := MemoTasksInfo;
  if WizardIsTaskSelected('pwa') then
    Result := Result + NewLine + NewLine + 'Farmora URL:' + NewLine + Space + AppUrl;
  if WizardIsTaskSelected('timezone') then
    Result := Result + NewLine + NewLine + 'Time zone:' + NewLine + Space +
      ZonePage.CheckListBox.ItemCaption[ZonePage.SelectedValueIndex];
  if WizardIsTaskSelected('chrome') then
    Result := Result + NewLine + NewLine + 'Chrome will be closed while it updates.';
end;

function SkipArgs: String;
begin
  Result := '';
  if not WizardIsTaskSelected('timezone') then Result := Result + ' -SkipTime';
  if not WizardIsTaskSelected('drivers') then Result := Result + ' -SkipDrivers';
  if not WizardIsTaskSelected('chrome') then Result := Result + ' -SkipChrome';
  if not WizardIsTaskSelected('pwa') then Result := Result + ' -SkipPwa';
  if not WizardIsTaskSelected('region') then Result := Result + ' -SkipRegion';
  if not WizardIsTaskSelected('taskbar') then Result := Result + ' -SkipTaskbar';
  if not WizardIsTaskSelected('tray') then Result := Result + ' -SkipTray';
end;

procedure RunSetupScript;
var
  PowerShell, Common, AdminResults, Summary, AdminNote: String;
  Lines: TArrayOfString;
  I, ResultCode: Integer;
begin
  PowerShell := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
  AdminResults := KitDir + '\admin-results.json';
  Summary := KitDir + '\summary.txt';
  Common := '-NoProfile -ExecutionPolicy Bypass -File "' + KitDir + '\Setup-ClientPC.ps1"' +
    ' -AppUrl "' + AppUrl + '" -TimeZoneId "' + TimeZoneId + '"' + SkipArgs;

  WizardForm.ProgressGauge.Style := npbstMarquee;

  WizardForm.StatusLabel.Caption := 'Setting up this PC: time zone, printer drivers, Chrome. A printer driver installer may open; finish it to continue.';
  Log('Admin part: ' + Common);
  if Exec(PowerShell, Common + ' -MachinePart -PreferChromeDownload -ResultFile "' + AdminResults + '"',
          KitDir, SW_HIDE, ewWaitUntilTerminated, ResultCode) then
    AdminNote := 'PowerShell exit code ' + IntToStr(ResultCode)
  else
    AdminNote := 'PowerShell did not start: ' + SysErrorMessage(ResultCode);
  StringChangeEx(AdminNote, '"', '''', True);
  Log('Admin part: ' + AdminNote + ', results file present: ' + IntToStr(Ord(FileExists(AdminResults))));

  WizardForm.StatusLabel.Caption := 'Setting up the Windows user: region, taskbar, Farmora Tray...';
  if not ExecAsOriginalUser(PowerShell, Common + ' -UserPart -AdminResultFile "' + AdminResults + '" -SummaryFile "' + Summary + '" -AdminNote "' + AdminNote + '"',
              KitDir, SW_HIDE, ewWaitUntilTerminated, ResultCode) then
    Log('User part did not start: ' + SysErrorMessage(ResultCode));

  if LoadStringsFromFile(Summary, Lines) then
  begin
    SummaryText := '';
    for I := 0 to GetArrayLength(Lines) - 1 do
      SummaryText := SummaryText + Lines[I] + #13#10;
  end
  else
    SummaryText := 'Farmora Setup could not read the results of the setup script. See the setup log in %TEMP% (Setup Log *.txt).';
  Log(SummaryText);

  WizardForm.ProgressGauge.Style := npbstNormal;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssInstall then
    DelTree(KitDir, True, True, True)   // leftovers of an earlier run
  else if CurStep = ssPostInstall then
    RunSetupScript
  else if CurStep = ssDone then
    DelTree(KitDir, True, True, True);
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if CurPageID = ResultsPage.ID then
    ResultsPage.RichEditViewer.Lines.Text := SummaryText;
end;

function NeedRestart: Boolean;
begin
  // A printer driver that pnputil added with "restart needed".
  Result := Pos('restart needed', SummaryText) > 0;
end;
