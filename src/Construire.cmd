@echo off
rem Assemble les modules de src\ en un seul XPhare.ps1 (celui qu'on distribue).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Construire.ps1" %*
pause
