@echo off
setlocal
if exist "%USERPROFILE%\anaconda3\python.exe" (
  "%USERPROFILE%\anaconda3\python.exe" -B "%~dp0practice_wear.py" restore
) else (
  python -B "%~dp0practice_wear.py" restore
)
if errorlevel 1 (
  echo Not verified. Check the message above.
  pause
  exit /b 1
)
pause
