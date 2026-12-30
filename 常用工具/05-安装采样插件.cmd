@echo off
setlocal
pushd "%~dp0..\probes" || exit /b 1
call "Install-DriverSense.cmd"
set "rc=%errorlevel%"
popd
exit /b %rc%
