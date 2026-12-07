---
name: arabic-game-localization
description: >-
  End-to-end engineering and linguistic workflow for localizing PC and indie games into Arabic
  (RTL). Covers engine reconnaissance, font injection and cmap verification, Arabic reshaping
  and BiDi pre-wrapping for legacy LTR engines, rich-text tag and placeholder protection, RTL
  UI alignment, Arabic plurals and gender, gaming glossary standards, an automated 10-point QA
  gate, and safe packaging with rollback. Use whenever translating or localizing a game into
  Arabic, fixing disconnected/reversed Arabic text or broken UI wraps, injecting Arabic fonts
  into game archives/SWF/Unity/custom engines, or building game localization installers and
  mods. Also triggers on Arabic requests such as تعريب لعبة، ترجمة لعبة للعربي، الحروف العربية
  مقطعة أو معكوسة في اللعبة، إضافة خط عربي للعبة، مود تعريب.
---

# Arabic Game Localization Skill

A deterministic, battle-tested runbook for localizing games into Arabic without breaking game logic, UI layouts, fonts, or save files.

**Bundled files**
| File | Use it for |
| :--- | :--- |
| [references/engine-and-packaging-patterns.md](./references/engine-and-packaging-patterns.md) | Phases 1, 2, 6: engine matrix, archives, fonts, Windows tooling, packaging |
| [references/game-glossary-and-qa.md](./references/game-glossary-and-qa.md) | Phases 3, 5: glossary, homonyms, plurals/gender, LLM batch prompt, QA spec |
| [references/arabic-reshaper-guide.md](./references/arabic-reshaper-guide.md) | Phase 4: reshaping, BiDi, pre-wrap, tag propagation, edge cases |
| [scripts/ArabicReshaperRef.cs](./scripts/ArabicReshaperRef.cs) | Reference reshaper + BiDi + wrapper + RFC 4180 CSV (`--self-test`, 35 checks) |
| [scripts/ProjectAudit.cs](./scripts/ProjectAudit.cs) | The Phase 5 QA gate as a runnable tool (exits 1 on any error) |

## Core Principle: Vertical Slice First

**Never bulk-translate before proving the pipeline end-to-end.**
Translate and inject **only 2 test strings** first:
1. One main-menu button label (verifies font loading, glyph coverage, encoding, alignment, and asset mount path).
2. One long dialogue/tooltip string containing a variable (`{var}` / `%s`), a signed number (`+25%`), a range (`2-5`), an English term (`HP`), a rich-text tag (`[b]...[/b]` or `<color>`), and any engine control prefix (verifies reshaping, BiDi, line-wrapping, tag propagation, and input handling).

Only scale to full translation once both strings render and behave 100% cleanly in-game.

---

## Workflow Phases

