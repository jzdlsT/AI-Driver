@echo off
setlocal
if exist "%USERPROFILE%\anaconda3\python.exe" (
  "%USERPROFILE%\anaconda3\python.exe" -B "%~dp0practice_wear.py" off
) else (
  python -B "%~dp0practice_wear.py" off
)
if errorlevel 1 (
  echo Not verified. Check the message above.
  pause
  exit /b 1
)
pause
