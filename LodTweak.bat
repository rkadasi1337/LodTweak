@echo off
setlocal
rem Slovak LOD Tweak launcher - unblocks the app files (downloaded ZIP) and starts the app.
rem No arguments  -> GUI without a console window.
rem With arguments -> command line, e.g.  -Preset FireStrike  /  -Preview  /  -Restore  /  -Status
rem Works in the release layout (app\LodTweak.ps1) and in the source layout (LodTweak.ps1 + src\).

set "LT_DIR=%~dp0"
set "LT_PS1=%~dp0app\LodTweak.ps1"
if not exist "%LT_PS1%" set "LT_PS1=%~dp0LodTweak.ps1"
if not exist "%LT_PS1%" goto :missing
for %%F in ("%LT_PS1%") do set "LT_APP=%%~dpF"
if not exist "%LT_APP%src\LodTweak.Core.ps1" goto :missing

rem only our own files are unblocked (paths come in through env vars, so any folder name works)
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "foreach ($p in @($env:LT_PS1, (Join-Path $env:LT_APP 'src'))) { if (Test-Path -LiteralPath $p) { Get-ChildItem -LiteralPath $p -Recurse -File | Unblock-File } }" >nul 2>&1

if "%~1"=="" (
    start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%LT_PS1%"
    exit /b 0
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%LT_PS1%" %*
exit /b %errorlevel%

:missing
echo.
echo   Slovak LOD Tweak: the program files next to this .bat are missing.
echo   Extract the whole ZIP first (right-click the ZIP - Extract All...),
echo   then double-click the .bat inside the extracted folder.
echo.
pause
exit /b 1