### Phase 1: Engine & Asset Reconnaissance
Before modifying any file:
1. **Create a read-only `pristine/` backup** of all extracted/original game files. Never edit `pristine/` directly.
2. **Determine RTL engine capability** before writing any reshaper:
   * *Native HarfBuzz/RTL* (e.g., Godot 4, Unreal with ICU/HarfBuzz, Unity + RTLTMPro, Ren'Py, browser/HTML5): Store **logical UTF-8 Arabic** directly. Do **not** reshape or reverse manually.
   * *Legacy LTR-only engines* (e.g., custom C++, Flash/SWF `DefineEditText`, Godot 3, older SDL/bitmap engines): Use the **One-Way Visual Pipeline** in Phase 4.
3. **Inspect exact mount paths & directory loading**:
   * Read the archive index (`.gpak`, `.pak`, `.assets`, manifests) to verify exact relative paths (e.g., `swfs/unicodefont.swf` vs `data/swfs/unicodefont.swf`).
   * Check whether loose-file overrides shadow entire folders (`directory_iterator` trap): if placing one file in `data/characters/` hides all other archived files in that folder, extract the entire folder first.
   * Never leave extra backup files (e.g., `combined_backup.csv`) inside live game data folders. Engines that scan directories will crash or load stale data.
4. **Check platform locale overrides** (Steam/Epic language forcing) and how the game reads user settings. Prefer enabling the native `ar` language entry cleanly; only mirror `ar` into `en` as an explicit, reversible fallback when the engine/platform locks language selection.
5. **Find every text surface**, not just the main string table: secondary `TextAsset` TSV/CSV/JSON dialogue/mission/listing tables inside `resources.assets` (diff English vs. another built-in locale like `_tr`/`_fr` to isolate translatable columns from logic/ID columns), UI Toolkit `.uxml` (`VisualTreeAsset`), hard-coded strings in code/scripts, textures with baked-in text (logos, signs, tutorial images), subtitles, input fields, and save-slot/date formatting.
6. **Protect playable keyboard-input strings**: Keep typing-minigame prompts, cipher inputs, and exact forgery/name-entry target strings in original Latin/English—players cannot type Unicode Presentation Forms on a keyboard.
7. **Check archive/bundle integrity metadata**: In Unity Addressables, modifying a local `.bundle` triggers `CRC Mismatch` / `RemoteProviderException` unless `m_Crc` (set to `0` or new CRC) and `m_BundleSize` in `catalog.bin` are updated too.

For engine-specific patterns (Unity IL2CPP/Addressables/UI Toolkit, Flash/SWF via FFDec, `.gon`, Unreal, packaging), read [Engine & Packaging Patterns](./references/engine-and-packaging-patterns.md).

---

### Phase 2: Font & Encoding Pipeline
1. **Verify font container format**: Never assume the engine reads `C:\Windows\Fonts` or loose `.ttf` files. Confirm whether fonts live in `.swf` (`DefineFont3`), `.ttf`/`.otf`, SDF atlases, or bitmap sheets.
2. **Programmatically verify glyph coverage (`cmap`)**: Confirm the injected font contains `U+0600–U+06FF` (Arabic) and, for legacy LTR engines, `U+FE70–U+FEFC` (Presentation Forms-B, including the Lam-Alef ligatures `U+FEF5–U+FEFC`). If extended letters are used (`ٱ پ چ ژ ڤ ک گ ی`), also `U+FB50–U+FDFF` (Presentation Forms-A). `ProjectAudit --font` checks this against every emitted character.
3. **Tune vertical metrics**: Test ascenders, descenders (`ي، ر، ن، و`), and button padding; adjust scale/baseline offset in engine font configs if glyphs clip. Prefer robust metrics (e.g., `Tahoma`, `Cairo`, `Noto Sans Arabic`) over thin/clipped faces, and check the font license allows embedding/redistribution.
4. **Strict byte & encoding hygiene**:
   * Write all engine text/config files (`.csv`, `.json`, `.gon`, `.xml`, `.ini`) with explicit **UTF-8 without BOM** (`new UTF8Encoding(false)` / `encoding="utf-8"`), unless the pristine file has a BOM, and keep the pristine file's line endings (`CRLF` vs `LF`).
   * **PowerShell 5.1 trap**: default `Get-Content`/`Set-Content` use the ANSI code page (Mojibake), and `-Encoding UTF8` *writes a BOM*. Read with `Get-Content -Encoding UTF8 -Raw`; write with `[IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding $false))`.
   * Write all Windows `.bat`/`.cmd` scripts with `@echo off`, `chcp 65001 >nul`, UTF-8 without BOM, and **strict `CRLF (\r\n)` line endings** (Unix `LF` causes `cmd.exe` to drop first characters of commands).
   * Format all programmatic timestamps, filenames, and numeric config values using `CultureInfo.InvariantCulture` (prevents Hijri calendar dates or decimal-comma corruption on Arabic Windows locales).

---

### Phase 3: Linguistic & Glossary Standards
1. **Separate Logical Source from Visual Output**: Maintain all translations in clean, human-readable **Logical UTF-8** dictionaries/tables grouped by key category (`UI_`, `ABILITY_`, `ITEM_`, `NPC_`, `EVENT_`). Never edit reshaped/reversed output directly.
2. **Build two lists upfront, before translating anything**:
   * **Glossary (locked translations)**: one approved Arabic term per mechanic (`HP` → `الصحة`, `Turn` → `دور`, `Tile` → `مربع`, `Debuff` → `تأثير سلبي`, `Stacks` → `تراكمات`, `Passive` → `قدرة دائمة`) used identically everywhere. Avoid one Arabic word for two mechanics (e.g. `سلبي` for both Passive and Debuff).
   * **Do-Not-Translate (DNT) list**: what must stay in English, confirmed with the user (character/pet names, brand names such as `Discord`/`Steam`, keybinds, and any term the user prefers in English).
3. **Strict Semantic Fidelity (Zero Invention / Zero Meaning Drift)**:
   * **Never invent, add, or swap words/meanings** not present in the source text—always convey the exact intended meaning of the English original.
   * **Never drop** negations (`not`, `never`, `don't`), numbers, proper nouns, brand/place names, or key mechanics.
   * **Watch unvoweled Arabic homographs** when diacritics are stripped (e.g., `مُرضٍ` → `مرض` reads as "disease"; `حرفياً` → `حرفيا` reads as "literally"; `جُبن` → `جبن` reads as "cowardice")—rephrase unambiguously (`شعور بالرضا`, `بحرفية`, `الجبنة`).
   * **Ban raw machine translation on isolated strings**: Single-word UI buttons, calendar abbreviations, and item names (`Resume`, `Back`, `Staff`, `Log`, `Lighter`, `Spring`, `Miss`, `May`, `We`, `Patch up`, `Shoot`, `Crate`, `Enter`, `Lock`) cause catastrophic homonym errors without context. When translating with an LLM, send batches with key, context, max length and placeholders (prompt template in the glossary reference).
4. **Enforce natural Arabic gaming style**:
   * Use Arabic verb-first phrasing (VSO) around placeholders (e.g., `استعاد {Catname} مقدار {amount} من الصحة`, not `{Catname} شفاء {amount}`).
   * Strip redundant dual-language clutter (`حماية Block` → `حماية`), keeping English only for approved DNT names/terms.
5. **Plurals, dual and gender**: Arabic has six plural categories (zero/one/two/few/many/other). Use the engine's plural system (ICU/CLDR `ar` rules, `.po` `nplurals=6`) when it exists; otherwise rephrase so the noun does not depend on the number (`العدد: {n}`, `{n} × عملة`). Use gender-neutral or both-gender phrasing when the player/character gender is a variable.
6. **Numerals policy**: Choose Western digits (`0–9`, safest, common in Gulf gaming UI) or Arabic-Indic digits (`٠–٩`) once per project and apply it everywhere, including placeholders filled at runtime.

For the full glossary, homonym traps, plural rules and LLM prompt template, read [Game Glossary & QA Standards](./references/game-glossary-and-qa.md).

---

### Phase 4: One-Way Visual Pipeline (Legacy LTR Engines Only)
Build **one unified deterministic builder** that always reads pristine/logical source and writes target output in a single pass:
1. **Parse tables with a proper RFC 4180 state-machine parser**: **Never** use `ReadAllLines` or `Split('\n')` / `Split(',')` on CSV files (game strings routinely contain multi-line quoted fields and commas).
2. **Merge translations & validate placeholders 1:1** against the English source before any visual transform.
3. **Guard against double-reshaping**: Abort if the input already contains presentation-form glyphs (`U+FB50–U+FDFF`, `U+FE70–U+FEFC`). Strip invisible characters (BOM `U+FEFF`, RLM/LRM, ZWJ/ZWNJ) *before* this guard: `U+FEFF` sits right after the Arabic block and must not be mistaken for a shaped glyph.
4. **Smart Pre-Wrap before reversal**: In LTR engines that soft-wrap reversed strings, line order flips upside-down (last Arabic line appears at the top). Measure **visible length** (excluding tags and diacritics, with placeholders counted at their estimated runtime width) per UI container category (use conservative widths—often `30–34` chars for narrow cards/descriptions and `36–40` for dialogue boxes) and insert explicit line breaks **before** reshaping/reversing. For line-delimited **TSV files** where raw `\n`/`\r`/`\t` corrupt row parsing, use the engine's rich-text break tag (`<br>` in Unity TMP/UI Toolkit) instead of raw `\n`.
5. **Keep every line tag-balanced**: When a paired tag (`[s:.7]...[/s]`, `<color>...</color>`, `<b>...</b>`, or custom highlight wrappers `[[!...]]`, `[[$...]]`, `[[...]]`) spans a line break (`\n` or `<br>`), inserted *or already in the text*, close it at the end of the line and reopen it at the start of the next. Never invent closing tags for standalone tags (`[icon]`, `[img:...]`, `<br/>`).
6. **Pin line-start control directives**: Extract engine directives that must stay at byte/index `0` (e.g., dialogue mood prefixes `[m:whispering]`) **before** reversing, then re-attach at index `0` afterwards. Moving them to the end can freeze modal UI/input!
7. **Reshape & BiDi-reverse per line**:
   * Skip pure-LTR lines (no Arabic characters) completely so English/punctuation is never flipped.
   * Handle diacritics (strip for legacy fonts or keep attached without breaking letter joins), Tatweel (`U+0640`), non-connecting Hamza (`U+0621`), and all 4 Lam-Alef ligatures (`U+FEF5–U+FEFC`).
   * **Use single non-digit PUA tokens (`U+E000 + idx`)** when protecting markup/placeholders during regex passes—never embed digits like `\uE00000\uE001`, or a subsequent `\d+` regex will re-tokenize the digits and leak PUA characters.
   * **Shape inside custom highlight wrappers (`[[!...]]`, `[[$...]]`, `[[...]]`) atomically**: recursively reshape/BiDi the inner Arabic text first, then protect the entire `[[!shaped]]` as one atomic token so inner text is shaped and multiple wrappers on one line never swap delimiters.
   * Keep atomic LTR tokens intact: placeholders (`{...}`, `%s`, `{0}`), rich-text tags (`[...]`, `<...>`), English phrases, signed/percent numbers (`[+\-]?\d+(?:[.,]\d+)?%?`), **numeric ranges (`2-5`) and ratios (`3/10`)**.
   * Keep **embedded LTR runs** in reading order: `HP +25%`, `HP (100)` and `Deal {amount} damage` inside an Arabic line must not become `+25% HP` / `(HP (100` / `damage {amount} Deal`. A number that directly follows Arabic is *not* part of the run (`تلقيت 50 XP` correctly shows `XP 50` at the left, exactly as browsers render it).
   * Never split a tag while wrapping: tags with attributes (`<sprite name="hp">`, `<link="id">`) contain spaces.
   * Swap open/close rich-text tag pairs before reversing token order, and mirror brackets `()[]{}<>«»` only in reversed Arabic segments.
8. **Right-align and mirror the UI**: Arabic text in a left-aligned box looks broken even when shaped correctly. Set text alignment to right (or pad lines on the left for fixed-width fonts), and review which layouts should mirror (menus, progress bars, page-turn arrows, dialogue portraits) and which should not (maps, gameplay HUD tied to world direction, timelines in physics/rhythm games).
9. **Text input fields** (player names, chat, search): typed Arabic is not reshaped by legacy engines. Restrict those fields to Latin input or document the limitation; never run user-entered text through a pipeline that writes save files.

For the full specification, edge-case traps, and verified reference code, read [Arabic Reshaper & BiDi Guide](./references/arabic-reshaper-guide.md) and use [ArabicReshaperRef.cs](./scripts/ArabicReshaperRef.cs) (run `--self-test` after every change).

---

### Phase 5: Mandatory 10-Point Pre-Flight QA Gate
**Do not launch the game or ship a release until [ProjectAudit.cs](./scripts/ProjectAudit.cs) passes all 10 checks with 0 errors** (build and options are in the glossary reference and the script header). For legacy engines run it twice: `--mode logical` on the logical dictionary, and `--mode visual` on the built output.

1. **Table/Schema Integrity**: Logical row count and exact column count per row match `pristine/` 100%.
2. **Placeholder Parity (1:1, Case-Sensitive)**: Every `{var}`, `%s`, `%d`, `{0}`, `$VAR` in source exists identically in target; `Count('{') == Count('}')`; zero Arabic characters inside placeholders.
3. **Line-Start Control Directives**: 100% of prefix directives (e.g., `[m:...]`) remain at `Index 0` after visual processing.
4. **Balanced Rich-Text Tags**: Every opened paired tag (`[b]`, `[s:...]`, `<color>`) closes in order; per sub-line in visual output (catches upstream developer typos like `[a:shake]...[/s]`). A tag closed in the *source* must be closed in the target, and every tag in the source must still exist in the target.
5. **Visible Line-Length & Height Ceiling**: Zero lines exceed the tested visible width or maximum line count for their UI container category.
6. **Idempotency / Shaping Sanity**: Logical source contains zero presentation forms (`U+FB50–U+FDFF`, `U+FE70–U+FEFC`); visual output (if legacy LTR) contains zero unshaped Arabic letters (`U+0621–U+064A` except Tatweel, plus the extended letters).
7. **Invisible & Unsupported Character Audit**: Zero stray diacritics (if font lacks combining marks), RLM/LRM (`U+200E/200F`), ZWSP/ZWJ/ZWNJ, BiDi controls (`U+202A–202E`, `U+2066–2069`), in-string BOM, or NBSP (`U+00A0`) that render as `□` boxes.
8. **Font `cmap` & Mount Path Check**: Target font binary exists at the verified archive-relative path and its `cmap` table covers all emitted code points.
9. **Byte Hygiene**: BOM presence and line endings match pristine; strict `CRLF` and no BOM in `.bat` files; zero stray backup files in game directories.
10. **Linguistic Blacklist & DNT Check**: Banned literal-MT artifacts (`حصان` for HP, `الدستور` for Constitution, `منعطف` for Turn, `حفلة` for Party, etc.) are flagged for **human review**, not blindly rejected, because a game can legitimately contain a horse or a party; DNT names are 100% preserved. Use `--strict-blacklist` only once false positives are resolved.
11. **Mandatory Semantic Fidelity & Startup Pass**: Run a line-by-line EN↔AR semantic review across all translated tables (catching wrong homonyms, inverted negations, dropped details/numbers, invented words, and unvoweled homographs), plus an automated headless boot check (e.g., Unity `-batchmode -nographics -logFile test.log` checking for `CRC Mismatch` / `RemoteProviderException` / `Serialization` errors).

Then do a **human in-game pass** on the Vertical Slice screens plus the longest string of each UI category: the audit cannot see clipping, alignment, or awkward Arabic.

---

### Phase 6: Packaging, Rollback & Diagnostics
* **Never guess on crashes or UI bugs**: Immediately read crash logs (`crash_*.txt`, `debug.log`, `Player.log`) and inspect actual file bytes.
* **Prevent silent build failures**: Delete old `.exe`/artifacts before compiling (`csc.exe`, `dotnet`, `pyinstaller`), and explicitly check `$LASTEXITCODE` before running or packaging outputs.
* **No hardcoded paths or user IDs**: Discover game installs via the Steam registry value `SteamPath` under `HKCU:\Software\Valve\Steam` plus `steamapps\libraryfolders.vdf`, or user drag-and-drop; iterate dynamically over all profile folders in `%APPDATA%`.
* **Never overwrite save-coupled world layouts**: Avoid replacing structural files (e.g., room/grid definitions) tied to existing SQLite/binary save files; use minimal delta-patches.
* **Back up on the player's machine, do not redistribute game files**: At install time copy every file you will modify into a local `vanilla/` folder, and restore from it on uninstall. Ship only your own translations, fonts you are licensed to redistribute, and binary deltas, never the game's original assets (copyright/EULA). Respect the game's modding policy.
* **Test Rollback/Uninstall automatically**: Run an automated test verifying Apply → Uninstall restores 100% pristine state (file hashes) with zero leftover mod effects.
