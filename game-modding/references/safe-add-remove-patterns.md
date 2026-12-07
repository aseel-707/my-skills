# Safe Add & Soft-Remove Engineering Patterns

Reference patterns for Phase 4 of the `game-modding` skill.

---

## 1. Safe Removal ("Soft-Remove" at the Source)

**Never delete an item/NPC/asset ID directly from game tables if saves or quests reference it.**

### A) Harmony (Unity Mono & IL2CPP)
* **Why `Prefix -> return false` is dangerous:**
  * Skipping `Awake`, `Start`, constructors, or initialization methods leaves fields uninitialized (`NullReferenceException` later) and **breaks other installed mods** whose patches never run.
* **Correct Pattern:**
  1. **Remove at the source:** Use a **Postfix** on loot table generators, shop stock builders, recipe lists, or spawn pools to filter out the unwanted ID—leaving the item definition itself intact for existing saves.
  2. **Toggleable via `ConfigEntry<bool>`:** Gate every addition and removal behind a BepInEx `ConfigEntry<bool>` so players can toggle it without rebuilding the DLL.
  3. **Multi-mod etiquette:** Prefer `Postfix` or `Transpiler` over `Prefix -> false`. When `Prefix -> false` is unavoidable on a non-void method, **always assign `__result`** and set an explicit `[HarmonyPriority(Priority.Low)]` or `[HarmonyPriority(Priority.High)]`.

### B) Unreal Engine
* **No true delete in `.pak`:** You cannot delete an asset from a base `.pak` via a mod `.pak`. Replace it with a **valid empty Stub asset** of the exact same class/type so hard references do not crash asset loading.
* **DataTable conflict avoidance:** Last-loaded `.pak` wins the entire `UDataTable` asset (breaking compatibility with other mods). Prefer **runtime row injection/removal via UE4SS** over shipping a modified `.uasset` DataTable.

### C) Asset-Level Soft-Remove
* When a texture or audio clip must be silenced/hidden without breaking archive tables or CRCs, replace it with a valid **1x1 transparent PNG** or **0.1s silent WAV/OGG** matching the expected format/channel layout.

---

## 2. Unity IL2CPP-Specific Traps

1. **Method Inlining:** IL2CPP aggressively inlines small getters and helper methods into their callers. A Harmony patch on an inlined method appears to attach cleanly yet **never fires**.
   * *Rule:* Always verify a log line inside your Vertical Slice patch. If it never fires, patch the **caller** method instead.
2. **Generic Sharing:** Generic methods sharing native code in IL2CPP can cause one patch to hit unintended type instantiations or fail silently. Avoid patching open generic methods when a concrete caller exists.
3. **Custom `MonoBehaviour` Injection:** Call `ClassInjector.RegisterTypeInIl2Cpp<MyComponent>()` during plugin load **before** calling `AddComponent<MyComponent>()`. Custom IL2CPP scripts cannot be baked directly onto AssetBundle prefabs—build scriptless prefabs and attach components at runtime.
4. **IL2CPP Garbage Collection:** If an `Il2CppObjectBase` is referenced only from managed C# code, IL2CPP's native GC may collect it prematurely. Keep an explicit native reference (e.g., parented `GameObject` with `DontDestroyOnLoad` or stored in an `Il2CppSystem.Collections.Generic.List`).

---

## 3. Clean Addition Checklist (Full 5-Layer Wiring)

Before shipping any added item, enemy, or UI element, verify all 5 layers:
1. **Unique Namespaced ID:** Prefix with mod ID (`mymod_sword_01`) and **append only** to the end of indexed arrays/enums.
2. **Asset Loading:** Loaded from mod `AssetBundle` / `LoadContentCatalogAsync` / `.pak+.utoc+.ucas` / `.pck` (never mutating base game archives).
3. **Database Registration:** Registered cleanly at startup/load hook with idempotency check (safe on return-to-main-menu reload!).
4. **Gameplay Entry Point:** Wired into shop/crafting/spawn/UI with `ConfigEntry<bool>` toggle.
5. **Save Safety:** Verified against [Save Safety](./save-safety.md) and the **Mod-Off Load Test**.
