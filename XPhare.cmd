@echo off
rem Lance XPhare.ps1 (strategie RemoteSigned : un script non signe marque "venu d'Internet" est refuse).
set "XPHARE_PS=%~dp0XPhare.ps1"
rem Outil recu par mail, Teams ou telechargement : marque "venu d'Internet", PowerShell refuserait de le lancer.
powershell.exe -NoProfile -Command "if (Get-Item -LiteralPath $env:XPHARE_PS -Stream Zone.Identifier -ErrorAction SilentlyContinue) { exit 3 }"
if errorlevel 3 goto bloque
rem Options transmises : -Audit (lecture seule), -Test (test automatique de l'interface).
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -STA -File "%XPHARE_PS%" %*
if errorlevel 1 pause
goto :eof

:bloque
echo.
echo   XPhare - L'outil est bloque par Windows : fichier marque "venu d'Internet" (recu par mail, Teams, telechargement).
echo.
echo   Pour le debloquer : clic droit sur XPhare.ps1 ^> Proprietes ^> cocher "Debloquer" ^> OK,
echo   puis relancer XPhare.cmd.
echo.
pause
