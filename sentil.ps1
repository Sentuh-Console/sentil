#Requires -Version 5.1
<#
.SYNOPSIS
  Sentil (sentil.ps1) - Read-only security audit for Windows 10/11 and Windows Server 2016+.

.DESCRIPTION
  Changes nothing on the host: only reads configuration and status.
  Never prints secrets. Run from an elevated PowerShell for complete results.

.PARAMETER AllowPorts
  Public TCP ports that are expected to be open (default: 80,443).

.PARAMETER Output
  Also save the report to this file.

.PARAMETER Quick
  Skip slow checks (Windows Update online query, optional features).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\sentil.ps1
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\sentil.ps1 -AllowPorts 80,443,3389 -Output report.txt

.NOTES
  Version 0.1.0. https://github.com/Sentuh-Console/sentil Exit code: 0 = all PASS, 1 = WARN found, 2 = FAIL found.
#>
[CmdletBinding()]
param(
  [int[]]$AllowPorts = @(80, 443),
  [string]$Output,
  [switch]$Quick
)

$ErrorActionPreference = 'SilentlyContinue'
$ScriptVersion = '0.1.0'
$script:Pass = 0; $script:Warn = 0; $script:Fail = 0

function Out-Pass([string]$m) { $script:Pass++; Write-Host "[PASS] $m" -ForegroundColor Green }
function Out-Warn([string]$m, [string]$h) {
  $script:Warn++; Write-Host "[WARN] $m" -ForegroundColor Yellow
  if ($h) { Write-Host "       -> $h" }
}
function Out-Fail([string]$m, [string]$h) {
  $script:Fail++; Write-Host "[FAIL] $m" -ForegroundColor Red
  if ($h) { Write-Host "       -> $h" }
}
function Out-Info([string]$m) { Write-Host "[INFO] $m" -ForegroundColor Cyan }
function Out-Section([string]$t) { Write-Host ""; Write-Host "== $t ==" -ForegroundColor White }
function Get-Reg([string]$path, [string]$name) {
  try { (Get-ItemProperty -Path $path -Name $name -ErrorAction Stop).$name } catch { $null }
}

$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)

if ($Output) { Start-Transcript -Path $Output -Force | Out-Null }

Write-Host "Sentil $ScriptVersion - $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') - $env:COMPUTERNAME"
Write-Host "Read-only audit. Allowed public TCP ports: $($AllowPorts -join ',')"

# ---------------------------------------------------------------------------
# 1. System
# ---------------------------------------------------------------------------
Out-Section 'System'
$os = Get-CimInstance Win32_OperatingSystem
Out-Info "OS: $($os.Caption) (build $($os.BuildNumber), $($os.OSArchitecture))"
Out-Info "Last boot: $($os.LastBootUpTime)"
if ($IsAdmin) { Out-Pass 'Running as Administrator: all checks enabled' }
else { Out-Warn 'Not running as Administrator: several checks are skipped' 'Right-click PowerShell > Run as administrator' }

$rebootKeys = @(
  'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired',
  'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
)
if ($rebootKeys | Where-Object { Test-Path $_ }) {
  Out-Warn 'Reboot required to finish installing updates' 'Schedule a reboot during a maintenance window'
}

# ---------------------------------------------------------------------------
# 2. Updates
# ---------------------------------------------------------------------------
Out-Section 'Windows Update'
$wu = Get-Service wuauserv
if ($wu -and $wu.StartType -eq 'Disabled') {
  Out-Fail 'Windows Update service is disabled' 'Set-Service wuauserv -StartupType Manual'
}

$lastHotfix = Get-HotFix | Where-Object { $_.InstalledOn } | Sort-Object InstalledOn -Descending | Select-Object -First 1
if ($lastHotfix) {
  $age = [int]((Get-Date) - $lastHotfix.InstalledOn).TotalDays
  if ($age -gt 60) { Out-Fail "Last update installed $age days ago ($($lastHotfix.HotFixID))" 'Install updates: Settings > Windows Update' }
  elseif ($age -gt 35) { Out-Warn "Last update installed $age days ago ($($lastHotfix.HotFixID))" 'Install the latest monthly updates' }
  else { Out-Pass "Last update installed $age days ago ($($lastHotfix.HotFixID))" }
}

