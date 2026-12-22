@echo off
rem Runs the phone app on a connected phone or an open emulator. Start 2-start.bat first.
cd /d "%~dp0mobile-app"
rem The dart that comes with Flutter: another Dart installed on the computer may be too old for these packages.
for /f "delims=" %%i in ('where flutter.bat 2^>nul') do if not defined FLUTTER_DART set "FLUTTER_DART=%%~dpidart.bat"
if not defined FLUTTER_DART set FLUTTER_DART=dart
where flutter >nul 2>nul || (echo Flutter is missing. Install it from https://docs.flutter.dev/get-started then run this file again. & pause & exit /b 1)
if not exist android (
  call flutter create --org com.samar --project-name samar --platforms android,ios . || (pause & exit /b 1)
)
if not exist env.json copy env.example.json env.json >nul
rem Older copies used an address that works on the emulator only.
findstr /c:"10.0.2.2" env.json >nul && copy /y env.json env.old.json >nul && powershell -NoProfile -Command "(Get-Content env.old.json) -replace '10\.0\.2\.2','127.0.0.1' | Set-Content env.json -Encoding ascii"
call flutter pub get || (pause & exit /b 1)
rem Run from a copy outside the project: "dart run" here stops on packages that need native assets.
copy /y tool\setup_platforms.dart "%TEMP%\samar_setup_platforms.dart" >nul
call "%FLUTTER_DART%" "%TEMP%\samar_setup_platforms.dart" || (pause & exit /b 1)
rem The phone reaches the backend on this computer through the cable.
set "ADB=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
if not exist "%ADB%" set "ADB=adb"
"%ADB%" reverse tcp:4000 tcp:4000 || echo Could not connect the phone to the backend. Use one phone only, with USB debugging on.
call flutter run --dart-define-from-file=env.json
pause
