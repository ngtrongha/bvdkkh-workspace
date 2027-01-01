# Packages BVDKKH Workspace Windows 10/11 x64 release archive, SHA256SUMS.txt, and LAN latest.json manifest.
param(
    [Parameter(Mandatory = $true)]
    [string]$Version,
    [int]$BuildNumber = 1,
    [string]$RepoRoot = "",
    [string]$OutputDir = "",
    [string]$RootCaPath = "",
    [string]$SigningKeyEnv = "RELEASE_SIGNING_PRIVATE_KEY_B64",
    [switch]$RequireSignature
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
}

if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    $OutputDir = Join-Path $RepoRoot "dist\windows-x64"
}

$hostExe = Join-Path $RepoRoot "target\release\workspace-host.exe"
$flutterDir = Join-Path $RepoRoot "apps\client\build\windows\x64\runner\Release"
$installerExe = Join-Path $RepoRoot "tools\auto-installer\BVDKKH-Workspace-AutoInstall.exe"

foreach ($required in @($hostExe, $flutterDir, $installerExe)) {
    if (-not (Test-Path -LiteralPath $required)) {
        throw "Missing required build artifact: $required"
    }
}

$clientExe = Join-Path $flutterDir "BVDKKH-Workspace.exe"
if (-not (Test-Path -LiteralPath $clientExe)) {
    throw "Missing required client executable: $clientExe"
}
$expectedClientVer = "$Version+$BuildNumber"
$clientVer = [string](Get-Item -LiteralPath $clientExe).VersionInfo.ProductVersion
if (-not [string]::IsNullOrWhiteSpace($clientVer) -and $clientVer.Trim() -ne $expectedClientVer) {
    throw "Client version mismatch: BVDKKH-Workspace.exe ProductVersion is '$clientVer', expected '$expectedClientVer'. Rebuild Flutter with: flutter build windows --release --build-name=$Version --build-number=$BuildNumber --dart-define=APP_VERSION=$Version --dart-define=APP_BUILD_NUMBER=$BuildNumber"
}
$hostVer = [string](Get-Item -LiteralPath $hostExe).VersionInfo.ProductVersion
if (-not [string]::IsNullOrWhiteSpace($hostVer) -and $hostVer.Trim() -ne $Version) {
    throw "Host version mismatch: workspace-host.exe ProductVersion is '$hostVer', expected '$Version'. Sync Cargo.toml [workspace.package] version to '$Version' and rebuild workspace-host.exe."
}

$stageDir = Join-Path $OutputDir "stage"
if (Test-Path -LiteralPath $stageDir) {
    Remove-Item -LiteralPath $stageDir -Recurse -Force
}
New-Item -ItemType Directory -Force -Path $stageDir | Out-Null
New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null

Copy-Item -Path (Join-Path $flutterDir "*") -Destination $stageDir -Recurse -Force
Copy-Item -LiteralPath $hostExe -Destination (Join-Path $stageDir "workspace-host.exe") -Force

# Ensure matching MSVC x64 CRT DLLs are bundled app-locally for clean Windows 10 machines.
$requiredCrtDlls = @("msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll")
$missingCrt = @($requiredCrtDlls | Where-Object { -not (Test-Path -LiteralPath (Join-Path $stageDir $_)) })
if ($missingCrt.Count -gt 0) {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (Test-Path -LiteralPath $vswhere) {
        $vsPath = (& $vswhere -latest -products * -property installationPath | Select-Object -First 1)
        if (-not [string]::IsNullOrWhiteSpace($vsPath)) {
            $crtRoot = Join-Path $vsPath "VC\Redist\MSVC"
            if (Test-Path -LiteralPath $crtRoot) {
                $crtDir = Get-ChildItem -LiteralPath $crtRoot -Directory -ErrorAction SilentlyContinue |
                    Sort-Object Name -Descending |
                    ForEach-Object {
                        Get-ChildItem -LiteralPath (Join-Path $_.FullName "x64") -Directory -Filter "Microsoft.VC14*.CRT" -ErrorAction SilentlyContinue
                    } |
                    Where-Object { $_.FullName -notmatch '\\onecore\\' } |
                    Select-Object -First 1
                if ($null -ne $crtDir) {
                    Get-ChildItem -LiteralPath $crtDir.FullName -File -Filter "*.dll" | ForEach-Object {
                        Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $stageDir $_.Name) -Force
                    }
                    Write-Output "Bundled MSVC x64 CRT DLLs from $($crtDir.FullName)"
                }
            }
        }
    }
}
foreach ($dll in $requiredCrtDlls) {
    if (-not (Test-Path -LiteralPath (Join-Path $stageDir $dll))) {
        throw "Missing required MSVC x64 CRT redistributable DLL in release package: $dll"
    }
}

