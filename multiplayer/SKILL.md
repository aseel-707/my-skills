---
name: multiplayer
description: >-
  End-to-end engineering and networking workflow for enabling and troubleshooting multiplayer
  in PC games over Radmin VPN (virtual LAN). Covers game networking triage (Native LAN/Direct IP,
  Online/P2P, Local Co-op/Split-Screen, and Pure Single-Player), Windows network pre-flight
  (Radmin 26.x.x.x adapter and RvControlSvc verification, competing virtual/VPN adapter detection,
  disabling Automatic Metric, third-party antivirus firewall detection, Radmin-scoped Windows
  Firewall rules for apps/ports/ICMP, MTU fragmentation checks and fixes, Host/Client shareable
  diagnostic reports), official engine/host/client setup (Unreal OnlineSubsystemNull, Unity,
  Godot, Source, Dedicated Servers, Dev-mode Direct-IP transport for Steam co-op playtesting,
  Steam Remote Play Together, Sunshine+Moonlight, Parsec, Nucleus Co-op, legacy
  DirectPlay/IPX/WinIPBroadcast), live IPv4/IPv6 socket binding checks (netstat -ano), version/mod
  mismatch checks, and post-session firewall cleanup. Use whenever setting up multiplayer over
  Radmin VPN, fixing LAN games that do not show up in the server browser, binding dedicated
  servers to Radmin, testing pre-release co-op games over Radmin, or turning local co-op into
  online play. Also triggers on Arabic requests such as تشغيل لعبة مولتي بلير، رادمن، Radmin VPN،
  ربط لعبة LAN، فتح سيرفر محلي، لعب جماعي.
---

# Radmin VPN LAN Multiplayer Skill

A focused, diagnostic-first runbook for getting PC games working reliably in multiplayer over **Radmin VPN** (`26.0.0.0/8`, IPv4) using **official and clean methods only**.

**Bundled files**
| File | Use it for |
| :--- | :--- |
| [references/engine-and-coop-patterns.md](./references/engine-and-coop-patterns.md) | Official engine setup, legacy IPX/WinIPBroadcast, Local Co-op, Dev-mode Direct-IP playtesting |
| [references/games.json](./references/games.json) | Verified game profiles (tier, TCP/UDP ports, notes) consumed by both scripts via `-Game` |
| [scripts/Check-RadminEnv.ps1](./scripts/Check-RadminEnv.ps1) | Read-only Host/Client diagnostics, virtual-adapter & AV firewall detection, locale-safe MTU test, diff-friendly report |
| [scripts/Fix-RadminEnv.ps1](./scripts/Fix-RadminEnv.ps1) | Admin-only remediation (`-Apply` required), Radmin-scoped (`26.0.0.0/8`) rules for `-GameExe`/`-Game`/`-Port`/`-AllowPing`, `-Mtu`, JSON backup, `-Rollback`, `-Cleanup` |

---

## Core Principle: Triage Before Configuring

**Never assume a game supports LAN out of the box.**
Classify the game into one of four tiers first:

| Tier | Game Capability | Strategy |
| :--- | :--- | :--- |
| **Tier 1** | Native LAN or Direct IP | Configure Radmin + Metric + Firewall, then host/join on `26.x.x.x` |
| **Tier 2** | Online-only P2P / Matchmaking (Steam, Epic, Photon) | Use an official **Dedicated Server**, engine LAN subsystem (`OnlineSubsystemNull`), or a **Dev-mode Direct-IP transport** (compiled out of release builds) if testing your own game |
| **Tier 3** | Local Co-op / Split-Screen only | Pair Radmin VPN with **Sunshine + Moonlight** (or **Parsec**), **Steam Remote Play Together**, or **Nucleus Co-op** |
| **Tier 4** | Pure Single-Player (no networking code) | **Explicit Exit**: No network-level solution via Radmin. Search for an existing community co-op mod; if none exists, this is a standalone game-dev/modding project outside this runbook. |

---

## Workflow Phases

