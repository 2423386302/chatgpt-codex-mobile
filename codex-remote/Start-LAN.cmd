@echo off
setlocal
set "LAN_PWSH="
rem Query the installed desktop runtime, then run the script in PowerShell 7.
for /f "delims=" %%I in ('%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoLogo -NoProfile -NonInteractive -Command "foreach ($pkg in (Get-AppxPackage -Name 'OpenAI.CodexPrimaryRuntime*')) { $exe = Join-Path $pkg.InstallLocation 'dependencies\native\powershell\pwsh.exe'; if (Test-Path -LiteralPath $exe) { $exe; break } }"') do set "LAN_PWSH=%%I"
if not defined LAN_PWSH if exist "%ProgramFiles%\PowerShell\7\pwsh.exe" set "LAN_PWSH=%ProgramFiles%\PowerShell\7\pwsh.exe"
if not defined LAN_PWSH (
    echo Install Codex Desktop or Microsoft PowerShell 7.4 or later.
    if "%~1"=="" pause
    exit /b 1
)
pushd "%~dp0" || exit /b 1
"%LAN_PWSH%" -NoLogo -NoProfile -File "%~dp0Start-LAN.ps1" %*
set "LAN_RESULT=%ERRORLEVEL%"
popd
if not "%LAN_RESULT%"=="0" if "%~1"=="" pause
exit /b %LAN_RESULT%
