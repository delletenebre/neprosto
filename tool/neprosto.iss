[Setup]
AppId=NeProSto
AppName=NeProSto
AppVersion={#AppVersion}
DefaultDirName={localappdata}\Programs\NeProSto
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\dist
OutputBaseFilename={#ReleaseName}-Windows-x64-Setup
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\NeProSto"; Filename: "{app}\NeProSto.exe"

[Run]
Filename: "{app}\NeProSto.exe"; Description: "{cm:LaunchProgram,NeProSto}"; Flags: nowait postinstall skipifsilent
