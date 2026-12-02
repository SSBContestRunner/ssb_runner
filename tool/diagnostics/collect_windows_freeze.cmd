@echo off
rem SSB Runner - Windows freeze evidence collector (one-click launcher).
rem
rem Double-click this file. It runs collect_windows_freeze.ps1 next to it with a
rem relaxed execution policy, so no PowerShell setup is needed. All arguments are
rem forwarded, e.g.:  collect_windows_freeze.cmd -NoZip
rem Quick sanity check without launching the app:  collect_windows_freeze.cmd -CheckOnly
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
echo Send the "SSB-Runner-..." folder from your Desktop
echo (or the zip next to it) back to support.
echo IMPORTANT: include the "dumps" subfolder - the .dmp
echo files are the only proof of where the app is stuck.
echo If the zip is too large, send at least dumps\,
echo freeze-*.txt and logs-at-freeze\.
echo ----------------------------------------------
echo.
pause
exit /b %CODE%
