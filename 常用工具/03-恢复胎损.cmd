@echo off
setlocal
pushd "%~dp0..\ai-driver" || exit /b 1
call "Restore-TyreWear.cmd"
set "rc=%errorlevel%"
popd
exit /b %rc%
