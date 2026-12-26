[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
# Presence inspection only: no commands are executed, no version probes or
# network requests, and no installation, port binding or configuration changes.
@('node', 'codex', 'tailscale', 'cpolar', 'cloudflared', 'frpc', 'caddy') | ForEach-Object {
    $command = Get-Command $_ -ErrorAction SilentlyContinue | Select-Object -First 1
    [pscustomobject]@{ Tool = $_; FoundOnPath = [bool]$command; Path = if ($command) { $command.Source } else { '' } }
} | Format-Table -AutoSize
Write-Output 'Presence only. No software was started or installed; no network or firewall changes were made.'
