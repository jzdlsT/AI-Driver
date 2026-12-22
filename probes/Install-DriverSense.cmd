@echo off
setlocal
if exist "%USERPROFILE%\anaconda3\python.exe" (
  "%USERPROFILE%\anaconda3\python.exe" "%~dp0install_probe.py"
) else (
  python "%~dp0install_probe.py"
)
if errorlevel 1 (
  echo DriverSense installation failed. Check the error above.
  pause
  exit /b 1
)
pause
