@echo off
rem Launch Open World Drive with the bundled Godot 4.8 editor (play mode).
setlocal
set "GODOT=%~dp0tools\Godot_v4.8-stable_win64.exe"
set "PROJECT=%~dp0godot_openworld_drive"

if not exist "%GODOT%" (
	echo Godot 4.8 was not found at:
	echo   %GODOT%
	echo.
	echo Put Godot_v4.8-stable_win64.exe in the tools folder.
	pause
	exit /b 1
)

start "" "%GODOT%" --path "%PROJECT%"
endlocal
