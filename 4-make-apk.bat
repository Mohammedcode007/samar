@echo off
rem Builds the app as one file and puts it behind the invitation links: http://YOUR-SERVER/i/CODE
cd /d "%~dp0mobile-app"
rem The dart that comes with Flutter: another Dart installed on the computer may be too old for these packages.
for /f "delims=" %%i in ('where flutter.bat 2^>nul') do if not defined FLUTTER_DART set "FLUTTER_DART=%%~dpidart.bat"
if not defined FLUTTER_DART set FLUTTER_DART=dart
where flutter >nul 2>nul || (echo Flutter is missing. Install it from https://docs.flutter.dev/get-started then run this file again. & pause & exit /b 1)
if not exist android call flutter create --org com.samar --project-name samar --platforms android,ios .
if not exist env.json copy env.example.json env.json
echo Write the address of your server as other phones reach it.
echo   For people on your Wi-Fi:    http://192.168.1.14:4000   (the address of this computer)
echo   For everyone:                https://api.yourdomain.com
set API=
set /p API=Address: 
if "%API%"=="" (echo Nothing was written. & pause & exit /b 1)
call flutter pub get || (pause & exit /b 1)
rem Run from a copy outside the project: "dart run" here stops on packages that need native assets.
copy /y tool\setup_platforms.dart "%TEMP%\samar_setup_platforms.dart" >nul
call "%FLUTTER_DART%" "%TEMP%\samar_setup_platforms.dart" || (pause & exit /b 1)
rem A computer with little memory: Gradle gets 2 GB and works on one thing at a time.
powershell -NoProfile -Command "$f='android\gradle.properties'; $l=@(Get-Content $f | Where-Object { $_ -notmatch '^(org\.gradle\.jvmargs|org\.gradle\.workers\.max|kotlin\.daemon\.jvmargs)=' }); $l + 'org.gradle.jvmargs=-Xmx2g -XX:MaxMetaspaceSize=768m' + 'org.gradle.workers.max=1' + 'kotlin.daemon.jvmargs=-Xmx768m' | Set-Content $f -Encoding ascii"
rem Android refuses plain http in release builds, so a test address gets a debug build.
set MODE=debug
if /i "%API:~0,8%"=="https://" set MODE=release
call flutter build apk --%MODE% --target-platform android-arm64 --dart-define-from-file=env.json --dart-define=API_URL=%API% || (pause & exit /b 1)
if not exist ..\backend\downloads mkdir ..\backend\downloads
copy /y build\app\outputs\flutter-apk\app-%MODE%.apk ..\backend\downloads\samar.apk || (pause & exit /b 1)
echo.
echo Done. The invitation links now download this file.
echo In the dashboard open Settings, go to the section of invitation links, and write %API% as their address.
if "%MODE%"=="release" echo Before you publish, sign the app with your own key: https://docs.flutter.dev/deployment/android
pause
