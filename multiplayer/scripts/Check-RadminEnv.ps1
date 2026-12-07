<#
.SYNOPSIS
    Read-only diagnostic check for Radmin VPN multiplayer readiness on Windows.
.DESCRIPTION
    Inspects Radmin VPN service (RvControlSvc), adapter presence & real 26.x.x.x IP
    assignment, current MTU (NlMtu), competing virtual/VPN adapters (Hyper-V/WSL/Docker
    vEthernet, VirtualBox, VMware, Hamachi, ZeroTier, Tailscale, WireGuard, OpenVPN),
    AutomaticMetric status, Windows network profile & Firewall state, active 'Radmin-LAN:*'
    rules, third-party antivirus firewalls, game profile ports (references/games.json),
    Host IPv4/IPv6 socket binding with process names, Client ping & locale-safe MTU 1372
    fragmentation check, and optionally exports a concise diff-friendly shareable report.
    Makes ZERO changes to the system.
.PARAMETER Role
    Role of this machine: 'Host' or 'Client' (default: 'Host').
.PARAMETER HostIp
    Optional Radmin IPv4 address of the game Host (e.g., 26.12.34.56). Used for Client checks.
.PARAMETER Port
    Optional custom port to test (Client) or inspect locally (Host).
.PARAMETER Protocol
    Protocol for custom -Port: 'TCP', 'UDP', or 'Both' (default: 'Both').
.PARAMETER Game
    Optional game ID or name from references/games.json (e.g., 'terraria', 'minecraft-java').
.PARAMETER SaveReport
    If specified, writes a concise shareable text report to the current directory (or -ReportPath).
.PARAMETER ReportPath
    Optional custom output path for the shareable report (implies -SaveReport).
#>
[CmdletBinding()]
param(
    [ValidateSet("Host", "Client")]
    [string]$Role = "Host",

    [string]$HostIp,

    [int]$Port,

    [ValidateSet("TCP", "UDP", "Both")]
    [string]$Protocol = "Both",

    [string]$Game,

    [switch]$SaveReport,

    [string]$ReportPath
)

$detailLines = [System.Collections.Generic.List[string]]::new()
function Add-Line {
    param([string]$Text, [string]$Color = "White")
    Write-Host $Text -ForegroundColor $Color
    $detailLines.Add($Text)
}

# Summary tracking for quick Host vs Client diff
$summary = [ordered]@{
    Role              = $Role
    Computer          = $env:COMPUTERNAME
    Timestamp         = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    Game              = if ($Game) { $Game } else { "(none)" }
    RadminService     = "Unknown"
    RadminIP          = "Not connected"
    RadminMetric      = "N/A"
    AutoMetric        = "N/A"
    RadminMTU         = "N/A"
    NetworkProfile    = "N/A"
    CompetingAdapters = "None"
    ThirdPartyFW      = "None/Unreadable"
    ActiveRadminRules = "0"
    HostPing          = if ($HostIp) { "Not tested" } else { "N/A" }
    Mtu1372Test       = if ($HostIp) { "Not tested" } else { "N/A" }
}

Add-Line "=== Radmin VPN Multiplayer Check ($Role | Read-Only) ===" "Cyan"
Add-Line "Timestamp : $($summary.Timestamp)" "Gray"
Add-Line "Computer  : $($summary.Computer)" "Gray"

# 0. Load Game Profile / Custom Port
$portsToCheck = [System.Collections.Generic.List[object]]::new()
if ($Port -gt 0) {
    if ($Protocol -eq "Both" -or $Protocol -eq "TCP") {
        $portsToCheck.Add([PSCustomObject]@{ port = $Port; protocol = "TCP" })
    }
    if ($Protocol -eq "Both" -or $Protocol -eq "UDP") {
        $portsToCheck.Add([PSCustomObject]@{ port = $Port; protocol = "UDP" })
    }
}

if ($Game) {
    $gamesJsonPath = Join-Path $PSScriptRoot "..\references\games.json"
    if (Test-Path $gamesJsonPath) {
        $catalog = (Get-Content $gamesJsonPath -Raw | ConvertFrom-Json).games
        $selectedGame = $catalog | Where-Object { $_.id -eq $Game -or $_.name -like "*$Game*" } | Select-Object -First 1
        if ($selectedGame) {
            $summary.Game = "$($selectedGame.name) (Tier $($selectedGame.tier))"
            Add-Line "`n--- Game Profile ---" "Yellow"
            Add-Line "Game  : $($selectedGame.name) (Tier $($selectedGame.tier))" "Green"
            Add-Line "Notes : $($selectedGame.notes)" "Gray"
            foreach ($p in $selectedGame.ports) {
                $portsToCheck.Add($p)
                Add-Line "Port  : $($p.port)/$($p.protocol)" "White"
            }
        } else {
            Add-Line "[WARN] Game '$Game' not found in references/games.json." "Yellow"
        }
    }
}

