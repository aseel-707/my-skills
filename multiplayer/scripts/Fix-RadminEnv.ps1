<#
.SYNOPSIS
    Safe, conditional remediation, rollback & cleanup script for Radmin VPN multiplayer on Windows.
.DESCRIPTION
    Requires Administrator privileges. By default, runs in dry-run preview mode and makes NO changes.
    Pass -Apply to save a JSON backup of original settings and apply:
      1. Disable AutomaticMetric and set Radmin InterfaceMetric (default 5).
      2. Optionally set Radmin IPv4 MTU via -Mtu (e.g., 1400; validated 1280..1500).
      3. Set Radmin network connection profile to Private.
      4. Add Radmin-scoped (-RemoteAddress 26.0.0.0/8) inbound Windows Firewall allow rules
         prefixed with 'Radmin-LAN:' for -GameExe, -Game (from references/games.json),
         -Port/-Protocol, and/or -AllowPing (ICMPv4 Echo Request).
    Pass -Rollback -BackupPath <file.json> to restore original settings and remove rules added in that run.
    Pass -Cleanup (with -Apply) to remove all firewall rules whose DisplayName starts with 'Radmin-LAN:'.
.PARAMETER Apply
    Actually apply changes or execute cleanup (otherwise dry-run preview only).
.PARAMETER Metric
    Target InterfaceMetric for the Radmin adapter (default: 5).
.PARAMETER Mtu
    Optional target IPv4 MTU in bytes for the Radmin adapter (valid range: 1280..1500, e.g., 1400).
.PARAMETER GameExe
    Optional full path to the game executable to allow inbound from 26.0.0.0/8.
.PARAMETER Game
    Optional game ID or name from references/games.json to open its exact TCP/UDP ports for 26.0.0.0/8.
.PARAMETER Port
    Optional custom port number to open inbound from 26.0.0.0/8.
.PARAMETER Protocol
    Protocol for custom -Port: 'TCP', 'UDP', or 'Both' (default: 'Both').
.PARAMETER AllowPing
    Adds an inbound ICMPv4 Echo Request (Ping) rule scoped strictly to 26.0.0.0/8.
.PARAMETER Rollback
    Restore original settings from a saved backup JSON file.
.PARAMETER BackupPath
    Path to the JSON backup file (used with -Rollback, or custom output path with -Apply).
.PARAMETER Cleanup
    Remove all Windows Firewall rules created by this script (DisplayName like 'Radmin-LAN:*').
#>
[CmdletBinding()]
param(
    [switch]$Apply,

    [ValidateRange(1, 9999)]
    [int]$Metric = 5,

    [ValidateRange(1280, 1500)]
    [int]$Mtu,

    [string]$GameExe,

    [string]$Game,

    [ValidateRange(1, 65535)]
    [int]$Port,

    [ValidateSet("TCP", "UDP", "Both")]
    [string]$Protocol = "Both",

    [switch]$AllowPing,

    [switch]$Rollback,

    [string]$BackupPath,

    [switch]$Cleanup
)

# Enforce Administrator privileges
$currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "[ERROR] Administrator privileges are required. Please re-run PowerShell as Administrator." -ForegroundColor Red
    exit 1
}

# Handle Cleanup mode
if ($Cleanup) {
    $rules = @(Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like "Radmin-LAN:*" })
    if ($rules.Count -eq 0) {
        Write-Host "[OK] No 'Radmin-LAN:*' firewall rules found to clean up." -ForegroundColor Green
        exit 0
    }
    Write-Host "=== Firewall Rules Matching 'Radmin-LAN:*' ===" -ForegroundColor Cyan
    $rules | Format-Table DisplayName, Direction, Action, Enabled -AutoSize
    if (-not $Apply) {
        Write-Host "[DRY-RUN] No rules were deleted. Re-run with -Cleanup -Apply to remove them." -ForegroundColor Yellow
        exit 0
    }
    $rules | Remove-NetFirewallRule
    Write-Host "[OK] Removed $($rules.Count) 'Radmin-LAN:*' firewall rule(s)." -ForegroundColor Green
    exit 0
}

