# Save-File Safety & Mandatory Mod-Off Load Test

Save corruption is the #1 irreversible failure mode in game modding. Treat every rule below as **mandatory**, not advisory.

---

## 1. The Three Mandatory Save Rules

### Rule 1: Append-Only for Indexed / Enum Lists
* Many games serialize inventory/item/quest IDs as **integer array indices or enum ordinals** rather than string keys.
* Inserting a new entry in the middle of a table shifts every subsequent ID, silently scrambling player inventories and quests.
* **Requirement:** Always append new entries **strictly at the end** of any list/table, and never reorder existing entries.

### Rule 2: Sidecar Save Pattern for Mod Data
* Serializers such as `BinaryFormatter`, `Easy Save 3 (ES3)`, `Json.NET` with `$type`, `Odin Serializer`, and Unreal `USaveGame` (`SoftObjectPath`) embed **type names or mod asset paths** inside the save file.
* If the player later uninstalls the mod, the base game fails to deserialize the unknown type or hits null `SoftObjectPath` references.
* **Requirement:**
  * Store custom mod state in a **separate Sidecar file** beside the vanilla save (e.g., `slot1.sav.mymod.json`), keyed by save slot/timestamp.
  * Never write custom mod C# classes directly into vanilla save graphs.
  * In Unreal `USaveGame`, guard all `SoftObjectPath` lookups with explicit null checks (`IsValid()`) or keep mod data in a sidecar file.

### Rule 3: Never Edit Encrypted / Checksummed Saves Directly
* Do not hand-edit binary/checksummed/encrypted save files as a default modding strategy; games reject tampered checksums or quarantine the slot.

---

## 2. Save Folder Discovery & Steam Cloud Safety

* **Saves live outside the game folder** in most modern PC games:
  * **Unity:** Read the 2 lines of `<Game>_Data\app.info` (`Company` and `Product`) -> `%USERPROFILE%\AppData\LocalLow\<Company>\<Product>`.
  * **Unreal:** `%LOCALAPPDATA%\<Project>\Saved\SaveGames` (or `<GameDir>\<Project>\Saved\SaveGames`).
  * **Common Windows paths:** `Documents\My Games\<Game>`, `%APPDATA%\<Game>`, `%LOCALAPPDATA%\<Game>`, or Steam `userdata\<UserId>\<AppId>\remote\`.
* **Steam Cloud Warning:**
  * Before testing a mod or running `-RestoreSaves`, **temporarily disable Steam Cloud** for that game (or back up saves outside Steam's synced path). Otherwise Steam Cloud may overwrite your restored backup or propagate a mod-corrupted save to all your PCs.

---

## 3. Phase 5 Mandatory Gate: The Mod-Off Load Test

Before declaring any mod complete:
1. Back up a clean vanilla save via `Backup-GameFiles.ps1 -Init ... -SaveDirs ...`.
2. Enable the mod, load the save, interact with the added/removed feature, and **save to a new slot**.
3. Disable/quarantine the mod (`Backup-GameFiles.ps1 -Restore -BackupDir ... -Apply`).
4. Launch the vanilla game and **load the save created while the mod was ON**.
5. **Pass condition:** Loads with zero crashes, zero missing/scrambled vanilla items, and clean logs.
6. **If it fails:** Fix the serialization path using Sidecar Save / Append-Only, **or** explicitly document in the mod README that the mod is **Non-Removable Once Saved**.
