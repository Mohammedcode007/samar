@echo off
rem Builds the app, installs it on the phone and uploads it: .\7-build-app.bat
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\build-app.ps1" %*
pause
