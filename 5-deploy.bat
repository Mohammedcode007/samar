@echo off
rem Puts the backend and the dashboard on your server (Ubuntu), and updates them later. Asks before it copies your settings.
cd /d "%~dp0"
where ssh >nul 2>nul || (echo OpenSSH is missing. Windows Settings, Optional features, add OpenSSH Client. & pause & exit /b 1)
echo Write the user and the address of your server, for example root@203.0.113.10
set SERVER=
set /p SERVER=Server: 
if "%SERVER%"=="" (echo Nothing was written. & pause & exit /b 1)
set "PACK=%TEMP%\samar.tgz"
tar -czf "%PACK%" --exclude=node_modules --exclude=.next --exclude=.env --exclude=.env.local --exclude=*.tsbuildinfo backend admin-dashboard deploy || (pause & exit /b 1)
set COPY=n
if exist backend\.env set /p COPY=First time: copy the settings in backend\.env to the server, over SSH? (y/n): 
echo The password of the server is asked more than once. Nothing shows while you type it.
scp "%PACK%" %SERVER%:samar.tgz || (pause & exit /b 1)
del "%PACK%"
if /i "%COPY%"=="y" (scp backend\.env %SERVER%:samar.env || (pause & exit /b 1))
ssh -t %SERVER% "chmod 600 samar.* ; P=$PWD ; sudo mkdir -p /opt/samar && cd /opt/samar && sudo rm -rf backend/src admin-dashboard deploy && sudo tar -xzf $P/samar.tgz --no-same-owner && rm $P/samar.tgz && sudo bash deploy/setup.sh $P/samar.env"
pause
