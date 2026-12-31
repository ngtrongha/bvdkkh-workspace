#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Configures internal hospital domain resolution (workspace.bvdkkh.local -> 10.0.2.209)
    and optionally trusts the verified Internal Root CA and configures CoreDNS on Windows workstations.
#>
param(
    [string]$ServerIp = "10.0.2.209",
    [string]$Domain = "workspace.bvdkkh.local",
    [string]$CaCertPath = "",
    [string]$ExpectedCaSha256 = "",
    [switch]$ConfigureDns,
    [string[]]$FallbackDns = @("8.8.8.8", "8.8.4.4")
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$ManagedMarker = "# BVDKKH-Workspace-Managed"

function Test-PrivateLanIpv4 {
    param([string]$IpText)
    $parsed = $null
    if (-not [System.Net.IPAddress]::TryParse($IpText, [ref]$parsed)) { return $false }
    if ($parsed.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) { return $false }
    $b = $parsed.GetAddressBytes()
    if ($b.Length -ne 4) { return $false }
    return ($b[0] -eq 10) -or ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) -or ($b[0] -eq 192 -and $b[1] -eq 168)
}

function Test-ConstantTimeHexEquals {
    param([string]$ExpectedHex, [string]$ActualHex)
    if ([string]::IsNullOrEmpty($ExpectedHex) -or [string]::IsNullOrEmpty($ActualHex)) { return $false }
    $e = $ExpectedHex.ToLowerInvariant()
    $a = $ActualHex.ToLowerInvariant()
    if ($e.Length -ne 64 -or $a.Length -ne 64) { return $false }
    $diff = 0
    for ($i = 0; $i -lt 64; $i++) {
        $diff = $diff -bor ([int][char]$e[$i] -bxor [int][char]$a[$i])
    }
    return $diff -eq 0
}

function Extract-ExpectedSha256 {
    param([string]$ManifestPath, [string]$CertFileName)
    foreach ($raw in (Get-Content -LiteralPath $ManifestPath -Encoding UTF8)) {
        $line = if ($null -eq $raw) { "" } else { $raw.Trim() }
        if ($line.Length -eq 0 -or $line.StartsWith("#")) { continue }
        if ($line -match '^([0-9a-fA-F]{64})$') {
            return $Matches[1].ToLowerInvariant()
        }
        if ($line -match '^([0-9a-fA-F]{64})\s+[*]?(.+)$') {
            $entryName = [System.IO.Path]::GetFileName($Matches[2].Trim())
            if ([string]::Equals($entryName, $CertFileName, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $Matches[1].ToLowerInvariant()
            }
        }
    }
    return $null
}

# 1. Fail-closed validation for IP and domain
if (-not (Test-PrivateLanIpv4 $ServerIp)) {
    throw "Invalid ServerIp '$ServerIp': must be an RFC1918 private IPv4 address."
}
$Domain = $Domain.Trim().ToLowerInvariant()
if ($Domain -match '[\r\n\s]' -or $Domain -notmatch '^([a-z0-9-]+\.)*bvdkkh\.local$') {
    throw "Invalid Domain '$Domain': only *.bvdkkh.local internal domains are allowed."
}

# 2. Optional Root CA trust installation (fail-closed SHA-256 verification)
if (-not [string]::IsNullOrWhiteSpace($CaCertPath)) {
    if (-not (Test-Path -LiteralPath $CaCertPath)) {
        throw "Root CA certificate not found: $CaCertPath"
    }
    $resolvedCa = (Resolve-Path -LiteralPath $CaCertPath).Path
    $caFileName = [System.IO.Path]::GetFileName($resolvedCa)
    $expected = $ExpectedCaSha256.Trim()
    if ([string]::IsNullOrWhiteSpace($expected)) {
        $sidecar = "$resolvedCa.sha256"
        if (-not (Test-Path -LiteralPath $sidecar)) {
            throw "Missing SHA-256 verification: pass -ExpectedCaSha256 or place '$sidecar' next to the certificate."
        }
        $expected = Extract-ExpectedSha256 -ManifestPath $sidecar -CertFileName $caFileName
    }
    if ([string]::IsNullOrWhiteSpace($expected)) {
        throw "Could not extract valid SHA-256 checksum for '$caFileName'."
    }
    $actual = (Get-FileHash -LiteralPath $resolvedCa -Algorithm SHA256).Hash.ToLowerInvariant()
    if (-not (Test-ConstantTimeHexEquals -ExpectedHex $expected -ActualHex $actual)) {
        throw "Root CA SHA-256 mismatch! expected=$expected actual=$actual"
    }
    $imported = Import-Certificate -FilePath $resolvedCa -CertStoreLocation "Cert:\LocalMachine\Root"
    Write-Output "Trusted Root CA installed: $($imported.Subject) (Thumbprint: $($imported.Thumbprint))"
}

# 3. Idempotently update Windows hosts file (UTF-8 without BOM)
$hostsPath = Join-Path $env:SystemRoot "System32\drivers\etc\hosts"
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$existingLines = @()
if (Test-Path -LiteralPath $hostsPath) {
    $rawContent = [System.IO.File]::ReadAllText($hostsPath, $utf8NoBom)
    if ($rawContent.Length -gt 0) {
        $existingLines = $rawContent -split "\r?\n"
    }
}
$kept = New-Object System.Collections.Generic.List[string]
foreach ($line in $existingLines) {
    if ($line.IndexOf($ManagedMarker, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
        continue
    }
    $kept.Add($line)
}
while ($kept.Count -gt 0 -and [string]::IsNullOrWhiteSpace($kept[$kept.Count - 1])) {
    $kept.RemoveAt($kept.Count - 1)
}
$kept.Add("$ServerIp $Domain $ManagedMarker")
$newContent = ($kept -join "`r`n") + "`r`n"
[System.IO.File]::WriteAllText($hostsPath, $newContent, $utf8NoBom)
Write-Output "Updated hosts file: $ServerIp $Domain"

# 4. Optional DNS server configuration on active physical adapters
if ($ConfigureDns) {
    $dnsList = @($ServerIp)
    foreach ($fb in $FallbackDns) {
        if (-not [string]::IsNullOrWhiteSpace($fb)) {
            $dnsList += $fb.Trim()
        }
    }
    $adapters = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.HardwareInterface }
    foreach ($adapter in $adapters) {
        Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses $dnsList
        Write-Output "Configured DNS on '$($adapter.Name)' -> $($dnsList -join ', ')"
    }
}

# 5. Flush DNS cache and verify resolution
Clear-DnsClientCache
$resolved = Resolve-DnsName -Name $Domain -Type A -ErrorAction Stop | Select-Object -First 1 -ExpandProperty IPAddress
Write-Output "Verified DNS resolution: $Domain -> $resolved"
