@echo off
rem Needs Visual Studio or its Build Tools with the C++ x64 component (ml64, rc, link).
rem The version comes from the first argument or the git tag, "dev" without git.
setlocal
cd /d "%~dp0"
set "VER=%~1"
if not defined VER for /f %%v in ('git describe --tags --always --dirty 2^>nul') do set "VER=%%v"
if not defined VER set "VER=dev"
>version.txt echo %VER%-asm

set "VS="
for /f "usebackq delims=" %%i in (`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "VS=%%i"
if not defined VS echo Visual Studio C++ x64 tools not found& exit /b 1
call "%VS%\VC\Auxiliary\Build\vcvars64.bat" >nul 2>&1 || exit /b 1

rc /nologo /fo whrsnd.res whrsnd.rc || exit /b 1
ml64 /nologo /c /Fo whrsnd.obj whrsnd.asm || exit /b 1
link /nologo /subsystem:windows /entry:start /manifest:no /stack:1048576,65536 /out:whrsnd.exe whrsnd.obj whrsnd.res || exit /b 1