if (-not $Quick) {
  try {
    $searcher = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
    $res = $searcher.Search('IsInstalled=0 and IsHidden=0 and Type=''Software''')
    $pending = @($res.Updates)
    $sec = @($pending | Where-Object { $_.Categories | Where-Object { $_.Name -match 'Security' } })
    if ($sec.Count -gt 0) { Out-Fail "$($sec.Count) security update(s) pending ($($pending.Count) total)" 'Install updates: Settings > Windows Update' }
    elseif ($pending.Count -gt 0) { Out-Warn "$($pending.Count) update(s) pending" 'Install updates: Settings > Windows Update' }
    else { Out-Pass 'No pending updates found' }
  } catch { Out-Info 'Could not query Windows Update (offline or WSUS-managed)' }
} else { Out-Info 'Skipped online update query (-Quick)' }

# ---------------------------------------------------------------------------
# 3. Antivirus
# ---------------------------------------------------------------------------
Out-Section 'Antivirus (Microsoft Defender)'
$mp = Get-MpComputerStatus
if ($mp) {
  if ($mp.AntivirusEnabled) { Out-Pass 'Defender antivirus enabled' } else { Out-Fail 'Defender antivirus disabled' 'Enable it, or confirm another AV is active' }
  if ($mp.RealTimeProtectionEnabled) { Out-Pass 'Real-time protection on' } else { Out-Fail 'Real-time protection off' 'Set-MpPreference -DisableRealtimeMonitoring $false' }
  if ($mp.AntivirusSignatureAge -gt 3) { Out-Warn "Virus definitions are $($mp.AntivirusSignatureAge) day(s) old" 'Update-MpSignature' }
  else { Out-Pass "Virus definitions up to date ($($mp.AntivirusSignatureAge) day(s) old)" }
  if ($mp.IsTamperProtected -eq $false) { Out-Warn 'Tamper Protection off' 'Windows Security > Virus & threat protection settings' }
} else {
  $av = Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct
  if ($av) { Out-Info "Third-party antivirus: $(($av.displayName) -join ', ')" }
  else { Out-Warn 'Antivirus status unknown (Defender not available)' 'Confirm an antivirus/EDR is installed and running' }
}

# ---------------------------------------------------------------------------
# 4. Firewall
# ---------------------------------------------------------------------------
Out-Section 'Firewall'
$profiles = Get-NetFirewallProfile
foreach ($p in $profiles) {
  if ($p.Enabled) {
    Out-Pass "Firewall profile '$($p.Name)' enabled"
    if ($p.DefaultInboundAction -eq 'Allow') { Out-Warn "Profile '$($p.Name)' allows inbound by default" "Set-NetFirewallProfile -Name $($p.Name) -DefaultInboundAction Block" }
  } else {
    Out-Fail "Firewall profile '$($p.Name)' DISABLED" "Set-NetFirewallProfile -Name $($p.Name) -Enabled True"
  }
}

# ---------------------------------------------------------------------------
# 5. Accounts
# ---------------------------------------------------------------------------
Out-Section 'Accounts & privileges'
$users = Get-LocalUser
if ($users) {
  $guest = $users | Where-Object { $_.SID -like '*-501' }
  if ($guest -and $guest.Enabled) { Out-Fail 'Guest account is enabled' 'Disable-LocalUser -SID (Get-LocalUser | ? SID -like "*-501").SID' }
  else { Out-Pass 'Guest account disabled' }

  $builtin = $users | Where-Object { $_.SID -like '*-500' }
  if ($builtin -and $builtin.Enabled) { Out-Warn "Built-in Administrator account '$($builtin.Name)' is enabled" 'Use named admin accounts and disable the built-in one' }

  $nopw = $users | Where-Object { $_.Enabled -and -not $_.PasswordRequired }
  if ($nopw) { Out-Fail "Enabled accounts not requiring a password: $(($nopw.Name) -join ', ')" 'Set-LocalUser -Name <user> -PasswordRequired $true' }

  $never = $users | Where-Object { $_.Enabled -and -not $_.PasswordExpires }
  if ($never) { Out-Info "Accounts whose password never expires: $(($never.Name) -join ', ')" }
} else {
  Out-Info 'Local accounts not available (domain controller or no access)'
}

$admins = Get-LocalGroupMember -SID 'S-1-5-32-544'
if ($admins) { Out-Info "Administrators group: $(($admins.Name) -join ', ')" }

