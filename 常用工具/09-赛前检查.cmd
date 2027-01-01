@echo off
setlocal
chcp 65001 >nul
pushd "%~dp0..\ai-driver" || exit /b 1
set "view=--open"
if /i "%~1"=="--no-open" set "view="
echo AI-Driver - checking local setup and tracks...
if exist "%USERPROFILE%\anaconda3\python.exe" (
  "%USERPROFILE%\anaconda3\python.exe" -B -X utf8 check_setup.py %view%
) else (
  python -B -X utf8 check_setup.py %view%
)
set "rc=%errorlevel%"
popd
if defined view if not "%rc%"=="0" pause
exit /b %rc%