# 1. Check Radmin VPN Service & Adapter (distinguish real 26.x.x.x vs disconnected APIPA)
Add-Line "`n--- Radmin Service & Adapter ---" "Yellow"
$rvSvc = Get-Service -Name "RvControlSvc" -ErrorAction SilentlyContinue
if (-not $rvSvc) {
    $summary.RadminService = "Not installed"
    Add-Line "[WARN] Radmin VPN service (RvControlSvc) not found. Is Radmin VPN installed?" "Yellow"
} else {
    $summary.RadminService = [string]$rvSvc.Status
    $svcColor = if ($rvSvc.Status -eq "Running") { "Green" } else { "Red" }
    Add-Line "Service RvControlSvc : $($rvSvc.Status)" $svcColor
}

$allIpv4 = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue)
$radminIp = @($allIpv4 | Where-Object { $_.IPAddress -like "26.*" })
$radminDisconnected = @($allIpv4 | Where-Object { $_.InterfaceAlias -match "Radmin" -and $_.IPAddress -notlike "26.*" })

if ($radminIp.Count -gt 0) {
    $primaryRadmin = $radminIp[0]
    $summary.RadminIP = $primaryRadmin.IPAddress
    foreach ($entry in $radminIp) {
        Add-Line "[OK] Connected: $($entry.InterfaceAlias) | IP: $($entry.IPAddress) | ifIndex: $($entry.InterfaceIndex)" "Green"
    }
} elseif ($radminDisconnected.Count -gt 0) {
    $summary.RadminIP = "Disconnected ($($radminDisconnected[0].IPAddress))"
    Add-Line "[FAIL] Radmin adapter found ('$($radminDisconnected[0].InterfaceAlias)') with non-Radmin IP $($radminDisconnected[0].IPAddress)." "Red"
    Add-Line "       Open Radmin VPN, turn it ON, and join a Private Network with your friends." "Yellow"
} else {
    Add-Line "[FAIL] No Radmin VPN IPv4 adapter (26.x.x.x) found. Is Radmin VPN running and connected?" "Red"
}

# 2. All Connected IPv4 Adapters, Priority-Stealing Virtual/VPN Adapters & MTU
Add-Line "`n--- Connected IPv4 Adapters (Sorted by Metric; Lower = Higher Priority) ---" "Yellow"
$interfaces = @(Get-NetIPInterface -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.ConnectionState -eq "Connected" } |
    Sort-Object InterfaceMetric)

$virtualPattern = "vEthernet|Hyper-V|WSL|Docker|VirtualBox|VMware|Hamachi|ZeroTier|Tailscale|WireGuard|OpenVPN|TAP-Windows"
$radminIface = if ($radminIp.Count -gt 0) { $interfaces | Where-Object { $_.InterfaceIndex -eq $radminIp[0].InterfaceIndex } | Select-Object -First 1 } else { $null }

foreach ($iface in $interfaces) {
    $tag = ""
    if ($radminIface -and $iface.InterfaceIndex -eq $radminIface.InterfaceIndex) {
        $tag = " [RADMIN]"
    } elseif ($iface.InterfaceAlias -match $virtualPattern) {
        $tag = " [VIRTUAL/VPN]"
    }
    $line = ("ifIndex={0,-4} Metric={1,-5} AutoMetric={2,-8} MTU={3,-5} Alias={4}{5}" -f $iface.InterfaceIndex, $iface.InterfaceMetric, $iface.AutomaticMetric, $iface.NlMtu, $iface.InterfaceAlias, $tag)
    Add-Line $line "White"
}

if ($radminIface) {
    $summary.RadminMetric = [string]$radminIface.InterfaceMetric
    $summary.AutoMetric = [string]$radminIface.AutomaticMetric
    $summary.RadminMTU = [string]$radminIface.NlMtu

    if ($radminIface.AutomaticMetric -eq "Enabled") {
        Add-Line "[WARN] Radmin AutomaticMetric is Enabled. Windows may revert manual metric changes." "Yellow"
    }

    $higherPriority = @($interfaces | Where-Object {
        $_.InterfaceIndex -ne $radminIface.InterfaceIndex -and
        $_.InterfaceAlias -notmatch "Loopback" -and
        $_.InterfaceMetric -lt $radminIface.InterfaceMetric
    })

    if ($higherPriority.Count -gt 0) {
        $competingNames = @($higherPriority | ForEach-Object { "$($_.InterfaceAlias)($($_.InterfaceMetric))" })
        $summary.CompetingAdapters = ($competingNames -join ", ")
        foreach ($hp in $higherPriority) {
            if ($hp.InterfaceAlias -match $virtualPattern) {
                Add-Line "[WARN] Priority-stealing virtual/VPN adapter '$($hp.InterfaceAlias)' (Metric $($hp.InterfaceMetric)) beats Radmin (Metric $($radminIface.InterfaceMetric))!" "Red"
            } else {
                Add-Line "[WARN] '$($hp.InterfaceAlias)' (Metric $($hp.InterfaceMetric)) has higher priority than Radmin (Metric $($radminIface.InterfaceMetric))." "Yellow"
            }
        }
        Add-Line "       Suggested fix: Run Fix-RadminEnv.ps1 -Apply (as Admin) to disable AutomaticMetric and set Radmin Metric to 5." "Yellow"
    } else {
        Add-Line "[OK] Radmin has top IPv4 metric priority among non-loopback adapters." "Green"
    }
}