if ($IsAdmin) {
  $cfg = Join-Path $env:TEMP "sentil-$PID.inf"
  secedit /export /cfg $cfg /areas SECURITYPOLICY | Out-Null
  if (Test-Path $cfg) {
    $pol = @{}
    Get-Content $cfg | Where-Object { $_ -match '^\s*(\w+)\s*=\s*(.+)$' } | ForEach-Object { $pol[$Matches[1]] = $Matches[2].Trim() }
    Remove-Item $cfg -Force
    $minLen = [int]$pol['MinimumPasswordLength']
    if ($minLen -lt 12) { Out-Warn "Minimum password length is $minLen" 'Set it to 12+ (secpol.msc > Account Policies > Password Policy)' }
    else { Out-Pass "Minimum password length $minLen" }
    $lock = [int]$pol['LockoutBadCount']
    if ($lock -eq 0) { Out-Warn 'Account lockout is disabled (unlimited password guesses)' 'Set lockout threshold to 5-10 (secpol.msc > Account Lockout Policy)' }
    else { Out-Pass "Account lockout after $lock failed attempts" }
  }
}

# ---------------------------------------------------------------------------
# 6. Remote access
# ---------------------------------------------------------------------------
Out-Section 'Remote access'
$ts = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
if ((Get-Reg $ts 'fDenyTSConnections') -eq 0) {
  $rdpPort = Get-Reg "$ts\WinStations\RDP-Tcp" 'PortNumber'
  Out-Info "Remote Desktop enabled (port $rdpPort)"
  if ((Get-Reg "$ts\WinStations\RDP-Tcp" 'UserAuthentication') -eq 1) { Out-Pass 'RDP requires Network Level Authentication' }
  else { Out-Fail 'RDP does NOT require Network Level Authentication' 'System Properties > Remote > Allow connections only with NLA' }
} else {
  Out-Pass 'Remote Desktop disabled'
}

$sshd = Get-Service sshd
if ($sshd) {
  Out-Info "OpenSSH Server installed ($($sshd.Status))"
  $sshCfg = Join-Path $env:ProgramData 'ssh\sshd_config'
  if (Test-Path $sshCfg) {
    $line = Get-Content $sshCfg | Where-Object { $_ -match '^\s*PasswordAuthentication\s+' } | Select-Object -First 1
    if ($line -match '\bno\b') { Out-Pass 'OpenSSH: PasswordAuthentication no' }
    else { Out-Fail 'OpenSSH: password login enabled' "Set 'PasswordAuthentication no' in $sshCfg after key login works" }
  }
}

$winrm = Get-Service WinRM
if ($winrm -and $winrm.Status -eq 'Running') { Out-Info 'WinRM (PowerShell Remoting) is running: keep ports 5985/5986 off the internet' }

# ---------------------------------------------------------------------------
# 7. SMB
# ---------------------------------------------------------------------------
Out-Section 'File sharing (SMB)'
$smb = Get-SmbServerConfiguration
if ($smb) {
  if ($smb.EnableSMB1Protocol) { Out-Fail 'SMBv1 is enabled (WannaCry-class risk)' 'Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force' }
  else { Out-Pass 'SMBv1 disabled' }
  if (-not $smb.RequireSecuritySignature) { Out-Warn 'SMB signing not required' 'Set-SmbServerConfiguration -RequireSecuritySignature $true -Force' }
  else { Out-Pass 'SMB signing required' }
  $shares = Get-SmbShare | Where-Object { $_.Name -notmatch '\$$' }
  if ($shares) { Out-Info "Non-admin shares: $(($shares.Name) -join ', ')" }
} else {
  Out-Info 'SMB configuration needs Administrator'
}

# ---------------------------------------------------------------------------
# 8. Listening ports
# ---------------------------------------------------------------------------
Out-Section 'Listening ports'
$risky = @(21,23,25,135,139,445,1433,1521,2375,3306,3389,5432,5900,5985,5986,6379,9200,11211,27017)
$procs = @{}
Get-Process | ForEach-Object { $procs[$_.Id] = $_.ProcessName }
$listen = Get-NetTCPConnection -State Listen |
  Where-Object { $_.LocalAddress -notin @('127.0.0.1', '::1') -and $_.LocalAddress -notlike '127.*' }
