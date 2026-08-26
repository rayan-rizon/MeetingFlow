param(
    [Parameter(Mandatory = $true)]
    [string]$MacPublicKey,
    [switch]$DisablePasswordAuthentication
)

$ErrorActionPreference = 'Stop'

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this script from an elevated PowerShell window (Run as administrator).'
}

$openssh = Get-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0'
if ($openssh.State -ne 'Installed') {
    Add-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0' | Out-Null
}

$sshdConfig = Join-Path $env:ProgramData 'ssh\sshd_config'
$config = Get-Content -LiteralPath $sshdConfig -Raw -ErrorAction SilentlyContinue
if (-not $config) { $config = '' }
if ($config -notmatch '(?m)^PubkeyAuthentication\s+yes\s*$') {
    Add-Content -LiteralPath $sshdConfig -Value "`nPubkeyAuthentication yes"
}
if ($DisablePasswordAuthentication -and $config -notmatch '(?m)^PasswordAuthentication\s+no\s*$') {
    Add-Content -LiteralPath $sshdConfig -Value "`nPasswordAuthentication no"
}

$user = [Security.Principal.WindowsIdentity]::GetCurrent().Name.Split('\')[-1]
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if ($isAdmin) {
    $authorizedKeys = Join-Path $env:ProgramData 'ssh\administrators_authorized_keys'
} else {
    $sshDir = Join-Path $env:USERPROFILE '.ssh'
    New-Item -ItemType Directory -Path $sshDir -Force | Out-Null
    $authorizedKeys = Join-Path $sshDir 'authorized_keys'
}

$MacPublicKey.Trim() | Set-Content -LiteralPath $authorizedKeys -Encoding ascii
if ($isAdmin) {
    icacls.exe $authorizedKeys /inheritance:r /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F' | Out-Null
} else {
    icacls.exe $authorizedKeys /inheritance:r /grant "${user}:F" | Out-Null
}

Set-Service -Name sshd -StartupType Automatic
Start-Service sshd -ErrorAction SilentlyContinue
New-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -DisplayName 'OpenSSH Server (TCP-In)' `
    -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 `
    -Profile Private -ErrorAction SilentlyContinue | Out-Null

Write-Host "SSH is ready for key-based access as '$user'."
Write-Host "Windows hostname: $env:COMPUTERNAME"
Get-NetIPAddress -AddressFamily IPv4 -PrefixOrigin Dhcp,Manual |
    Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
    Select-Object -ExpandProperty IPAddress
