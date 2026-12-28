@echo off
setlocal
if exist "%USERPROFILE%\anaconda3\python.exe" (
  "%USERPROFILE%\anaconda3\python.exe" "%~dp0update_061p1.py" %*
) else (
  python "%~dp0update_061p1.py" %*
)
if errorlevel 1 (
  echo Update not completed. Check the error above.
  pause
  exit /b 1
)
pause
