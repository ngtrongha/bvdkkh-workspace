@echo off
setlocal
cd /d "%~dp0"

echo [1/2] Dang tim trinh bien dich C# (csc.exe)...
set "CSC=C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" (
    echo [ERROR] Khong tim thay csc.exe x64 tren he thong!
    exit /b 1
)

set "OUT_EXE=%BVDKKH_OUT_EXE%"
if "%OUT_EXE%"=="" set "OUT_EXE=BVDKKH-Workspace-AutoInstall.exe"

set "CA_RES="
if not "%BVDKKH_EMBED_CA_DIR%"=="" (
    if exist "%BVDKKH_EMBED_CA_DIR%\bvdkkh-root-ca.crt" (
        if exist "%BVDKKH_EMBED_CA_DIR%\bvdkkh-root-ca.crt.sha256" (
            echo [INFO] Nhung Root CA noi bo tu %BVDKKH_EMBED_CA_DIR%
            set "CA_RES=/resource:"%BVDKKH_EMBED_CA_DIR%\bvdkkh-root-ca.crt",bvdkkh-root-ca.crt /resource:"%BVDKKH_EMBED_CA_DIR%\bvdkkh-root-ca.crt.sha256",bvdkkh-root-ca.crt.sha256"
        )
    )
)

echo [2/2] Dang bien dich %OUT_EXE% (Win10/11 x64)...
"%CSC%" /nologo /target:winexe /platform:x64 /optimize+ /win32icon:icon.ico /r:Microsoft.CSharp.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.ServiceProcess.dll /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll /win32manifest:app.manifest %CA_RES% /out:"%OUT_EXE%" Program.cs DeviceIdentity.cs InstalledServices.cs

if %ERRORLEVEL% equ 0 (
    echo [SUCCESS] Da tao thanh cong %OUT_EXE%
) else (
    echo [ERROR] Bien dich that bai!
    exit /b %ERRORLEVEL%
)
