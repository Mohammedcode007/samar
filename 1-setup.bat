@echo off
rem First run, and after every new version: installs everything and prepares the settings.
cd /d "%~dp0"
where node >nul 2>nul || (echo Node.js is missing. Install version 22 from https://nodejs.org then run this file again. & pause & exit /b 1)
where docker >nul 2>nul || (echo Docker Desktop is missing. Install it from https://docker.com then run this file again. & pause & exit /b 1)
docker compose up -d --wait || (echo Open Docker Desktop, wait until it is running, then run this file again. & pause & exit /b 1)
cd backend
call npm install || (pause & exit /b 1)
call npm run setup || (pause & exit /b 1)
call npm run seed:catalog || (pause & exit /b 1)
cd ..\admin-dashboard
call npm install || (pause & exit /b 1)
if not exist .env.local copy .env.example .env.local >nul
cd ..\backend
echo.
set TEAM=
set /p TEAM=Create the merchant and admin accounts, or give them new passwords? (y/n): 
if /i "%TEAM%"=="y" call npm run accounts
echo.
echo Done. Save the passwords above, they are shown once. Next: run 2-start.bat
pause