# Handle Rollback mode
if ($Rollback) {
    if (-not $BackupPath -or -not (Test-Path $BackupPath)) {
        Write-Host "[ERROR] Valid -BackupPath is required for -Rollback." -ForegroundColor Red
        exit 1
    }
    $backup = Get-Content -Path $BackupPath -Raw | ConvertFrom-Json
    Write-Host "Restoring Radmin settings from $BackupPath..." -ForegroundColor Cyan

    if ($backup.AutomaticMetric -eq "Enabled") {
        Set-NetIPInterface -InterfaceIndex $backup.InterfaceIndex -AddressFamily IPv4 -AutomaticMetric Enabled
    } else {
        Set-NetIPInterface -InterfaceIndex $backup.InterfaceIndex -AddressFamily IPv4 -AutomaticMetric Disabled -InterfaceMetric $backup.InterfaceMetric
    }

    if ($backup.MtuModified -and $backup.NlMtu -ge 1280) {
        Set-NetIPInterface -InterfaceIndex $backup.InterfaceIndex -AddressFamily IPv4 -NlMtuBytes $backup.NlMtu
        Write-Host "[OK] Restored Radmin MTU to $($backup.NlMtu)." -ForegroundColor Green
    }

    if ($backup.NetworkCategory) {
        Set-NetConnectionProfile -InterfaceIndex $backup.InterfaceIndex -NetworkCategory $backup.NetworkCategory
    }

    # Remove all rules recorded in backup (supports both array and legacy single-string backups)
    $rulesToRemove = @()
    if ($backup.FirewallRuleNames) { $rulesToRemove += @($backup.FirewallRuleNames) }
    if ($backup.FirewallRuleName) { $rulesToRemove += $backup.FirewallRuleName }
    foreach ($rn in ($rulesToRemove | Select-Object -Unique)) {
        if ($rn) {
            Remove-NetFirewallRule -DisplayName $rn -ErrorAction SilentlyContinue
            Write-Host "[OK] Removed firewall rule '$rn'." -ForegroundColor Green
        }
    }

    Write-Host "[OK] Rollback complete." -ForegroundColor Green
    exit 0
}

# Locate connected Radmin adapter (strictly 26.x.x.x)
$radminIp = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.IPAddress -like "26.*" } |
    Select-Object -First 1

if (-not $radminIp) {
    Write-Host "[FAIL] No connected Radmin VPN IPv4 adapter (26.x.x.x) found. Turn Radmin VPN ON and join a network first." -ForegroundColor Red
    exit 1
}

$ifIndex = $radminIp.InterfaceIndex
$iface = Get-NetIPInterface -InterfaceIndex $ifIndex -AddressFamily IPv4
$profile = Get-NetConnectionProfile -InterfaceIndex $ifIndex -ErrorAction SilentlyContinue

# Build planned firewall rules (all scoped to Radmin subnet 26.0.0.0/8)
$plannedRules = [System.Collections.Generic.List[object]]::new()

if ($GameExe) {
    $exeBase = [System.IO.Path]::GetFileNameWithoutExtension($GameExe)
    $plannedRules.Add([PSCustomObject]@{
        Type        = "App"
        DisplayName = "Radmin-LAN: App - $exeBase"
        Program     = $GameExe
    })
}

if ($Game) {
    $gamesJsonPath = Join-Path $PSScriptRoot "..\references\games.json"
    if (Test-Path $gamesJsonPath) {
        $catalog = (Get-Content $gamesJsonPath -Raw | ConvertFrom-Json).games
        $selectedGame = $catalog | Where-Object { $_.id -eq $Game -or $_.name -like "*$Game*" } | Select-Object -First 1
        if ($selectedGame) {
            foreach ($p in $selectedGame.ports) {
                $plannedRules.Add([PSCustomObject]@{
                    Type        = "Port"
                    DisplayName = "Radmin-LAN: $($selectedGame.id) $($p.protocol)/$($p.port)"
                    Protocol    = $p.protocol
                    LocalPort   = [string]$p.port
                })
            }
        } else {
            Write-Host "[WARN] Game '$Game' not found in references/games.json." -ForegroundColor Yellow
        }
    }
}

if ($PSBoundParameters.ContainsKey("Port")) {
    $protos = if ($Protocol -eq "Both") { @("TCP", "UDP") } else { @($Protocol) }
    foreach ($pr in $protos) {
        $plannedRules.Add([PSCustomObject]@{
            Type        = "Port"
            DisplayName = "Radmin-LAN: Port $pr/$Port"
            Protocol    = $pr
            LocalPort   = [string]$Port
        })
    }
}

if ($AllowPing) {
    $plannedRules.Add([PSCustomObject]@{
        Type        = "ICMP"
        DisplayName = "Radmin-LAN: Allow ICMPv4 Ping"
    })
}

$mtuRequested = $PSBoundParameters.ContainsKey("Mtu")

Write-Host "=== Radmin VPN Remediation Plan ===" -ForegroundColor Cyan
Write-Host "Adapter          : $($iface.InterfaceAlias) (IP: $($radminIp.IPAddress) | ifIndex: $ifIndex)"
Write-Host "Metric           : $($iface.InterfaceMetric) (Auto: $($iface.AutomaticMetric)) -> Disabled + Metric $Metric"
if ($mtuRequested) {
    Write-Host "MTU (NlMtu)      : $($iface.NlMtu) -> $Mtu"
} else {
    Write-Host "MTU (NlMtu)      : $($iface.NlMtu) (unchanged)"
}
if ($profile) {
    Write-Host "Network Profile  : $($profile.NetworkCategory) -> Private"
}
if ($plannedRules.Count -gt 0) {
    Write-Host "Firewall Rules (Inbound, RemoteAddress=26.0.0.0/8):"
    foreach ($pr in $plannedRules) {
        Write-Host "  + $($pr.DisplayName)"
    }
}

