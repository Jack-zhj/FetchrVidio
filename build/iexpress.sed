[Version]
Class=IEXPRESS
SEDVersion=3

[Options]
PackagePurpose=InstallApp
ShowInstallProgramWindow=1
HideExtractAnimation=0
UseLongFileName=1
InsideCompressed=0
CAB_FixedSize=0
CAB_ResvCodeSigning=0
RebootMode=N
InstallPrompt=
DisplayLicense=
FinishMessage=
TargetName=@TARGET@
FriendlyName=yt-dlp + FFmpeg 整合包
AppLaunched=cmd.exe /c setup.bat
PostInstallCmd=<None>
AdminQuietInstCmd=
UserQuietInstCmd=
SourceFiles=SourceFiles

[Strings]
FILE0="setup.bat"
FILE1="setup.ps1"
FILE2="yt-dlp.exe"
FILE3="ffmpeg.exe"
FILE4="ffprobe.exe"
FILE5="README.txt"
FILE6="fetchr-gui.ps1"
FILE7="app.ico"

[SourceFiles]
SourceFiles0=@SOURCEDIR@\

[SourceFiles0]
%FILE0%=
%FILE1%=
%FILE2%=
%FILE3%=
%FILE4%=
%FILE5%=
%FILE6%=
%FILE7%=
