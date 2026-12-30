@echo off
setlocal
set "folder=%LOCALAPPDATA%\AI-Driver\telemetry"
if not exist "%folder%\" mkdir "%folder%"
if not exist "%folder%\" (
  echo Cannot open telemetry folder.
  pause
  exit /b 1
)
start "" "%folder%"
