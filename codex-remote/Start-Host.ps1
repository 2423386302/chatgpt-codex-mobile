[CmdletBinding()]
param(
    [string]$PublicOrigin,
    [ValidateRange(1024,65535)][int]$Port = 8787,
    [string]$ListenAddress = '127.0.0.1',
    [string]$Certificate,
    [string]$PrivateKey,
    [string]$WorkspaceRoot,
    [string[]]$SkillRoot,
    [string]$ProxySocket
)
$ErrorActionPreference = 'Stop'
$node = Get-Command node -ErrorAction SilentlyContinue
if (-not $node) {
    $runtimes = Get-AppxPackage -Name 'OpenAI.CodexPrimaryRuntime*' -ErrorAction SilentlyContinue
    foreach ($runtime in $runtimes) {
        $found = Get-ChildItem -LiteralPath $runtime.InstallLocation -Filter node.exe -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($found) { $node = @{ Source = $found.FullName }; break }
    }
}
if (-not $node) { throw 'Node.js 24+ was not found. Install Node.js 24 LTS, then run this script again.' }
$nodeVersion = & $node.Source --version
if ([int]($nodeVersion.TrimStart('v').Split('.')[0]) -lt 24) { throw 'Node.js 24 or newer is required.' }
if (-not $env:CODEX_COMMAND) {
    $codex = Get-Command codex.exe -ErrorAction SilentlyContinue
    if ($codex) { $env:CODEX_COMMAND = $codex.Source }
    else {
        $package = Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($package) {
            $candidate = Join-Path $package.InstallLocation 'app\resources\codex.exe'
            if (Test-Path -LiteralPath $candidate) { $env:CODEX_COMMAND = $candidate }
        }
    }
}
if ($PublicOrigin) { $env:PUBLIC_ORIGIN = $PublicOrigin }
if (-not $env:PUBLIC_ORIGIN) {
    Write-Host 'Enter the exact HTTPS address of your own gateway (for example, your Tailscale Serve URL).'
    $env:PUBLIC_ORIGIN = Read-Host 'HTTPS origin'
}
$uri = [Uri]$env:PUBLIC_ORIGIN
if (-not $uri.IsAbsoluteUri -or $uri.Scheme -ne 'https' -or $uri.UserInfo -or $uri.Query -or $uri.Fragment -or $uri.AbsolutePath -ne '/') {
    throw 'Use an exact HTTPS origin without a username, path, query or fragment.'
}
$env:PUBLIC_ORIGIN = $uri.GetLeftPart([UriPartial]::Authority)
$env:BIND_HOST = $ListenAddress
$env:PORT = [string]$Port
if ($Certificate -xor $PrivateKey) { throw 'Provide both -Certificate and -PrivateKey.' }
if ($Certificate) {
    $env:TLS_CERT = (Resolve-Path -LiteralPath $Certificate).Path
    $env:TLS_KEY = (Resolve-Path -LiteralPath $PrivateKey).Path
}
if ($WorkspaceRoot) {
    if (-not (Test-Path -LiteralPath $WorkspaceRoot -PathType Container)) { throw 'WorkspaceRoot must be an existing directory.' }
    $env:WORKSPACE_ROOT = (Resolve-Path -LiteralPath $WorkspaceRoot).Path
}
if ($SkillRoot) {
    $env:CODEX_REMOTE_SKILL_ROOTS = (@(foreach ($folder in $SkillRoot) {
        if (-not (Test-Path -LiteralPath $folder -PathType Container)) { throw 'SkillRoot must be an existing directory.' }
        (Resolve-Path -LiteralPath $folder).Path
    }) -join [IO.Path]::PathSeparator)
}
if ($ProxySocket) { $env:CODEX_PROXY_SOCKET = $ProxySocket }
Write-Host 'ChatGPT Remote: local Codex companion. Keep this window open; Ctrl+C stops the bridge.'
Write-Host 'This does not connect ordinary ChatGPT cloud chats. Stop the desktop turn before taking over the same thread.'
& $node.Source (Join-Path $PSScriptRoot 'host\src\main.mjs')
exit $LASTEXITCODE
