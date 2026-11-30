; Inno Setup script for Guitar Downloader (built by GitHub Actions).
; Installs for the current user only, so no administrator rights are needed.

#define AppVersion GetEnv("APP_VERSION")
#if AppVersion == ""
  #define AppVersion "1.0.0"
#endif

[Setup]
AppId={{8C1E6C1B-7F7E-4D0A-9B3E-6A1D2C3B4F55}
AppName=Guitar Downloader
AppVersion={#AppVersion}
AppVerName=Guitar Downloader {#AppVersion}
AppPublisher=pdelebarre
AppPublisherURL=https://github.com/pdelebarre/yt-dl
DefaultDirName={localappdata}\Programs\Guitar Downloader
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
OutputDir=..\dist
OutputBaseFilename=Guitar-Downloader-Setup
SetupIconFile=GuitarDownloader\Assets\app.ico
UninstallDisplayIcon={app}\GuitarDownloader.exe
UninstallDisplayName=Guitar Downloader
Compression=lzma2/ultra64
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
CloseApplications=yes

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Files]
Source: "publish\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{autoprograms}\Guitar Downloader"; Filename: "{app}\GuitarDownloader.exe"
Name: "{autodesktop}\Guitar Downloader"; Filename: "{app}\GuitarDownloader.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\GuitarDownloader.exe"; Description: "Open Guitar Downloader"; Flags: nowait postinstall skipifsilent