### Phase 1: Game & Engine Reconnaissance
Before changing Windows network settings:
1. **Classify the game (Tier 1–4)**: If Tier 4 (pure single-player with no networking), stop here and report clearly.
2. **Verify Radmin Network Type & Tunnel**:
   * Always use a **Private Network** in Radmin VPN with friends (not a public **Gaming Network**, where Radmin's built-in filter blocks non-whitelisted ports).
   * Confirm Radmin shows a **Direct** connection (not **Relayed**, which increases latency/packet loss under strict symmetric NAT/CGNAT).
3. **Check `references/games.json`**: Look up verified ports/protocols, or identify the engine (`UnityPlayer.dll`, `Engine/Binaries`, `.pck`, `tier0.dll`, legacy `dplay*.dll`/IPX) and confirm ports from official docs before adding new entries.

---

### Phase 2: Windows & Radmin Pre-Flight
Run the read-only diagnostic script on **both Host and Client** and share the generated report to compare environments in seconds:

```powershell
# On Host (with game profile & shareable diff report):
powershell -ExecutionPolicy Bypass -File ".\scripts\Check-RadminEnv.ps1" -Role Host -Game "terraria" -SaveReport

# On Client (checks ping, locale-safe MTU 1372 fragmentation, and TCP game ports):
powershell -ExecutionPolicy Bypass -File ".\scripts\Check-RadminEnv.ps1" -Role Client -HostIp "26.x.x.x" -Game "terraria" -SaveReport
```

What `Check-RadminEnv.ps1` catches automatically:
1. **Radmin Service & Connection State**: Checks `RvControlSvc` and separates a real `26.x.x.x` assignment from a disconnected/APIPA (`169.254.x.x`) Radmin adapter.
2. **Priority-Stealing Virtual/VPN Adapters**: Flags `vEthernet` (Hyper-V/WSL/Docker), VirtualBox, VMware, Hamachi, ZeroTier, Tailscale, WireGuard, and OpenVPN adapters holding a lower metric than Radmin.
3. **Third-Party Antivirus Firewalls**: Queries `root/SecurityCenter2 FirewallProduct` (Kaspersky, ESET, Avast, Norton, Bitdefender, etc.) because they can silently override Windows Firewall.
4. **Automatic Metric, MTU, Profile & Existing Rules**: Reports `AutomaticMetric`, `NlMtu`, `Public`/`Private` profile, Windows Firewall state, and active `Radmin-LAN:*` rules.

To apply fixes safely (Administrator PowerShell required; saves a JSON backup first; all inbound firewall rules are scoped strictly to `26.0.0.0/8` and prefixed with `Radmin-LAN:`):

```powershell
# Dry-run preview (makes NO changes):
powershell -ExecutionPolicy Bypass -File ".\scripts\Fix-RadminEnv.ps1" -Game "terraria" -AllowPing

# Apply fixes (disables AutomaticMetric, sets Metric=5, sets Private profile, opens game ports for 26.0.0.0/8):
powershell -ExecutionPolicy Bypass -File ".\scripts\Fix-RadminEnv.ps1" -Apply -Game "terraria" -AllowPing

# Or allow a specific executable, custom port, or lower MTU to 1400:
powershell -ExecutionPolicy Bypass -File ".\scripts\Fix-RadminEnv.ps1" -Apply -GameExe "C:\Path\To\Game.exe" -Mtu 1400

# Rollback every change (Metric, AutoMetric, MTU, Profile, and added Firewall rules) from backup JSON:
powershell -ExecutionPolicy Bypass -File ".\scripts\Fix-RadminEnv.ps1" -Rollback -BackupPath ".\radmin-backup-*.json"

# Post-session cleanup (preview first, then pass -Apply to delete all 'Radmin-LAN:*' rules):
powershell -ExecutionPolicy Bypass -File ".\scripts\Fix-RadminEnv.ps1" -Cleanup -Apply
```

---

### Phase 3: Apply Strategy by Tier (Official Paths Only)
Read [Engine, Legacy, Local Co-op & Dev Patterns](./references/engine-and-coop-patterns.md) for exact commands:
* **Tier 1 (Native LAN / Direct IP)**: Bind server to `0.0.0.0` or `26.x.x.x`; use Direct IP (`26.x.x.x:<port>`) or **WinIPBroadcast** for legacy LAN browsers.
* **Tier 2 (Online / Dedicated / Dev Playtest)**: Run an official Dedicated Server, `OnlineSubsystemNull`, or a compile-time-gated (`#if DEVELOPMENT_BUILD`) Direct-IP transport switch when playtesting your own Steam co-op game over Radmin.
* **Tier 3 (Local Co-op / Split-Screen)**: Use **Sunshine + Moonlight** (over `26.x.x.x`), **Parsec**, **Steam Remote Play Together**, or **Nucleus Co-op**.

---

### Phase 4: Live Verification & Troubleshooting
Confirm connectivity in this exact order:
1. **ICMP & MTU Check**: Client runs `ping 26.x.x.x` and `ping 26.x.x.x -f -l 1372`.
   * If standard ping fails while Radmin is connected, run `Fix-RadminEnv.ps1 -Apply -AllowPing` or check third-party AV firewalls.
   * If ping works but `-f -l 1372` fails (symptoms: connects then drops or hangs on loading), run `Fix-RadminEnv.ps1 -Apply -Mtu 1400`.
2. **Host Socket Binding Check (`netstat -ano` & IPv4 Trap)**:
   With the game actively hosting, run on the Host:
   ```cmd
   netstat -ano | findstr :<PORT>
   ```
   Confirm the game process is listening on **IPv4** `0.0.0.0:<PORT>` or `26.x.x.x:<PORT>`:
   * **Wrong NIC trap**: Bound exclusively to Wi-Fi/Ethernet (`192.168.x.x` / `10.x.x.x`) -> use engine bind flag (`-MULTIHOME=26.x.x.x`, `server-ip=26.x.x.x`).
   * **IPv6-only trap**: Bound only to `[::]` or `[::1]` without an IPv4 listener -> Radmin VPN is **IPv4-only** (`26.0.0.0/8`); force IPv4 binding in server config/launch args.
3. **Client Port Reachability**: Test TCP ports via `Test-NetConnection -ComputerName 26.x.x.x -Port <PORT>`. Never trust TCP probes for UDP-only games—verify the Host UDP socket and test in-game Direct IP.
4. **LAN Browser Empty, Direct IP Works**: Confirm `AutomaticMetric` is `Disabled` on Radmin, check for priority-stealing `vEthernet`/VPN adapters, or use **WinIPBroadcast** / Direct IP.
5. **Pre-Launch Fullscreen Firewall Freeze**: Create the `Radmin-LAN:` firewall rule *before* launching fullscreen games so Windows Defender's "Allow access" prompt does not freeze the game behind fullscreen.
6. **Network Healthy, Join Still Fails (Version / Mod / Storefront Mismatch)**:
   If ping, MTU, and socket binding are all `[OK]` yet joining fails or times out in-game, check:
   * Identical game build/patch version across Host and Client (especially Steam vs. Epic vs. GOG vs. Game Pass).
   * Identical DLC/mod lists and load order.
   * Crossplay toggle compatibility (some games disable Direct IP when Crossplay is enabled).
