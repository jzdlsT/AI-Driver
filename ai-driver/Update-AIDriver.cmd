@echo off
setlocal
if exist "%USERPROFILE%\anaconda3\python.exe" (
  "%USERPROFILE%\anaconda3\python.exe" "%~dp0update_0711.py" %*
) else (
  python "%~dp0update_0711.py" %*
)
if errorlevel 1 (
  echo Update not completed. Check the error above.
  pause
  exit /b 1
)
pause
