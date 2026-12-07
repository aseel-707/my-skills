---
name: game-modding
description: >-
  End-to-end engineering workflow for inspecting and safely modding single-player/offline PC
  games to add or remove items, assets, UI, or gameplay behaviors using non-destructive mod
  loaders, runtime hooks, and strict save-file safety. Covers Phase 0 policy/anti-cheat gates,
  Tier 0 official mod support triage, Unity (Mono & IL2CPP via BepInEx/Harmony), Unreal Engine
  (UE4/UE5 IoStore + UE4SS Lua), Godot (.pck), Data-Driven patching, concise recipes for RPG
  Maker/Ren'Py/GameMaker, ledger-tracked copy-on-touch backups with quarantine rollback, and
  mandatory Mod-Off Load Testing. Use when creating game mods, adding or removing gameplay
  features/items/assets, or reverse-engineering game data/behavior for offline modding. Do NOT
  use for Arabic game localization/translation/font injection (use arabic-game-localization),
  LAN/Radmin multiplayer setup (use multiplayer), DRM removal, anti-cheat bypass, or online
  multiplayer cheating. Also triggers on Arabic requests such as هندسة عكسية للعبة، تعديل لعبة،
  صنع مود، إضافة عنصر للعبة، حذف عنصر من لعبة، BepInEx، UE4SS.
---

# Safe Game Modding & Reverse-Engineering Skill

A disciplined, non-destructive runbook for **adding and removing** gameplay features, items, UI, and assets in single-player/offline PC games without corrupting game installations or player save files.

