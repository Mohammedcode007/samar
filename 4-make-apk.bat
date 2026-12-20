@echo off
rem Builds the app as one file and puts it behind the invitation links: http://YOUR-SERVER/i/CODE
cd /d "%~dp0mobile-app"
where flutter >nul 2>nul || (echo Flutter is missing. Install it from https://docs.flutter.dev/get-started then run this file again. & pause & exit /b 1)
if not exist android (echo Run 3-run-app.bat once first. & pause & exit /b 1)
echo Write the address of your server as other phones reach it.
echo   For people on your Wi-Fi:    http://192.168.1.14:4000   (the address of this computer)
echo   For everyone:                https://api.yourdomain.com
set API=
set /p API=Address: 
if "%API%"=="" (echo Nothing was written. & pause & exit /b 1)
call flutter pub get || (pause & exit /b 1)
call dart run tool/setup_platforms.dart || (pause & exit /b 1)
rem Android refuses plain http in release builds, so a test address gets a debug build.
set MODE=debug
if /i "%API:~0,8%"=="https://" set MODE=release
call flutter build apk --%MODE% --dart-define-from-file=env.json --dart-define=API_URL=%API% || (pause & exit /b 1)
if not exist ..\backend\downloads mkdir ..\backend\downloads
copy /y build\app\outputs\flutter-apk\app-%MODE%.apk ..\backend\downloads\samar.apk || (pause & exit /b 1)
echo.
echo Done. The invitation links now download this file.
echo In the dashboard open Settings, go to the section of invitation links, and write %API% as their address.
if "%MODE%"=="release" echo Before you publish, sign the app with your own key: https://docs.flutter.dev/deployment/android
pause
