@echo off
rem SSB Runner - quick environment self-check.
rem Runs collect_windows_freeze.ps1 -CheckOnly: collects system information only,
rem never launches the app, and finishes in about ten seconds.
setlocal
set "SCRIPT=%~dp0collect_windows_freeze.ps1"

if not exist "%SCRIPT%" (
  echo.
  echo collect_windows_freeze.ps1 not found next to this file.
  echo Keep all files in the same folder and run this one again.
  echo.
  pause
  exit /b 1
)

set "PS=powershell.exe"
where %PS% >nul 2>nul
if errorlevel 1 (
  echo.
  echo Windows PowerShell was not found on this system.
  echo.
  pause
  exit /b 1
)

%PS% -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" -CheckOnly -NoZip %*
set "CODE=%ERRORLEVEL%"

echo.
echo ----------------------------------------------
echo exit code: %CODE%
echo The check folder is on your Desktop (SSB-Runner-...).
echo If it printed "self check done", run collect_windows_freeze.cmd next.
echo ----------------------------------------------
echo.
pause
exit /b %CODE%