$iconSrc = Join-Path $RepoRoot "tools\auto-installer\icon.ico"
if (Test-Path -LiteralPath $iconSrc) {
    $assetsDir = Join-Path $stageDir "assets"
    New-Item -ItemType Directory -Force -Path $assetsDir | Out-Null
    Copy-Item -LiteralPath $iconSrc -Destination (Join-Path $assetsDir "icon.ico") -Force
}

$zipName = "bvdkkh-workspace-win10-x64.zip"
$zipPath = Join-Path $OutputDir $zipName
if (Test-Path -LiteralPath $zipPath) {
    Remove-Item -LiteralPath $zipPath -Force
}
Compress-Archive -Path (Join-Path $stageDir "*") -DestinationPath $zipPath -CompressionLevel Optimal
Remove-Item -LiteralPath $stageDir -Recurse -Force

$zipHash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
$zipSize = (Get-Item -LiteralPath $zipPath).Length

Copy-Item -LiteralPath $installerExe -Destination (Join-Path $OutputDir "BVDKKH-Workspace-AutoInstall.exe") -Force
$instHash = (Get-FileHash -LiteralPath (Join-Path $OutputDir "BVDKKH-Workspace-AutoInstall.exe") -Algorithm SHA256).Hash.ToLowerInvariant()

$sums = @(
    "$zipHash  $zipName",
    "$instHash  BVDKKH-Workspace-AutoInstall.exe"
)

$signerSrc = Join-Path $RepoRoot "target\release\release-signer.exe"
$signerDest = Join-Path $OutputDir "release-signer.exe"
if (Test-Path -LiteralPath $signerSrc) {
    Copy-Item -LiteralPath $signerSrc -Destination $signerDest -Force
    $signerHash = (Get-FileHash -LiteralPath $signerDest -Algorithm SHA256).Hash.ToLowerInvariant()
    $sums += "$signerHash  release-signer.exe"
}

if (-not [string]::IsNullOrWhiteSpace($RootCaPath) -and (Test-Path -LiteralPath $RootCaPath)) {
    $caDest = Join-Path $OutputDir "bvdkkh-root-ca.crt"
    Copy-Item -LiteralPath $RootCaPath -Destination $caDest -Force
    $caHash = (Get-FileHash -LiteralPath $caDest -Algorithm SHA256).Hash.ToLowerInvariant()
    $sums += "$caHash  bvdkkh-root-ca.crt"
    Set-Content -LiteralPath "$caDest.sha256" -Value "$caHash  bvdkkh-root-ca.crt" -Encoding ASCII
}

Set-Content -LiteralPath (Join-Path $OutputDir "SHA256SUMS.txt") -Value $sums -Encoding ASCII

$manifestPath = Join-Path $OutputDir "latest.json"
$manifest = @{
    version      = $Version
    build_number = $BuildNumber
    tag          = "v$Version"
    published_at = (Get-Date).ToUniversalTime().ToString("o")
    artifacts    = @{
        windows_zip = @{
            filename   = $zipName
            url        = "/api/v1/releases/download/$zipName"
            sha256     = $zipHash
            size_bytes = $zipSize
        }
    }
} | ConvertTo-Json -Depth 5

[System.IO.File]::WriteAllText($manifestPath, $manifest, [System.Text.UTF8Encoding]::new($false))

$signingKeyVal = [Environment]::GetEnvironmentVariable($SigningKeyEnv)
if ($RequireSignature -or (-not [string]::IsNullOrWhiteSpace($signingKeyVal))) {
    if ([string]::IsNullOrWhiteSpace($signingKeyVal)) {
        throw "RequireSignature set, but env var '$SigningKeyEnv' is empty."
    }
    if (-not (Test-Path -LiteralPath $signerDest)) {
        throw "Missing release-signer.exe at $signerDest (run cargo build --release -p workspace-crypto --bin release-signer)."
    }
    & $signerDest sign --manifest $manifestPath --key-env $SigningKeyEnv
    if ($LASTEXITCODE -ne 0) {
        throw "release-signer failed to sign $manifestPath"
    }
}

Write-Output "Packaged $zipPath ($zipSize bytes, sha256=$zipHash)"
