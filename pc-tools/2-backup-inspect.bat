@echo off
"%SystemRoot%\System32\chcp.com" 65001 >nul
set "TOOL_DIR=%~dp0"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -Command "Invoke-Expression ([System.IO.File]::ReadAllText((Join-Path $env:TOOL_DIR 'scripts\backup-inspect.ps1'), [System.Text.Encoding]::UTF8))"
pause
