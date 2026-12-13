@echo off
chcp 65001 >nul
echo Building exe, please wait...
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; if (-not (Get-Module -ListAvailable -Name ps2exe)) { Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope CurrentUser | Out-Null; Install-Module ps2exe -Scope CurrentUser -Force }; Invoke-ps2exe -inputFile '%~dp0move_videos.ps1' -outputFile '%~dp0MinaHossam_MoveVideos.exe' -title 'Move Videos' -company 'Mina Hossam' -version '1.0.0.0' -noConfigFile"
if exist "%~dp0MinaHossam_MoveVideos.exe" (echo. & echo Done: MinaHossam_MoveVideos.exe) else (echo. & echo Build failed.)
pause
