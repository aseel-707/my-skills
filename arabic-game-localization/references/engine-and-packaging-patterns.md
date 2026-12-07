# Engine Reconnaissance, Font Injection & Packaging Patterns

Use this reference during Phase 1 (Recon), Phase 2 (Fonts/Encoding), and Phase 6 (Packaging & Rollback).

---

## 1. Engine Decision Matrix

| Engine / Renderer | Native Arabic RTL? | Typical Font Container | Recommended Strategy |
| :--- | :--- | :--- | :--- |
| **Custom C++ / Flash SWF (`DefineEditText`)** | No (LTR only) | `DefineFont3` inside `.swf` (`unicodefont.swf`, `fonts.swf`) | Embed an Arabic font (e.g., `Tahoma`, `Cairo`) into the SWF with JPEXS FFDec; run One-Way Visual Pipeline (`SmartWrap` + `Reshape` + `BiDi`). |
| **Unity (TextMeshPro / UGUI / UI Toolkit)** | No shaping out of the box (needs RTLTMPro or a HarfBuzz plugin) | Dynamic `TMP_FontAsset` + source `Font` (`.ttf` inside `resources.assets`/`sharedassets*.assets`) or SDF Atlas | Patch source `Font` data (`m_FontData`) with an Arabic TTF + register the dynamic fallback in `TMP Settings` (`m_fallbackFontAssets`), AND patch UI Toolkit `Font` assets; update Addressables `catalog.bin` CRC/size when editing `.bundle`s; run Visual Pipeline (`SmartWrap` + `Reshape` + `BiDi`). |
| **Unreal Engine (4/5)** | Yes (ICU/HarfBuzz) | `.ufont` / `.ttf` in `.pak` (`Localization/*.locres`) | Prefer native logical UTF-8 + Arabic composite font; verify shaping works in the shipping build during the Vertical Slice. |
| **Godot 4** | Yes (HarfBuzz + ICU via `TextServerAdvanced`) | `.ttf`/`.otf` in `.pck` | Use logical UTF-8 `.po`/`.csv` directly; verify `TextServerAdvanced` is the active text server. |
| **Godot 3** | No | `.ttf` / `DynamicFont` in `.pck` | Visual Pipeline, like a legacy LTR engine. |
| **GameMaker** | No built-in shaping | Font assets baked to texture pages | Visual Pipeline plus re-baked font pages that include the presentation forms. |
| **Ren'Py / HTML5 / RPG Maker MV-MZ** | Yes (Ren'Py with `config.rtl = True`; browser canvas shapes natively) | `.ttf`/`.woff2` | Logical UTF-8; confirm with the Vertical Slice. |
| **RPG Maker XP / VX / VX Ace** | No | System fonts via RGSS | Visual Pipeline; ship or point to an Arabic-capable font. |

---

## 2. Archive & Loose-File Traps

1. **Always inspect the archive index first**:
   * Parse the binary header/index of `.gpak`/`.pak`/`.pck` to learn exact relative mount paths (e.g., `swfs/unicodefont.swf` at game root, NOT `data/swfs/unicodefont.swf`).
   * Never ship duplicate guesses to multiple folders unless verified that two distinct loaders read both.
2. **Beware the `directory_iterator` Shadowing Trap**:
   * Many C++ engines scan a loose folder on disk (`std::filesystem::directory_iterator`) if it exists, and **stop reading** remaining sibling files of that folder from the packed archive.
   * **Fix**: Whenever overriding a single file inside a scanned directory (e.g., `data/characters/player.gon`), extract **all** sibling files from the player's own archive into that directory at install time, and record them so uninstall removes them again.
3. **Never touch save-coupled world layouts**:
   * Overriding structural files tied to existing save databases (SQLite `.sav` room grids, serialized level layouts) causes instant load crashes. Use minimal delta-patches on safe config files instead.
4. **Never leave extra files in live game directories**:
   * Engines that glob-load `*.csv` or `*.gon` will crash or load stale duplicates if you leave `combined_backup.csv` or `*.old` next to the active file. `ProjectAudit --game-dir` scans for these.

---

## 3. Flash / SWF Font Injection & `cmap` Verification

