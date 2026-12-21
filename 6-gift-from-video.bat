@echo off
rem Green-screen video to gift: .\6-gift-from-video.bat "C:\path\lion.mp4"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\gift-from-video.ps1" -Video %*
