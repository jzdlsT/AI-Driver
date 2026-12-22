@echo off
setlocal
cd /d "%~dp0" || exit /b 1
python -I -S github_backup.py
set "result=%errorlevel%"
pause
exit /b %result%
