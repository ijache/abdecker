@echo off
rem Stops and removes the Windows service "abdecker".
rem Needs administrator rights: right click, "Run as administrator".
setlocal
fltmc >nul 2>&1
if errorlevel 1 (
  echo This needs administrator rights: right click the file, "Run as administrator".
  echo Dazu sind Administratorrechte noetig: Rechtsklick, "Als Administrator ausfuehren".
  pause
  exit /b 1
)

"%~dp0abdecker.exe" service uninstall
