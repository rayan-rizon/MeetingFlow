@echo off
setlocal
echo Starting MeetingFlow Windows...
echo Project directory: %~dp0windows\MeetingFlow.Windows

cd /d "%~dp0windows\MeetingFlow.Windows"

:: Check if the executable exists
set EXE_PATH=bin\Debug\net8.0-windows10.0.19041.0\MeetingFlow.Windows.exe
if not exist "%EXE_PATH%" (
    echo Building application...
    dotnet build
)

if not exist "%EXE_PATH%" (
    echo.
    echo ERROR: Could not find or build the application.
    pause
    exit /b 1
)

echo Launching application...
start "" "%EXE_PATH%"

echo Application is launching in the background.
echo Check %APPDATA%\MeetingFlow\app.log if it fails to appear.
timeout /t 5
