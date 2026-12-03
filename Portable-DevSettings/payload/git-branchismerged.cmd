@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0git-branchismerged.ps1" %*
exit /b %ERRORLEVEL%