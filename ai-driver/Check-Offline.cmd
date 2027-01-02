@echo off
setlocal
rem Local-only smoke tests. No IDE, package manager, simulator or device access.
set "POWERSHELL_TELEMETRY_OPTOUT=1"
set "DOTNET_CLI_TELEMETRY_OPTOUT=1"
set "LUA=C:\texlive\2025\bin\windows\texlua.exe"
if not exist "%LUA%" (
  echo Missing TeX Live interpreter. No automatic fallback.
  exit /b 2
)
pushd "%~dp0" || exit /b 2
for %%T in (test_077 test_077_matrix test_076 test_075 test_074 test_073 test_072 test_071 test_070 test_0691 test_pit_069 test_069 test_version_metrics test_068 test_067 test_066 test_065 test_064 test_063 test_062 test_interval test_lap_clock test_pitwall test_panel) do (
  "%LUA%" --safer --nosocket "%%T.lua" check
  if errorlevel 1 (
    echo FAILED %%T
    popd
    exit /b 1
  )
)
popd
echo Offline smoke tests passed.