# 3. Windows Network Profile, Firewall State & Active Radmin-LAN Rules
Add-Line "`n--- Radmin Network Profile & Windows Firewall ---" "Yellow"
if ($radminIp.Count -gt 0) {
    $profiles = @(Get-NetConnectionProfile -InterfaceIndex $radminIp[0].InterfaceIndex -ErrorAction SilentlyContinue)
    foreach ($p in $profiles) {
        $summary.NetworkProfile = [string]$p.NetworkCategory
        $color = if ($p.NetworkCategory -eq "Public") { "Yellow" } else { "Green" }
        Add-Line "Interface: $($p.InterfaceAlias) | Category: $($p.NetworkCategory)" $color
        if ($p.NetworkCategory -eq "Public") {
            Add-Line "[WARN] Public profile may block inbound game traffic and ping. Use Fix-RadminEnv.ps1 -Apply to set Private." "Yellow"
        }
    }
}

$winFwProfiles = @(Get-NetFirewallProfile -ErrorAction SilentlyContinue)
if ($winFwProfiles.Count -gt 0) {
    $fwSummary = ($winFwProfiles | ForEach-Object { "$($_.Name)=$($_.Enabled)" }) -join ", "
    Add-Line "Windows Firewall Profiles : $fwSummary" "Gray"
}

$activeRadminRules = @(Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like "Radmin-LAN:*" })
$summary.ActiveRadminRules = [string]$activeRadminRules.Count
if ($activeRadminRules.Count -gt 0) {
    Add-Line "Active 'Radmin-LAN:*' Rules ($($activeRadminRules.Count)):" "Green"
    foreach ($r in $activeRadminRules) {
        Add-Line "  - $($r.DisplayName) (Enabled=$($r.Enabled), Action=$($r.Action))" "Gray"
    }
} else {
    Add-Line "Active 'Radmin-LAN:*' Rules: 0" "Gray"
}

# 4. Third-Party Antivirus Firewalls
Add-Line "`n--- Third-Party Firewalls (SecurityCenter2) ---" "Yellow"
try {
    $fwProducts = @(Get-CimInstance -Namespace "root/SecurityCenter2" -ClassName "FirewallProduct" -ErrorAction Stop)
    if ($fwProducts.Count -eq 0) {
        $summary.ThirdPartyFW = "None (Windows Defender)"
        Add-Line "[OK] No third-party firewall registered (Windows Defender Firewall active)." "Green"
    } else {
        $summary.ThirdPartyFW = (($fwProducts | ForEach-Object { $_.displayName }) -join ", ")
        foreach ($fw in $fwProducts) {
            Add-Line "[WARN] Third-party firewall detected: $($fw.displayName) (state: $($fw.productState))" "Yellow"
            Add-Line "       Note: Third-party firewalls can override Windows Firewall rules and block Radmin/game traffic." "Yellow"
        }
    }
} catch {
    Add-Line "[INFO] Could not query SecurityCenter2 FirewallProduct ($($_.Exception.Message))." "Gray"
}