if (-not $Apply) {
    Write-Host "`n[DRY-RUN] No changes were made. Re-run with -Apply to execute." -ForegroundColor Yellow
    exit 0
}

# Save initial backup JSON BEFORE modifying any system settings
if (-not $BackupPath) {
    $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $BackupPath = Join-Path $PSScriptRoot "radmin-backup-$timestamp.json"
}

$createdRuleNames = [System.Collections.Generic.List[string]]::new()
$backupObj = [PSCustomObject]@{
    SavedAt           = (Get-Date).ToString("o")
    InterfaceIndex    = $ifIndex
    InterfaceAlias    = $iface.InterfaceAlias
    AutomaticMetric   = [string]$iface.AutomaticMetric
    InterfaceMetric   = $iface.InterfaceMetric
    NlMtu             = $iface.NlMtu
    MtuModified       = $mtuRequested
    NetworkCategory   = if ($profile) { [string]$profile.NetworkCategory } else { $null }
    FirewallRuleNames = @()
}
$backupObj | ConvertTo-Json -Depth 4 | Set-Content -Path $BackupPath -Encoding UTF8
Write-Host "[OK] Saved pre-change backup to: $BackupPath" -ForegroundColor Green

# 1. Disable AutomaticMetric and set InterfaceMetric
Set-NetIPInterface -InterfaceIndex $ifIndex -AddressFamily IPv4 -AutomaticMetric Disabled -InterfaceMetric $Metric
Write-Host "[OK] AutomaticMetric disabled and InterfaceMetric set to $Metric." -ForegroundColor Green

# 2. Apply MTU if requested
if ($mtuRequested) {
    Set-NetIPInterface -InterfaceIndex $ifIndex -AddressFamily IPv4 -NlMtuBytes $Mtu
    Write-Host "[OK] Radmin MTU set to $Mtu bytes." -ForegroundColor Green
}

# 3. Set Network Profile to Private
if ($profile -and $profile.NetworkCategory -ne "Private") {
    Set-NetConnectionProfile -InterfaceIndex $ifIndex -NetworkCategory Private
    Write-Host "[OK] NetworkCategory set to Private." -ForegroundColor Green
}

# 4. Create Radmin-scoped Firewall rules (26.0.0.0/8 only)
foreach ($rule in $plannedRules) {
    if ($rule.Type -eq "App") {
        if (-not (Test-Path $rule.Program)) {
            Write-Host "[WARN] GameExe not found at '$($rule.Program)'. Skipping rule '$($rule.DisplayName)'." -ForegroundColor Yellow
            continue
        }
        Remove-NetFirewallRule -DisplayName $rule.DisplayName -ErrorAction SilentlyContinue
        New-NetFirewallRule -DisplayName $rule.DisplayName -Direction Inbound -Program $rule.Program -RemoteAddress "26.0.0.0/8" -Action Allow -Profile Any | Out-Null
        $createdRuleNames.Add($rule.DisplayName)
        Write-Host "[OK] Added app rule '$($rule.DisplayName)' (scoped to 26.0.0.0/8)." -ForegroundColor Green
    } elseif ($rule.Type -eq "Port") {
        Remove-NetFirewallRule -DisplayName $rule.DisplayName -ErrorAction SilentlyContinue
        New-NetFirewallRule -DisplayName $rule.DisplayName -Direction Inbound -Protocol $rule.Protocol -LocalPort $rule.LocalPort -RemoteAddress "26.0.0.0/8" -Action Allow -Profile Any | Out-Null
        $createdRuleNames.Add($rule.DisplayName)
        Write-Host "[OK] Added port rule '$($rule.DisplayName)' (scoped to 26.0.0.0/8)." -ForegroundColor Green
    } elseif ($rule.Type -eq "ICMP") {
        Remove-NetFirewallRule -DisplayName $rule.DisplayName -ErrorAction SilentlyContinue
        New-NetFirewallRule -DisplayName $rule.DisplayName -Direction Inbound -Protocol ICMPv4 -IcmpType 8 -RemoteAddress "26.0.0.0/8" -Action Allow -Profile Any | Out-Null
        $createdRuleNames.Add($rule.DisplayName)
        Write-Host "[OK] Added ping rule '$($rule.DisplayName)' (scoped to 26.0.0.0/8)." -ForegroundColor Green
    }
}

# Update backup JSON with the exact list of firewall rules created
$backupObj.FirewallRuleNames = @($createdRuleNames)
$backupObj | ConvertTo-Json -Depth 4 | Set-Content -Path $BackupPath -Encoding UTF8
Write-Host "[OK] Updated rollback backup with $($createdRuleNames.Count) firewall rule(s): $BackupPath" -ForegroundColor Green
Write-Host "`n=== Remediation Complete ===" -ForegroundColor Cyan
