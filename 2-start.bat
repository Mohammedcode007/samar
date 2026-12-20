@echo off
rem Starts the databases, the backend (port 4000) and the dashboard (port 3000) in two windows.
cd /d "%~dp0"
docker compose up -d --wait || (echo Open Docker Desktop first. & pause & exit /b 1)
start "Samar backend" /d "%~dp0backend" cmd /k npm run dev
start "Samar dashboard" /d "%~dp0admin-dashboard" cmd /k npm run dev
echo Backend:   http://localhost:4000/docs
echo Dashboard: http://localhost:3000
timeout /t 10 >nul
start http://localhost:3000
