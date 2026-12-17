@echo off
rem Flash Games Player - double-click to start it.
rem Each time, this makes (or refreshes) the Flash Games Player shortcut in this folder and in the Start menu,
rem then starts Flash Games Player from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Flash Games Player without a console window.
rem The execution-policy bypass applies to Flash Games Player's own run only; no Windows settings are changed.
rem If Flash Games Player doesn't open, run   "Flash Games Player.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Flash-Games-Player.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-FlashGamesPlayerShortcut.ps1" -Launch
if errorlevel 1 pause