$dynamic = 0; $public = 0; $seen = @{}
foreach ($c in ($listen | Sort-Object LocalPort)) {
  $port = [int]$c.LocalPort
  $name = $procs[[int]$c.OwningProcess]; if (-not $name) { $name = "pid $($c.OwningProcess)" }
  $key = "$port|$name"; if ($seen.ContainsKey($key)) { continue }; $seen[$key] = 1
  if ($port -ge 49152) { $dynamic++; continue }
  $addr = $c.LocalAddress
  $private = $addr -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|fe80|f[cd])'
  if ($private) { Out-Info "TCP $port ($name) on private address $addr"; continue }
  $where = if ($addr -in @('0.0.0.0', '::')) { 'all interfaces' } else { $addr }
  $public++
  if ($AllowPorts -contains $port) { Out-Pass "TCP $port ($name) public on ${where}: in allowed list" }
  elseif ($risky -contains $port) { Out-Fail "TCP $port ($name) public on ${where}: sensitive service" 'Block it from the internet in Windows Firewall / cloud firewall, or bind it to localhost' }
  else { Out-Warn "TCP $port ($name) public on ${where}: not in allowed list" 'If intended add it with -AllowPorts; otherwise close it or firewall it' }
}
if ($dynamic -gt 0) { Out-Info "$dynamic dynamic RPC port(s) >= 49152 not listed (normal on Windows)" }
if ($public -eq 0) { Out-Pass 'No services listening on public interfaces' }
Out-Info 'A listening port may still be blocked by the firewall: verify from outside (e.g. nmap)'

# ---------------------------------------------------------------------------
# 9. System hardening
# ---------------------------------------------------------------------------
Out-Section 'System hardening'
$sys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
if ((Get-Reg $sys 'EnableLUA') -eq 0) { Out-Fail 'User Account Control (UAC) disabled' 'Set EnableLUA = 1 and reboot' }
else { Out-Pass 'User Account Control enabled' }

if ((Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest' 'UseLogonCredential') -eq 1) {
  Out-Fail 'WDigest stores plaintext passwords in memory' 'Set HKLM\...\WDigest\UseLogonCredential = 0'
} else { Out-Pass 'WDigest plaintext credentials disabled' }

if ((Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' 'RunAsPPL') -ge 1) { Out-Pass 'LSA protection enabled' }
else { Out-Warn 'LSA protection (RunAsPPL) not enabled' 'Windows Security > Device security > Core isolation > Local Security Authority protection' }

if ($IsAdmin) {
  $bl = Get-BitLockerVolume -MountPoint $env:SystemDrive
  if ($bl) {
    if ($bl.ProtectionStatus -eq 'On') { Out-Pass "BitLocker on for $env:SystemDrive" }
    else { Out-Warn "BitLocker off for $env:SystemDrive" 'Enable BitLocker (important for laptops and physical servers)' }
  }
  if (-not $Quick) {
    $ps2 = Get-WindowsOptionalFeature -Online -FeatureName MicrosoftWindowsPowerShellV2Root
    if ($ps2 -and $ps2.State -eq 'Enabled') { Out-Warn 'PowerShell 2.0 is enabled (bypasses logging)' 'Disable-WindowsOptionalFeature -Online -FeatureName MicrosoftWindowsPowerShellV2Root' }
  }
}

# ---------------------------------------------------------------------------
# 10. Certificates
# ---------------------------------------------------------------------------
Out-Section 'TLS certificates (LocalMachine\My)'
$certs = Get-ChildItem Cert:\LocalMachine\My | Where-Object { $_.HasPrivateKey }
if (-not $certs) { Out-Info 'No server certificates with private keys found' }
foreach ($c in $certs) {
  $days = [int]($c.NotAfter - (Get-Date)).TotalDays
  $label = if ($c.FriendlyName) { $c.FriendlyName } else { $c.Subject }
  if ($days -lt 0) { Out-Fail "Certificate EXPIRED: $label ($($c.NotAfter))" 'Renew and rebind it (IIS/RDP/app)' }
  elseif ($days -lt 14) { Out-Fail "Certificate expires in $days day(s): $label" 'Renew now and check automatic renewal' }
  elseif ($days -lt 30) { Out-Warn "Certificate expires in $days day(s): $label" 'Check that automatic renewal works' }
  else { Out-Pass "Certificate valid $days day(s): $label" }
}

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
Out-Section 'Summary'
$total = $script:Pass + $script:Warn + $script:Fail
$score = 0; if ($total -gt 0) { $score = [int](($script:Pass * 100 + $script:Warn * 50) / $total) }
Write-Host ("PASS {0}   WARN {1}   FAIL {2}   Score: {3}/100" -f $script:Pass, $script:Warn, $script:Fail, $score)
if ($script:Fail -gt 0) { Write-Host 'Fix FAIL items first, then WARN. Re-run this script to verify.' }
elseif ($script:Warn -gt 0) { Write-Host 'No critical findings. Review the WARN items.' }
else { Write-Host 'All checks passed.' }

if ($Output) { Stop-Transcript | Out-Null; Write-Host "Report saved to: $Output" }

if ($script:Fail -gt 0) { exit 2 } elseif ($script:Warn -gt 0) { exit 1 } else { exit 0 }
