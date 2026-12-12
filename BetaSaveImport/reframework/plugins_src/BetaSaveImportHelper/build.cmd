@echo off
rem Builds BetaSaveImportHelper.dll and installs it to ..\..\plugins\
setlocal
cd /d "%~dp0"
if defined VSCMD_VER goto build
set "VCVARS="
for /d %%v in ("%ProgramFiles%\Microsoft Visual Studio\*") do for /d %%e in ("%%v\*") do if exist "%%e\VC\Auxiliary\Build\vcvars64.bat" set "VCVARS=%%e\VC\Auxiliary\Build\vcvars64.bat"
if not defined VCVARS (echo Visual Studio with C++ tools not found & exit /b 1)
set "PATH=%PATH%;%ProgramFiles(x86)%\Microsoft Visual Studio\Installer"
call "%VCVARS%" >nul || exit /b 1
:build
if not exist build mkdir build
cl /nologo /std:c++20 /EHsc /O2 /MT /W3 /utf-8 /DUNICODE /D_UNICODE /I. ^
   BetaSaveImportHelper.cpp /LD /Fo"build\\" /Fe"build\BetaSaveImportHelper.dll" ^
   /link ole32.lib shell32.lib advapi32.lib user32.lib uuid.lib || exit /b 1
if not exist ..\..\plugins mkdir ..\..\plugins
copy /y build\BetaSaveImportHelper.dll ..\..\plugins\BetaSaveImportHelper.dll >nul || (echo Built build\BetaSaveImportHelper.dll but could not install it: close the game and run build.cmd again. & exit /b 2)
echo installed ..\..\plugins\BetaSaveImportHelper.dll