When localizing Flash/SWF-based engines (e.g., `glaielswf`):
1. **Embed the font with JPEXS FFDec**:
   * Find the target `DefineFont3` tag and its `characterId` first.
   * The reliable route is the FFDec GUI font editor (select the font → *Add characters* / *Embed from source font*, include `U+0600–06FF`, `U+FE70–FEFC`, plus any `U+FB50–FDFF` you emit) and then *Save as*.
   * For automation, check `java -jar ffdec.jar --help` on the installed version: CLI replacement (`-replace infile outfile <characterId> <file>`) reliably handles images, shapes, sounds and binary data, but font replacement support differs between versions. Verify the result instead of trusting the exit code.
2. **Verify `cmap` programmatically**: export the embedded font (FFDec → *Export* → TTF), then run `ProjectAudit --font exported.ttf` to assert that every code point you emit is covered. Never guess whether glyphs were embedded.
3. **Check config syntax & block order** (e.g., `.gon` / Glaiel Object Notation):
   * Preserve all existing language blocks (never overwrite the whole file with only `arabic`).
   * Place the `arabic` remap block in the exact section expected by the parser (e.g., before `font_adjustments`), and save with **UTF-8 without BOM** (`EF BB BF` breaks custom parsers with unexpected-token errors).

---

## 3B. Unity (IL2CPP / Addressables / TMP + UI Toolkit) Specific Traps

1. **Addressables `catalog.bin` CRC & Bundle-Size Verification**:
   * Editing a local Addressables bundle (e.g. `StreamingAssets/aa/StandaloneWindows64/localization-string-tables-english(en)_assets_all.bundle`) with `UnityPy` changes its CRC and byte size. Unity will refuse to load it with `CRC Mismatch` / `RemoteProviderException` and hang or crash the UI.
   * **Fix**: Locate the original little-endian `m_Crc` (4 bytes) and `m_BundleSize` (4 bytes, usually immediately adjacent) in `catalog.bin`; set `m_Crc = 0` (disables CRC check in `AssetBundle.LoadFromFileAsync`) or the exact new CRC, and update `m_BundleSize` to the new file size.
2. **Secondary `TextAsset` TSV/CSV Tables in `resources.assets`**:
   * Many Unity games store UI strings in an Addressables `StringTable` (`MainTable_en`) while keeping NPC dialogues, quests, events, and shop listings in `TextAsset` TSV/CSV files inside `resources.assets` (often with no `_en` suffix for English, and `_fr`/`_tr`/etc. for other languages).
   * **Fix**: Scan all `TextAsset` objects in `resources.assets`. Diff each English TSV against another official locale (e.g., `_tr`) to automatically identify translatable columns vs. non-translatable ID/logic columns (`QUEST_TYPE`, `QUEST_PARAMS`, `ITEM_ID`). Never insert raw `\t`, `\r`, or `\n` inside TSV cells—use `<br>` for pre-wrapping when rich text is active.
3. **Dual Font Pipeline (TMP + UI Toolkit) & `TMP Settings` Binary Offsets**:
   * Unity 6 / modern Unity games frequently use **both** TextMeshPro and UI Toolkit (`VisualElement`). Patch `m_FontData` on the dynamic TMP fallback source `Font` (e.g. `LiberationSans`) **and** on UI Toolkit `Font` assets across `resources.assets` and `sharedassets0.assets`.
   * When patching raw IL2CPP `TMP Settings` (`MonoBehaviour` without typetrees), **never guess byte offsets**: verify the exact field order in `il2cpp_data/Metadata/global-metadata.dat` first, and remember Unity MonoBehaviour serialization **4-byte-aligns every `bool`**.
4. **Automated Headless Boot Check**:
   * After rebuilding any `.assets`, `.bundle`, or `catalog.bin`, launch the game briefly with `-batchmode -nographics -logFile test_boot.log` (5–8 seconds, then stop the process) and grep `test_boot.log` for `CRC Mismatch`, `RemoteProviderException`, `LoadTableOperation`, or `Serialization` errors before handing the build to the user.

---

## 4. Windows Tooling, Encoding & Build Hygiene

