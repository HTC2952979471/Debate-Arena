@echo off
setlocal
pushd "%~dp0"
where py >nul 2>nul
if errorlevel 1 (
  python arena.py
) else (
  py -3 arena.py
)
if errorlevel 1 (
  echo Please check Python 3.9+ from https://www.python.org/downloads/windows/
  pause
)
popd
