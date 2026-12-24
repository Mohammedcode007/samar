@echo off
rem Everything in one go: unzip the newest samar-full-v*.zip from Downloads, push to GitHub,
rem update the server, then build, install and upload the app.  Options: -SkipServer -SkipApp -NoInstall -NoUpload
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\samar-update.ps1" %*
pause
