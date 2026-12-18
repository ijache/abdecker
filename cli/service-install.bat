@echo off
rem Sets "abdecker serve" up as a Windows service and starts it. Run it again after
rem changing OPTIONS: the service takes them and restarts.
rem Needs administrator rights: right click, "Run as administrator".
setlocal
fltmc >nul 2>&1
if errorlevel 1 (
  echo This needs administrator rights: right click the file, "Run as administrator".
  echo Dazu sind Administratorrechte noetig: Rechtsklick, "Als Administrator ausfuehren".
  pause
  exit /b 1
)

rem Options of serve (abdecker help serve), e.g. set OPTIONS=--port 9000
set OPTIONS=
"%~dp0abdecker.exe" service install %OPTIONS%
