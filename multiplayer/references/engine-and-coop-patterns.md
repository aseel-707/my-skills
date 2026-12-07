# Engine, Legacy, Local Co-op & Dev Patterns for Radmin VPN

Official, clean reference patterns for Phase 3 of the `multiplayer` workflow.

---

## 0. Radmin Network Fundamentals
* **Private Network vs. Gaming Network**: Always create and join a **Private Network** with friends. Radmin's public **Gaming Networks** enforce a stricter built-in firewall filter that can block custom ports, dedicated servers, and dev builds.
* **IPv4 Only**: Radmin VPN operates strictly on IPv4 (`26.0.0.0/8`). Ensure game servers listen on `0.0.0.0` or `26.x.x.x` (not IPv6-only `[::1]` or physical NIC `192.168.x.x`).

---

## 1. Engine-Specific Multiplayer Patterns

### Unreal Engine (UE4 / UE5)
* **Direct Host / Join (Console or Launch Args)**:
  * Host: `open <MapName>?listen`
  * Client: `open 26.x.x.x` (or `open 26.x.x.x:7777`)
* **LAN-capable builds using `OnlineSubsystemNull`**:
  In `Config/DefaultEngine.ini` (back up first):
  ```ini
  [OnlineSubsystem]
  DefaultPlatformService=Null
  ```
* **Multi-homed binding (if `netstat -ano` shows binding to Wi-Fi/Ethernet instead of Radmin)**:
  Pass `-MULTIHOME=26.x.x.x` as a launch argument on the Host.

### Unity (Mirror, FishNet, Netcode for GameObjects, LiteNetLib)
* **Host Binding**: Prefer binding to `0.0.0.0` (all IPv4 interfaces) or explicitly `26.x.x.x`.
* **Client Connection**: Connect directly to `26.x.x.x` on the transport port (commonly `7777` for Mirror/NGO/LiteNetLib, or game-specific).
* **Dedicated Server / Online-only**: If the game uses Steamworks/Photon exclusively without a Direct IP transport, check whether an official Dedicated Server binary is available.

### Godot (Godot 3 & 4)
* Uses `ENetMultiplayerPeer` (`NetworkedMultiplayerENet` in Godot 3) over UDP.
* Host calls `create_server(port)` (binds all interfaces by default unless `set_bind_ip("26.x.x.x")` is set).
* Client calls `create_client("26.x.x.x", port)`.

### Source Engine (CS, Half-Life 2, Garry's Mod, Left 4 Dead)
* Host console:
  ```text
  sv_lan 0
  map <map_name>
  ```
  *(Or `sv_lan 1` when all players are on the same `26.0.0.0/8` virtual LAN subnet.)*
* Client console:
  ```text
  connect 26.x.x.x:27015
  ```

### Java / Dedicated Servers (Minecraft, Terraria, etc.)
* In `server.properties` / server config:
  * Leave `server-ip=` blank (binds `0.0.0.0`) or set `server-ip=26.x.x.x`.
  * Keep UPnP disabled (not needed over Radmin VPN).
  * Prefer opening the specific port via `Fix-RadminEnv.ps1 -Apply -Game "minecraft-java"` rather than allowing all traffic for `javaw.exe`.
  * Share `26.x.x.x:<port>` with clients.

---

## 2. Legacy Windows Games (DirectPlay, IPX & WinIPBroadcast)

* **DirectPlay (older 1998–2008 Windows games)**:
  * Enable **DirectPlay** under *Turn Windows features on or off -> Legacy Components -> DirectPlay* (or via `DISM /Online /Enable-Feature /FeatureName:DirectPlay /All`).
* **IPX/SPX games (e.g., Red Alert 2, classic C&C, StarCraft LAN)**:
  * Modern Windows lacks native IPX. Use **ipxwrapper** (`dpwsockx.dll`, `ipxwrapper.dll`, `wsock32.dll`, `ipxconfig.exe`) in the game directory and run `ipxconfig.exe` to select the **Radmin VPN** adapter as the primary interface.
* **WinIPBroadcast (Alternative to Metric Tweaking for LAN Discovery)**:
  * When an older game's LAN browser stays empty because it only sends UDP broadcast packets (`255.255.255.255`) to the primary NIC, run the open-source **WinIPBroadcast** service/utility. It forwards global broadcast packets across all active network adapters (including Radmin VPN) without requiring manual Interface Metric changes.