# 5. Host Local Socket Binding Check (with Process Name & IPv6-only detection)
if ($Role -eq "Host" -and $portsToCheck.Count -gt 0) {
    Add-Line "`n--- Host Listening Socket Check ---" "Yellow"
    foreach ($pObj in $portsToCheck) {
        $pNum = [int]$pObj.port
        $proto = $pObj.protocol
        if ($proto -eq "TCP") {
            $listeners = @(Get-NetTCPConnection -LocalPort $pNum -State Listen -ErrorAction SilentlyContinue)
        } else {
            $listeners = @(Get-NetUDPEndpoint -LocalPort $pNum -ErrorAction SilentlyContinue)
        }
        if ($listeners.Count -eq 0) {
            Add-Line "[INFO] No process currently listening on $proto/$pNum (start hosting in-game to verify)." "Yellow"
        } else {
            $hasIpv4Radmin = $false
            foreach ($l in $listeners) {
                $addr = $l.LocalAddress
                $proc = Get-Process -Id $l.OwningProcess -ErrorAction SilentlyContinue
                $procLabel = if ($proc) { "PID $($l.OwningProcess) - $($proc.ProcessName)" } else { "PID $($l.OwningProcess)" }

                if ($addr -eq "0.0.0.0" -or $addr -like "26.*") {
                    $hasIpv4Radmin = $true
                    Add-Line "[OK] Listening on IPv4 $proto ${addr}:$pNum ($procLabel)" "Green"
                } elseif ($addr -eq "::" -or $addr -eq "::1") {
                    Add-Line "[INFO] IPv6 listener on $proto [${addr}]:$pNum ($procLabel)" "Yellow"
                } else {
                    Add-Line "[WARN] Bound ONLY to $proto ${addr}:$pNum ($procLabel) - NOT 0.0.0.0 or 26.x.x.x!" "Red"
                }
            }
            if (-not $hasIpv4Radmin) {
                Add-Line "[WARN] No IPv4 (0.0.0.0 or 26.x.x.x) listener found on $proto/$pNum! Radmin VPN is IPv4-only." "Red"
            }
        }
    }
}

# 6. Client Connectivity, Locale-Safe MTU & Port Check
if ($HostIp) {
    Add-Line "`n--- Host Reachability & MTU Check ($HostIp) ---" "Yellow"
    $pingOk = Test-Connection -ComputerName $HostIp -Count 2 -Quiet -ErrorAction SilentlyContinue
    if ($pingOk) {
        $summary.HostPing = "OK"
        Add-Line "[OK] Standard ping to $HostIp succeeded." "Green"

        # Locale-safe MTU fragmentation test (1372 payload + 28 IP/ICMP header = 1400 bytes)
        $mtuOut = (& ping.exe $HostIp -n 2 -f -l 1372 2>&1) | Out-String
        if ($LASTEXITCODE -ne 0 -or $mtuOut -notmatch "TTL=") {
            $summary.Mtu1372Test = "FAIL (Fragmented/Blocked)"
            Add-Line "[WARN] MTU test (ping -f -l 1372) failed or fragmented! Large packets may drop during loading." "Yellow"
            Add-Line "       Suggested fix: Run Fix-RadminEnv.ps1 -Apply -Mtu 1400 (as Admin)." "Yellow"
        } else {
            $summary.Mtu1372Test = "OK"
            Add-Line "[OK] MTU test (1372 payload, DF set) passed." "Green"
        }
    } else {
        $summary.HostPing = "FAIL"
        $summary.Mtu1372Test = "Skipped (Ping failed)"
        Add-Line "[FAIL] Ping to $HostIp failed. Check Radmin Private Network state, run Fix-RadminEnv.ps1 -Apply -AllowPing on Host, or check third-party AV firewall." "Red"
    }

    foreach ($pObj in $portsToCheck) {
        $pNum = [int]$pObj.port
        $proto = $pObj.protocol
        if ($proto -eq "TCP") {
            $tcp = Test-NetConnection -ComputerName $HostIp -Port $pNum -WarningAction SilentlyContinue
            if ($tcp.TcpTestSucceeded) {
                Add-Line "[OK] TCP port $pNum on $HostIp is reachable." "Green"
            } else {
                Add-Line "[INFO] TCP port $pNum on $HostIp did not respond (verify Host is running and listening on IPv4 0.0.0.0 or $HostIp)." "Yellow"
            }
        } else {
            Add-Line "[INFO] UDP/$pNum cannot be probed reliably via TCP Test-NetConnection; verify Host UDP socket and test in-game Direct IP." "Gray"
        }
    }
}

Add-Line "`n=== Check Complete ===" "Cyan"

# 7. Save shareable report with Quick Diff Summary at the top
if ($SaveReport -or $ReportPath) {
    if (-not $ReportPath) {
        $ts = Get-Date -Format "yyyyMMdd-HHmmss"
        $ReportPath = Join-Path (Get-Location) "radmin-report-$Role-$ts.txt"
    }
    $out = [System.Collections.Generic.List[string]]::new()
    $out.Add("=== QUICK DIFF SUMMARY (Share With Friend) ===")
    foreach ($k in $summary.Keys) {
        $out.Add(("{0,-18}: {1}" -f $k, $summary[$k]))
    }
    $out.Add("")
    $out.Add("=== FULL DETAILS ===")
    foreach ($l in $detailLines) { $out.Add($l) }

    $out | Set-Content -Path $ReportPath -Encoding UTF8
    Write-Host "[OK] Shareable report saved to: $ReportPath" -ForegroundColor Green
}

if ($radminIp.Count -eq 0) { exit 1 }
exit 0
