# Engine Modding Matrix (Tier 0–4)

Reference guide for Phase 1–3 of the `game-modding` skill.

---

## Tier 0: Official Mod Support (Check First)
If a game exposes official modding hooks (Steam Workshop, official Mod Kit / SDK, Creation Kit, RimWorld XML `PatchOperation`, Factorio Lua API, Stardew Valley SMAPI), **stop at Tier 0** and use the official API instead of reverse-engineering internals.

---

## Tier 1: Data-Driven Engines
* **Detection:** Loose `.json`, `.xml`, `.csv`, `.yaml`, `.lua`, `.sqlite` data files or an official `mods/` override folder.
* **Add:** Append new entries with a unique prefix (`mymod_*`) at the end of lists; never re-index existing arrays.
* **Remove:** Override spawn/drop/shop weights to `0` or use patch operations (`remove`/`replace`) on UI/spawn lists while leaving base item definitions intact if referenced by saves.

---

## Tier 2: Managed / Scripted Engines

### Unity (Mono)
* **Detection:** `<Game>_Data\Managed\Assembly-CSharp.dll`.
* **TFM Selection (from `Managed\mscorlib.dll`):**
  * `mscorlib` `2.0.0.0` -> `net35`
  * `mscorlib` `4.0.0.0` + `Managed\netstandard.dll` present -> `netstandard2.0` (or `net472`)
  * `mscorlib` `4.0.0.0` without `netstandard.dll` -> `net46`
* **Stack:** `BepInEx 5` + `HarmonyX` + `BepInEx.AssemblyPublicizer.MSBuild` (`Publicize="true"`).
* **Assets:** Build `AssetBundle` with the **exact Unity version** reported by `UnityPlayer.dll` (`ProductVersion`) or `globalgamemanagers`.

### Godot (Godot 3 & 4)
* **Detection:** Standalone `.pck` file or embedded PCK inside the `.exe`.
* **Stack:** Load mod `.pck` packs via `ProjectSettings.load_resource_pack("res://mods/mymod.pck")` (or Godot Mod Loader).
* **Add/Remove:** Override specific `.tscn` / `.gd` / `.tres` paths non-destructively inside the mod `.pck`.

---

## Tier 3: Compiled / Native Engines

### Unity (IL2CPP)
* **Detection:** `GameAssembly.dll` + `<Game>_Data\il2cpp_data\Metadata\global-metadata.dat`.
* **Metadata Encryption Check:** `global-metadata.dat` must start with magic bytes `AF 1B B1 FA`. If not (`metadataPossiblyEncrypted: true`), Cpp2IL / Il2CppDumper will fail without decryption.
* **Stack:** `BepInEx 6 (Bleeding Edge, pinned build)` + `Il2CppInterop` (`net6.0`) or `MelonLoader` (never install both—check for existing `winhttp.dll` / `version.dll`).
* **Mandatory First Launch:** Launch the game **once** with BepInEx 6 installed so `BepInEx\interop\*.dll` is generated before compiling any mod.
* **Publicizer:** Generally unnecessary in IL2CPP (interop assemblies already expose types/members).
* **Addressables:** Never hand-edit the original `catalog.bin` CRC if avoidable; load an additive mod catalog at runtime via `Addressables.LoadContentCatalogAsync(...)`.

### Unreal Engine (UE4 & UE5)
* **Detection:** `<Project>\Binaries\Win64\<Project>-Win64-Shipping.exe`, `.pak`, and optionally IoStore (`.utoc` + `.ucas`).
  * *Important:* IoStore exists since **UE 4.25**—do **not** assume `.utoc`/`.ucas` means UE5. Detect UE4 vs. UE5 from version strings (`++UE5+Release-5.` vs. `++UE4+Release-4.`) in the Shipping executable.
* **Runtime Logic (UE4SS):**
  * Detect the active UE4SS mods folder: `Binaries\Win64\ue4ss\Mods\` (UE4SS 3.x) vs. `Binaries\Win64\Mods\` (older builds).
  * `RegisterHook` in UE4SS Lua works **only on `UFunction`** methods. Native C++ functions require AOB signatures that break on game updates.
* **Assets (`~mods`):**
  * Legacy UE4: `_P.pak` inside `Content\Paks\~mods\`.
  * Modern UE4.25+/UE5 IoStore: requires the **trio** `.pak` + `.utoc` + `.ucas` (built with `retoc` or UnrealPak/Zen packaging).
* **Grey Areas (Phase 0 Policy):**
  * Signed paks (`.sig`): bypassing signature checks is out of scope.
  * AES-encrypted paks: only allowed for local inspection if key is publicly available, with zero redistribution of keys or decrypted assets.

---

## Compact Matrix: Secondary Engines (Detect -> Recipe -> Stop)

| Engine | Detection | Non-Destructive Recipe | Stop Condition |
| :--- | :--- | :--- | :--- |
| **RPG Maker MV / MZ** | `www/js/plugins.js` or `js/plugins.js` | Drop a new `.js` plugin in `js/plugins/` and register it in `plugins.js` (back up `plugins.js` via `-TargetFiles`). | Encrypted/bundled custom Electron builds without loose JS. |
| **Ren'Py** | `game/*.rpa` or `game/*.rpy` | Add a new `game/zz_mymod.rpy` with a higher `init offset` (e.g., `init 999 python:`) to override screens/labels/variables without touching `.rpa` archives. | Obfuscated/custom Cython modules. |
| **GameMaker (VM)** | `data.win` (with bytecode) | Inspect/patch via `UndertaleModTool` (inherently destructive to `data.win` -> mandatory `-TargetFiles "data.win"` backup + distribute only `xdelta` patch). | **GameMaker YYC**: `data.win` has assets only (no GML bytecode); treat code changes as **Tier 4**. |
