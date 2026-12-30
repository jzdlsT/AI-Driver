@echo off
setlocal
pushd "%~dp0..\." || exit /b 1
call "Backup-AIDriver.cmd"
set "rc=%errorlevel%"
popd
exit /b %rc%
