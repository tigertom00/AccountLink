@echo off
cd /d "%~dp0"
set PY=py -3
py -3 --version >nul 2>&1 || set PY=python
%PY% --version >nul 2>&1
if errorlevel 1 (
  echo Python is needed. Get it from https://www.python.org/downloads/ and run this again.
  pause
  exit /b 1
)
%PY% account_link.py install
pause