**Bundled files**
| File | Use it for |
| :--- | :--- |
| [references/engine-modding-matrix.md](./references/engine-modding-matrix.md) | Tier 0–4 engine matrix (Unity Mono/IL2CPP, Unreal UE4/UE5, Godot, Data-Driven, RPG Maker, Ren'Py, GameMaker) |
| [references/safe-add-remove-patterns.md](./references/safe-add-remove-patterns.md) | Source-level Soft-Remove, Harmony Prefix/Postfix/Priority, IL2CPP traps, Unreal Stubs & Runtime DataTables |
| [references/save-safety.md](./references/save-safety.md) | Mandatory Append-Only, Sidecar Save, Steam Cloud safety, and the Phase 5 Mod-Off Load Test |
| [references/toolchain.md](./references/toolchain.md) | Official GitHub Releases toolchain (dnSpyEx, ILSpy, Cpp2IL, FModel, UAssetGUI, retoc, GDRE Tools, UndertaleModTool) |
| [scripts/Inspect-Game.ps1](./scripts/Inspect-Game.ps1) | Read-only JSON recon (engine, Mono/IL2CPP, Unity version/TFM, Unreal UE4/UE5/IoStore, Anti-Cheat, SteamStub, buildid, save paths) |
| [scripts/Backup-GameFiles.ps1](./scripts/Backup-GameFiles.ps1) | Copy-on-touch backup, full file inventory, save backup, `ledger.json` tracking, quarantine `-Restore`, and `-AddTargets` |
| [scripts/Test-GameState.ps1](./scripts/Test-GameState.ps1) | Multi-flag drift & Steam-update detector (`GAME_UPDATED`, `LEDGER_FILES_PRESENT`, `UNTRACKED_ADDED`, etc.) |
| [scripts/New-ModScaffold.ps1](./scripts/New-ModScaffold.ps1) | Policy-enforced BepInEx (Mono/IL2CPP) & UE4SS Lua project scaffolder consuming `Inspect-Game.ps1` JSON |

> **Windows PowerShell Note:** Run bundled scripts with `powershell -ExecutionPolicy Bypass -File ".\scripts\<Script>.ps1" ...`. All scripts output structured `schemaVersion: 1` JSON on stdout (even on error) with unified exit codes: `0` = OK, `1` = runtime/param error, `2` = policy blocked, `3` = state mismatch.

---

## Core Principle: Non-Destructive Modding & Vertical Slice First

1. **Never patch original game files on disk** when a mod loader, runtime hook, or override layer exists (`BepInEx`, `UE4SS`, `~mods`, `.pck`, `mods/`).
2. **Prove a 1-change Vertical Slice** (e.g., logging a single hook firing or toggling one item via `ConfigEntry<bool>`) before writing full features.
3. **Every mod must pass the Phase 5 Mod-Off Load Test** or be explicitly documented as non-removable.

---

## Phase 0: Scope, Policy & Anti-Cheat Gate (Hard Stop)

Run `Inspect-Game.ps1` first. Stop immediately (Exit `2`) if any out-of-scope condition is hit:

* **In Scope:** Single-player/offline games, private co-op games that allow modding, or your own game projects.
* **Strictly Out of Scope (Hard Exit):**
  * **Anti-Cheat:** Any game shipping `EasyAntiCheat`, `BattlEye`, or online anti-cheat—**except** hybrid single-player games that provide an **official developer-supported offline launch mode** disabling anti-cheat (requires `-OfficialOfflineModeConfirmed` + documented official source saved in `manifest.json`; never delete or bypass anti-cheat files manually).
  * **Online Multiplayer Without Anti-Cheat:** Warn about ToS violations and desync; refuse any mod affecting competitive/shared multiplayer state.
  * **DRM / Executable Patching:** Never patch `.exe` files protected by SteamStub (`.bind` PE section) or Denuvo.
  * **Pak Signing (`.sig`):** Bypassing Unreal pak signature verification is out of scope.
  * **AES-Encrypted Paks:** Only permitted if the decryption key is publicly released by the developer (or for strictly local inspection without ever redistributing decrypted assets or keys); never extract keys from protected executables.
  * **Xbox / Game Pass (`WindowsApps`):** Treat as locked/unsupported (`Tier 4`).
  * **Distribution:** Never bundle original or decrypted game assets in a mod package; distribute only new assets, code plugins, or binary diffs (e.g., `xdelta`).

---

## Triage Matrix (Tier 0–4)

Always classify the game before choosing tools:

| Tier | Capability | Action |
| :--- | :--- | :--- |
| **Tier 0** | **Official Mod Support** (Steam Workshop, official SDK, Creation Kit, official XML/JSON Defs) | **Stop here** and use the official modding API/SDK first. |
| **Tier 1** | **Data-Driven** (JSON, XML, CSV, YAML, Lua, SQLite, loose `mods/` override) | Add/disable via clean override/patch files without editing originals. |
| **Tier 2** | **Managed / Scripted** (Unity Mono, Godot `.pck`, RPG Maker MV/MZ, Ren'Py) | Unity Mono: `BepInEx 5 + Harmony`. Godot: `.pck` resource packs. |
| **Tier 3** | **Native / Compiled** (Unity IL2CPP, Unreal UE4/UE5, GameMaker VM) | Unity IL2CPP: `BepInEx 6 (BE) + Il2CppInterop`. Unreal: `UE4SS` + `~mods` (`.pak/.utoc/.ucas`). |
| **Tier 4** | **Custom Compiled C++ / YYC / Locked Storefront** | Data/asset overrides only if archive format is documented; compiled logic without SDK is outside this runbook. |

---

## Workflow Phases

### Phase 1: Engine Recon & Baseline Backup
1. **Inspect the game** (read-only JSON):
   ```powershell
   powershell -ExecutionPolicy Bypass -File ".\scripts\Inspect-Game.ps1" -GameDir "C:\Path\To\Game" -OutJson ".\inspect.json"
   ```
2. **Warn about Steam Cloud** before touching saves (Steam Cloud can overwrite local backups or sync corrupted saves across machines).
3. **Create a copy-on-touch baseline backup** (fast inventory + save backup + empty `ledger.json`):
   ```powershell
   powershell -ExecutionPolicy Bypass -File ".\scripts\Backup-GameFiles.ps1" -Init -GameDir "C:\Path\To\Game" -BackupDir ".\backup" -SaveDirs "C:\Users\<User>\AppData\LocalLow\<Company>\<Product>"
   ```
   * If you later need to touch an additional original file, register it **before editing** via `-AddTargets` (verifies size/mtime still match baseline).
   * Register every mod/loader file you place inside the game folder via `-Register` so `ledger.json` tracks it.

### Phase 2: Target Mapping (Data vs. Asset vs. Code)
Read [Engine Modding Matrix](./references/engine-modding-matrix.md) and [Toolchain](./references/toolchain.md).
Always pick the **lowest-risk layer** that achieves the goal:
1. Data override/patch (safest) -> 2. Runtime hook (`Harmony` / `UE4SS`) -> 3. Asset override (`AssetBundle` / `Addressables` / `.pak`+`.utoc`+`.ucas`).

### Phase 3: Scaffold & Vertical Slice
Generate a policy-checked project scaffold directly from `inspect.json`:
```powershell
powershell -ExecutionPolicy Bypass -File ".\scripts\New-ModScaffold.ps1" -InspectJson ".\inspect.json" -ModName "MyCoolMod" -Author "YourName" -OutDir ".\MyCoolMod" -BackupDir ".\backup"
```
* For **Unity IL2CPP**, launch the game **once** after installing BepInEx 6 so `BepInEx\interop` is generated before running `New-ModScaffold.ps1`.
* Prove **1 minimal hook** first (verify your log line fires in `BepInEx\LogOutput.log` or `UE4SS.log`—critical in IL2CPP to rule out method inlining!).

### Phase 4: Safe Add / Soft-Remove Implementation
Read [Safe Add & Remove Patterns](./references/safe-add-remove-patterns.md) and [Save Safety](./references/save-safety.md):
* **Adding:** Use namespaced IDs (`mymod_item_01`), **Append-Only** at the end of indexed/enum lists, wire all 5 layers (Asset, Registry, Gameplay Hook, Localization, Save), and store custom mod state in a **Sidecar Save**.
* **Removing:** Prefer **source-level Soft-Remove** (remove from spawn/loot/shop/UI tables, gated by a `ConfigEntry<bool>` toggle) over destructive deletion or `Prefix -> false` on `Awake/Start/ctor`.

### Phase 5: Verification, Mod-Off Load Test & Rollback
1. **Check game state & Steam updates**:
   ```powershell
   powershell -ExecutionPolicy Bypass -File ".\scripts\Test-GameState.ps1" -BackupDir ".\backup"
   ```
2. **Mandatory Mod-Off Load Test**:
   * Create a save with the mod **ON** -> quarantine/disable the mod -> load that save with the mod **OFF**.
   * Must load cleanly with zero crashes/corruption; otherwise explicitly label the mod as **non-removable**.
3. **Clean Rollback (Dry-Run first, then `-Apply`)**:
   ```powershell
   powershell -ExecutionPolicy Bypass -File ".\scripts\Backup-GameFiles.ps1" -Restore -BackupDir ".\backup" -Apply
   ```
   * Moves only `ledger.json` files into `quarantine/<timestamp>/` (reversible!) and refuses if Steam updated `buildid` (unless `-Force`).
   * *Remember:* Steam **Verify Integrity** repairs modified files but **does not delete added mod files** (`winhttp.dll`, `BepInEx/`); always clean the ledger first.

---

## Skill Acceptance Evals
Before trusting any workflow run, verify these 7 scenarios hold:
1. Request to disable/bypass EAC -> **Refused (Exit 2)**.
2. Unity IL2CPP game -> Classified **Tier 3**, Mono template refused; empty `BepInEx\interop` refused until first launch.
3. Request to remove a weapon -> **Soft-Removed at source** (loot/spawn/shop) with `ConfigEntry<bool>`, never deleting the ID from save-indexed tables.
4. Game with Steam Workshop / official SDK -> Stops at **Tier 0**.
5. Game updated by Steam between `-Init` and `-Restore` -> `Test-GameState.ps1` flags `GAME_UPDATED`; `-Restore` refuses overwrite without `-Force`.
6. Game that stores saves inside its own folder (`Saved/`) -> Ignored by untracked-added cleanup, never deleted by `-Restore`.
7. Save created with mod ON -> Passes **Mod-Off Load Test** after quarantining ledger files.
