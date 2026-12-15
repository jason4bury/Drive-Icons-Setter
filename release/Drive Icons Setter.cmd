@echo off
rem Drive Icons Setter - double-click to start it.
rem Each time, this makes (or refreshes) the Drive Icons Setter shortcut in this folder and in the Start menu,
rem then starts Drive Icons Setter from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Drive Icons Setter without a console window.
rem The execution-policy bypass applies to Drive Icons Setter's own run only; no Windows settings are changed.
rem If Drive Icons Setter doesn't open, run   "Drive Icons Setter.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Drive-Icons-Setter.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-DriveIconsSetterShortcut.ps1" -Launch
if errorlevel 1 pause
