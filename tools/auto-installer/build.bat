@echo off
setlocal
cd /d "%~dp0"

echo [1/2] Dang tim trinh bien dich C# (csc.exe)...
set "CSC=C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" (
    echo [ERROR] Khong tim thay csc.exe x64 tren he thong!
    exit /b 1
)

echo [2/2] Dang bien dich BVDKKH-Workspace-AutoInstall.exe (Win10/11 x64)...
"%CSC%" /nologo /target:winexe /platform:x64 /optimize+ /win32icon:icon.ico /r:Microsoft.CSharp.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.ServiceProcess.dll /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll /win32manifest:app.manifest /out:BVDKKH-Workspace-AutoInstall.exe Program.cs DeviceIdentity.cs InstalledServices.cs

if %ERRORLEVEL% equ 0 (
    echo [SUCCESS] Da tao thanh cong BVDKKH-Workspace-AutoInstall.exe
) else (
    echo [ERROR] Bien dich that bai!
    exit /b %ERRORLEVEL%
)