---

## 3. Tier 3: Local Co-op / Split-Screen Over Radmin

When a game only supports local couch co-op (no LAN or online code):

* **Sunshine + Moonlight (Best over Radmin VPN)**:
  1. Host installs **Sunshine** and ensures it is reachable on `26.x.x.x`.
  2. Client(s) install **Moonlight** and add Host manually using `26.x.x.x`.
* **Steam Remote Play Together**: Built-in Steam streaming for supported local co-op titles (does not require Radmin).
* **Parsec**: Low-latency remote desktop/controller streaming for local co-op.
* **Nucleus Co-op**: Splits a LAN-capable game into multiple local instances; can be combined with Radmin `26.x.x.x` binding when mixing local + remote LAN players.

---

## 4. Developer Mode: Testing Steam Co-op Games Over Radmin (Direct-IP Transport)

When developing a Steam co-op game (e.g., *The Eviction Company* or any Unity/Unreal/Godot Steam P2P project), Steam's P2P relay/lobby layer will not route over Radmin VPN directly. To playtest pre-release builds with friends over Radmin without Steam AppID/lobby friction:

1. **Add a Compile-Time Gated Direct-IP Transport**:
   * **Unity (Mirror / FishNet / NGO)**: Keep `FizzySteamworks` / `SteamNetworkingSockets` for release builds, and wrap the Direct-IP transport (`KCP`, `Telepathy`, `LiteNetLib`, or `UnityTransport`) strictly inside `#if DEVELOPMENT_BUILD || UNITY_EDITOR`.
   * **Unreal Engine**: Keep Steam subsystem for shipping builds, and gate any `OnlineSubsystemNull` / Direct-IP dev path strictly inside `#if !UE_BUILD_SHIPPING`.
   * **Godot**: Gate the `ENetMultiplayerPeer` Direct-IP path behind `OS.is_debug_build()` / debug export presets.
2. **Expose a Minimal Dev-Only Connect UI / CLI Arg**:
   * Host starts listening on `0.0.0.0:<port>` (e.g., `7777`).
   * Friends launch the **development build** with `--lan --connect 26.x.x.x:7777` (or enter `26.x.x.x` in a dev-only input box).
3. **Mandatory Security Rule (Compile Out Before Shipping)**:
   * **Never leave `--lan` or Direct-IP listening active as a runtime flag in release/shipping builds.** It must be stripped at compile time (`#if DEVELOPMENT_BUILD` / `#if !UE_BUILD_SHIPPING`); otherwise any end user in production could open an unauthenticated listening port bypassing Steam authentication.
4. **Adding a Dev Entry to `references/games.json`**:
   ```json
   {
     "id": "my-coop-dev",
     "name": "My Co-op Game (Dev Direct-IP)",
     "tier": 2,
     "ports": [
       { "port": 7777, "protocol": "UDP" }
     ],
     "notes": "Development build only (#if DEVELOPMENT_BUILD). Host binds 0.0.0.0:7777; friends join 26.x.x.x:7777."
   }
   ```

---

## 5. Manual Verification & MTU Commands

```powershell
# Check all connected adapters, metrics, AutomaticMetric, and current MTU
Get-NetIPInterface -AddressFamily IPv4 | Sort-Object InterfaceMetric | Format-Table ifIndex, InterfaceAlias, InterfaceMetric, AutomaticMetric, NlMtu, ConnectionState

# Detect third-party antivirus firewalls that can override Windows Firewall
Get-CimInstance -Namespace root/SecurityCenter2 -ClassName FirewallProduct | Select-Object displayName, productState

# Verify game listening IP & Port on Host (must be IPv4 0.0.0.0 or 26.x.x.x, NOT only 192.168.x.x or IPv6 [::1])
netstat -ano | findstr :<PORT>

# Test for MTU fragmentation (if game connects then drops or hangs on loading screen)
ping 26.x.x.x -f -l 1372

# Lower Radmin MTU to 1400 safely via PowerShell (or use Fix-RadminEnv.ps1 -Apply -Mtu 1400)
Set-NetIPInterface -InterfaceIndex <ifIndex> -AddressFamily IPv4 -NlMtuBytes 1400
```
