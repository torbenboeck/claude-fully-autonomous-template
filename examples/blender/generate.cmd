@echo off
REM generate.cmd — find blender.exe and run viking_lord.py to produce viking_lord.glb
REM Usage: double-click, or run from a terminal in this folder.
setlocal enabledelayedexpansion

set "SCRIPT=%~dp0viking_lord.py"
set "BLENDER="

REM 1) Already on PATH?
where blender >nul 2>nul && set "BLENDER=blender"

REM 2) Common install locations (newest first). Adjust if yours differs.
if not defined BLENDER (
  for %%P in (
    "D:\Program Files\Blender Foundation\Blender 5.1"
    "C:\Program Files (x86)\Blender Foundation"
  ) do (
    if exist "%%~P" (
      for /f "delims=" %%D in ('dir /b /ad /o-n "%%~P\Blender*" 2^>nul') do (
        if not defined BLENDER if exist "%%~P\%%D\blender.exe" set "BLENDER=%%~P\%%D\blender.exe"
      )
    )
  )
)

REM 3) Steam install fallback
if not defined BLENDER if exist "C:\Program Files (x86)\Steam\steamapps\common\Blender\blender.exe" set "BLENDER=C:\Program Files (x86)\Steam\steamapps\common\Blender\blender.exe"

if not defined BLENDER (
  echo Could not find blender.exe automatically.
  echo Install Blender from https://www.blender.org/download/ or run manually:
  echo   "C:\path\to\blender.exe" --background --python "%SCRIPT%"
  exit /b 1
)

echo Using Blender: !BLENDER!
"!BLENDER!" --background --python "%SCRIPT%"
echo.
echo Done. Look for viking_lord.glb and viking_lord_preview.png in this folder.
endlocal
