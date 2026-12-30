@echo off
setlocal
pushd "%~dp0..\ai-driver" || exit /b 1
call "Update-AIDriver.cmd" --rollback
set "rc=%errorlevel%"
popd
exit /b %rc%
