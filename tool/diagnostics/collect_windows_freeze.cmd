@echo off
rem SSB Runner - Windows freeze evidence collector (one-click launcher).
rem
rem Double-click this file. It runs collect_windows_freeze.ps1 next to it with a
rem relaxed execution policy, so no PowerShell setup is needed. All arguments are
rem forwarded, e.g.:  collect_windows_freeze.cmd -NoZip
setlocal
set "SCRIPT=%~dp0collect_windows_freeze.ps1"

if not exist "%SCRIPT%" (
  echo.
  echo collect_windows_freeze.ps1 not found next to this file.
  echo Keep both files in the same folder and run this one again.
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

%PS% -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" %*
set "CODE=%ERRORLEVEL%"

echo.
echo ----------------------------------------------
echo exit code: %CODE%
echo If a window opened, send the "SSB-Runner-..." folder
echo from your Desktop (or the zip next to it) back to support.
echo ----------------------------------------------
echo.
pause
exit /b %CODE%
