@echo off
setlocal DisableDelayedExpansion
set "ADVISOR_POWERSHELL=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "ADVISOR_POWERSHELL=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
"%ADVISOR_POWERSHELL%" -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0app\AuctionTycoonAdvisor.ps1" %*
set "ADVISOR_EXIT=%errorlevel%"
if not "%ADVISOR_EXIT%"=="0" pause
exit /b %ADVISOR_EXIT%
