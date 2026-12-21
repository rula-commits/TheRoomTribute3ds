@echo off
cd /d "%~dp0"
if not exist "tools\python\pythonw.exe" (
  echo Extract the whole zip first, then run Build.bat again.
  pause
  exit /b 1
)
start "" "tools\python\pythonw.exe" -X utf8 "window.py"
