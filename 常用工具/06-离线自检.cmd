@echo off
setlocal
pushd "%~dp0..\ai-driver" || exit /b 1
call "Check-Offline.cmd"
set "rc=%errorlevel%"
popd
pause
exit /b %rc%
