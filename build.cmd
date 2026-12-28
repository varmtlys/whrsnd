@echo off
rem The version shown in the About menu comes from the git tag, "dev" without git.
git -C "%~dp0." describe --tags --always --dirty > "%~dp0version.txt" 2>nul || echo dev> "%~dp0version.txt"
%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /codepage:65001 /optimize /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll /target:winexe /win32icon:"%~dp0whrsnd.ico" /resource:"%~dp0tray-white.ico",tray-white.ico /resource:"%~dp0tray-black.ico",tray-black.ico /resource:"%~dp0lang\en.ini",en.ini /resource:"%~dp0version.txt",version.txt /out:"%~dp0whrsnd.exe" "%~dp0whrsnd.cs"
