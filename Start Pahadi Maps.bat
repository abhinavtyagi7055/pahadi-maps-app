@echo off
setlocal
title Pahadi Maps

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0run.ps1"
set "exitCode=%ERRORLEVEL%"

if not "%exitCode%"=="0" (
  echo.
  echo Pahadi Maps could not start. Review the error above.
  pause
)

exit /b %exitCode%
