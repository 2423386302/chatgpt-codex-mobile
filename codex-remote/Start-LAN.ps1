#requires -Version 7.4
using namespace System.Security.Cryptography
using namespace System.Security.Cryptography.X509Certificates
using namespace System.Security.AccessControl
using namespace System.Security.Principal
using namespace System.IO

[CmdletBinding()]
param(
    [string] $Address,
    [ValidateRange(1024,65535)][int] $Port = 8787,
    [switch] $CheckOnly
)
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'Start-LAN requires Windows.' }

function Select-LanAddress {
    $routes = @(Get-NetRoute -AddressFamily IPv4 -PolicyStore ActiveStore |
        Where-Object { $_.DestinationPrefix -eq '0.0.0.0/0' -and $_.State -eq 'Alive' })
    $adapters = @(Get-NetAdapter -Physical | Where-Object {
        $_.Status -eq 'Up' -and $_.HardwareInterface -and -not $_.Virtual -and
        $_.InterfaceType -in 6,71 -and
        "$($_.Name) $($_.InterfaceDescription)" -notmatch '(?i)virtual|vpn|tap-windows|wintun|wireguard|loopback|hyper-v|tunnel|zerotier|tailscale'
    })
    $candidates = foreach ($ip in (Get-NetIPAddress -AddressFamily IPv4 -Type Unicast -AddressState Preferred)) {
        if ($ip.SkipAsSource -or $ip.PrefixLength -gt 30) { continue }
        if ($Address -and $Address -ne $ip.IPAddress) { continue }
        if ($ip.IPAddress -notmatch '^(10\.|172\.(1[6-9]|2[0-9]|3[01])\.|192\.168\.)') { continue }
        $adapter = $adapters | Where-Object ifIndex -eq $ip.InterfaceIndex | Select-Object -First 1
        if (-not $adapter) { continue }
        $route = $routes | Where-Object ifIndex -eq $ip.InterfaceIndex |
            Sort-Object { $_.RouteMetric + $_.InterfaceMetric } | Select-Object -First 1
        # Only a manual selection can use a directly attached LAN with no gateway.
        if (-not $route -and -not $Address) { continue }
        [pscustomobject]@{
            IP = $ip.IPAddress
            Prefix = [int]$ip.PrefixLength
            Name = $adapter.Name
            Metric = [long]$route.RouteMetric + [long]$route.InterfaceMetric
            Wired = $adapter.InterfaceType -ne 71
        }
    }
    $choice = $candidates | Sort-Object Metric,Wired,IP | Select-Object -First 1
    if (-not $choice) { throw '未找到可用的物理局域网网卡。请连接家庭 Wi-Fi 或以太网，或用 -Address 指定本机物理网卡的私有 IPv4 地址。' }
    return $choice
}

# Fail closed if an old folder/file is a link or grants other accounts access.
function Assert-PrivatePath([string] $Path) {
    $item = Get-Item -Force -LiteralPath $Path
    if ($item.Attributes -band [FileAttributes]::ReparsePoint) { throw 'The LAN certificate path cannot contain a link.' }
    $acl = Get-Acl -LiteralPath $Path
    $rules = @($acl.GetAccessRules($true,$true,[SecurityIdentifier]))
    if ($acl.GetOwner([SecurityIdentifier]) -ne $sid -or
        $rules.Count -ne 1 -or $rules[0].IdentityReference -ne $sid -or
        $rules[0].AccessControlType -ne 'Allow') {
        throw 'The LAN certificate directory and files must be private to the current user.'
    }
}