* **Zero-dependency Windows compilation**: When Python is unavailable, `.NET Framework 4.x` (`C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe`, C# 5 syntax) is preinstalled on Windows.
* **Prevent silent stale-binary runs**:
  ```powershell
  $csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
  if (Test-Path .\ProjectAudit.exe) { Remove-Item .\ProjectAudit.exe -Force }
  & $csc /nologo /codepage:65001 /main:ProjectAudit /out:ProjectAudit.exe ProjectAudit.cs ArabicReshaperRef.cs
  if ($LASTEXITCODE -ne 0) { throw "Compilation failed!" }
  .\ProjectAudit.exe --pristine pristine\strings.csv --target build\strings.csv --src-col 1 --tgt-col 2 --mode visual --max-width 28
  if ($LASTEXITCODE -ne 0) { throw "QA gate failed!" }
  ```
  When compiling several files that each have `Main()`, pass `/main:<ClassName>` (otherwise `CS0017`).
* **Read/write Arabic safely in PowerShell 5.1**:
  ```powershell
  $text = Get-Content -LiteralPath $src -Encoding UTF8 -Raw            # reads UTF-8 with or without BOM
  [IO.File]::WriteAllText($dst, $text, (New-Object Text.UTF8Encoding $false))   # writes UTF-8 WITHOUT BOM
  ```
  `Set-Content -Encoding UTF8` and `Out-File -Encoding UTF8` in 5.1 always add a BOM.
* **Consolidate scripts**: Maintain one canonical `MasterPipelineBuilder` and one `ProjectAudit` rather than scattering dozens of ad-hoc scratch scripts (avoids drift and `CS0017` conflicts).
* **Windows Batch (`.bat`) Arabic safety**:
  * Line 1: `@echo off`
  * Line 2: `chcp 65001 >nul`
  * Save as **UTF-8 without BOM** with **strict `CRLF (\r\n)`** line endings. Test via `cmd /c script.bat`.
* **Locale-independent formatting**: Always pass `CultureInfo.InvariantCulture` to `DateTime.ToString(...)`, `float.ToString(...)`, and `float.Parse(...)` so Arabic Windows locales do not emit Hijri dates (`1448...`) or decimal commas (`1,06`).

---

## 5. Universal Packaging, Platform Overrides & Rollback

1. **Dynamic Game & Profile Discovery**:
   * Read the Steam root with `(Get-ItemProperty -Path 'HKCU:\Software\Valve\Steam' -Name SteamPath).SteamPath` and parse `steamapps\libraryfolders.vdf` instead of scanning `C:\` recursively or hardcoding drive letters.
   * Iterate dynamically over all user/SteamID profile directories in `%APPDATA%\<Studio>\<Game>\*` instead of hardcoding a single account ID.
   * Support drag-and-drop or manual folder selection as fallback, plus a Linux/Steam Deck script for Proton prefixes.
2. **Handling Steam Locale Forcing**:
   * First try enabling the native language flag (e.g., `CURRENT_LANGUAGE_SHIPPABLE = yes`) and updating `settings.txt`.
   * Only if the engine/platform forcibly resets to `en` on launch, offer an explicit, reversible fallback that maps Arabic into the `en` slot, and document that switching back to English requires toggling/uninstalling via the mod manager.
   * Steam "Verify integrity of game files" and game updates will overwrite patched files; the installer should detect this (hash check) and offer to re-apply.
3. **Legal & distribution**:
   * Do not redistribute the game's original files. Back them up from the player's own install into a local `vanilla/` folder at install time, and ship only your translations, licensed fonts and binary deltas.
   * Check the font license (OFL fonts like Cairo/Noto Sans Arabic allow embedding; Windows system fonts such as Tahoma generally do not allow redistribution).
   * Respect the game's EULA/modding policy and credit the translation team in a README.
4. **Mandatory Rollback Test**:
   * Back up player `.sav` files before applying gameplay mods.
   * Run an automated test verifying **Install → Verify → Uninstall → Verify 100% Vanilla Parity** (compare SHA-256 hashes against the pre-install snapshot, and confirm no added files remain).
5. **Crash Diagnostics First**:
   * On any crash or input freeze, immediately inspect `crash_*.txt`, `debug.log`, or engine stdout before changing code. Never troubleshoot by guessing.