function Get-PrivateFolder {
    $acl = [DirectorySecurity]::new()
    $acl.SetOwner($sid)
    $acl.SetAccessRuleProtection($true,$false)
    $acl.AddAccessRule([FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
    $path = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
    foreach ($name in 'CodexRemote','lan') {
        $path = Join-Path $path $name
        if (-not [Directory]::Exists($path)) {
            [FileSystemAclExtensions]::Create([DirectoryInfo]::new($path),$acl)
        }
        Assert-PrivatePath $path
    }
    return $path
}

function Get-CertificatePin([string] $CertFile, [string] $KeyFile) {
    foreach ($file in $CertFile,$KeyFile) {
        if (-not [File]::Exists($file)) { return }
        Assert-PrivatePath $file
    }
    $cert = $null
    try {
        # Loading the key with the leaf checks that they are a matching pair.
        $cert = [X509Certificate2]::CreateFromPemFile($CertFile,$KeyFile)
        $now = [DateTime]::UtcNow
        if (-not $cert.HasPrivateKey -or $cert.NotBefore.ToUniversalTime() -gt $now -or
            $cert.NotAfter.ToUniversalTime() -lt $now.AddDays(7) -or
            ($cert.NotAfter.ToUniversalTime() - $cert.NotBefore.ToUniversalTime()).TotalDays -gt 365 -or
            -not $cert.MatchesHostname($lan.IP,$false,$false) -or
            $cert.Extensions['2.5.29.19'].CertificateAuthority -ne $false -or
            $cert.Extensions['2.5.29.37'].EnhancedKeyUsages.Value -notcontains '1.3.6.1.5.5.7.3.1') { return }
        return $cert.GetCertHashString([HashAlgorithmName]::SHA256).ToLowerInvariant()
    } catch [CryptographicException] {
        return
    } finally {
        if ($cert) { $cert.Dispose() }
    }
}

function Write-PrivatePem([string] $Path, [string] $Value) {
    $acl = [FileSecurity]::new()
    $acl.SetOwner($sid)
    $acl.SetAccessRuleProtection($true,$false)
    $acl.AddAccessRule([FileSystemAccessRule]::new($sid,'FullControl','Allow'))
    $stream = [FileSystemAclExtensions]::Create([FileInfo]::new($Path),'CreateNew','Write','None',4096,'None',$acl)
    try {
        $stream.Write([Text.Encoding]::ASCII.GetBytes($Value))
    } finally { $stream.Dispose() }
}

function New-LanCertificate {
    $key = [RSA]::Create(2048)
    $leaf = $null
    try {
        $request = [CertificateRequest]::new('CN=Codex Remote LAN',$key,[HashAlgorithmName]::SHA256,[RSASignaturePadding]::Pkcs1)
        $san = [SubjectAlternativeNameBuilder]::new()
        $san.AddIpAddress([Net.IPAddress]::Parse($lan.IP))
        $request.CertificateExtensions.Add($san.Build())
        $request.CertificateExtensions.Add([X509BasicConstraintsExtension]::new($false,$false,0,$true))
        $request.CertificateExtensions.Add([X509KeyUsageExtension]::new([X509KeyUsageFlags]::DigitalSignature,$true))
        $eku = [OidCollection]::new()
        [void]$eku.Add([Oid]::new('1.3.6.1.5.5.7.3.1'))
        $request.CertificateExtensions.Add([X509EnhancedKeyUsageExtension]::new($eku,$false))
        $now = [DateTimeOffset]::UtcNow
        $leaf = $request.CreateSelfSigned($now.AddMinutes(-5),$now.AddDays(364))
        $batch = [Guid]::NewGuid().ToString('N')
        $tempCert = "$certPath.$batch"
        $tempKey = "$keyPath.$batch"
        Write-PrivatePem $tempCert $leaf.ExportCertificatePem()
        Write-PrivatePem $tempKey $key.ExportPkcs8PrivateKeyPem()
        if ((Get-CertificatePin $tempCert $tempKey) -ne $leaf.GetCertHashString([HashAlgorithmName]::SHA256)) {
            throw 'New certificate did not pass verification.'
        }
        foreach ($file in $keyPath,$certPath) {
            if ([File]::Exists($file)) {
                Assert-PrivatePath $file
                [File]::Replace("$file.$batch",$file,"$file.previous")
            } else {
                [File]::Move("$file.$batch",$file)
            }
        }
    } finally {
        if ($leaf) { $leaf.Dispose() }
        $key.Dispose()
        if ($tempKey -and [File]::Exists($tempKey)) { [File]::Delete($tempKey) }
        if ($tempCert -and [File]::Exists($tempCert)) { [File]::Delete($tempCert) }
    }
}

$lan = Select-LanAddress
$sid = [WindowsIdentity]::GetCurrent().User
$dir = Get-PrivateFolder
$certPath = Join-Path $dir 'server.crt'
$keyPath = Join-Path $dir 'server.key'
$lock = [File]::Open((Join-Path $dir 'prepare.lock'),'OpenOrCreate','ReadWrite','None')
try {
    $pin = Get-CertificatePin $certPath $keyPath
    $reused = [bool]$pin
    if (-not $pin) {
        New-LanCertificate
        $pin = Get-CertificatePin $certPath $keyPath
    }
    if ($pin -notmatch '^[a-f0-9]{64}$' -or -not $pin) { throw 'LAN certificate verification failed.' }
} finally { $lock.Dispose() }

Write-Host "局域网：$($lan.Name)  $($lan.IP)/$($lan.Prefix)  端口 $Port"
if ($CheckOnly) {
    Write-Host "PASS: LAN TLS; matching IP SAN, serverAuth, private ACL, SHA-256, reused=$reused. No listener started."
    return
}

$env:CODEX_LAN_PIN = $pin
$env:CODEX_LAN_PREFIX = [string]$lan.Prefix
Write-Host '请让手机和电脑连接同一可信局域网。用 App 内的“扫描电脑配对二维码”配对，请勿分享二维码。'
Write-Host "证书指纹 SHA-256：$pin"
& (Join-Path $PSScriptRoot 'Start-Host.ps1') -PublicOrigin "https://$($lan.IP):$Port" -Port $Port -ListenAddress $lan.IP -Certificate $certPath -PrivateKey $keyPath
exit $LASTEXITCODE
