# Arabic Reshaping, BiDi & Pre-Wrapping Reference (Legacy LTR Engines)

Use this guide **only** when the target game engine lacks native HarfBuzz/ICU RTL support (e.g., custom C++ engines, Flash/SWF `DefineEditText`, Godot 3, older bitmap/SDL engines). If the engine natively supports Arabic RTL (Godot 4, Unreal Engine, Unity with RTLTMPro), output **Logical UTF-8** directly and skip manual reshaping/reversal.

---

## 1. Architecture: Strict One-Way Deterministic Build

Never run a reshaper/reverser in-place over its own output.

```text
[Pristine Game Files (Read-Only)]
        +
[Logical UTF-8 Arabic Dictionaries]
        │
        ▼  (1) Merge + 1:1 Placeholder Validation
        ▼  (2) Strip/Normalize Invisible Chars (BOM, RLM/LRM, ZWJ/ZWNJ, BiDi controls, NBSP, optional Tashkeel)
        ▼  (3) Guard: Abort if text contains U+FB50–FDFF or U+FE70–FEFC (already shaped)
        ▼  (4) Extract Line-Start Control Directives (e.g. [m:whispering])
        ▼  (5) Smart Pre-Wrap (by Visible Length) + Tag Balancing on every line
        ▼  (6) Per-Line Reshape + BiDi Token Reversal (Skip Pure-LTR Lines, keep LTR runs)
        ▼  (7) Re-attach Line-Start Control Directives at Index 0
        │
        ▼
[Target Visual Output (UTF-8, BOM and line endings matching pristine)]
        │
        ▼  ProjectAudit --mode visual  (must exit 0)
```

Step (2) must run before (3): `U+FEFF` (BOM / zero-width no-break space) sits right after the Presentation Forms-B block, and a guard that checks `FE70–FEFF` crashes on any string that merely starts with a BOM.

---

## 2. Critical Reshaping Edge Cases (Bugs to Avoid)

| Edge Case | Broken Behavior | Required Fix |
| :--- | :--- | :--- |
| **Double Reversal** | Re-running reshaper on already-shaped text flips words and brackets backward. | Abort if input contains any glyph in `U+FB50–U+FDFF` or `U+FE70–U+FEFC`. Always rebuild from logical UTF-8. |
| **BOM mistaken for a shaped glyph** | Guard range `FE70–FEFF` includes the BOM `U+FEFF`; strings copied from BOM files abort the build. | Use `FE70–FEFC` and strip invisible characters before the guard. |
| **Standalone Hamza (`ء`, `U+0621`)** | Checking `Map.ContainsKey(next)` causes preceding letter (`ي` in `شيء`) to take medial form (`شيـء`). | Separate `ConnectsToPrev(c)` (`false` for `ء`) from `ConnectsToNext(c)`. |
| **Diacritics / Tashkeel (`U+064B–065F`, `U+0670`)** | Treating diacritics as non-Arabic breaks word joins (`تحصّن` splits at `ّ`), renders `□` in legacy fonts, or flips diacritics onto the wrong letter when reversed. | For legacy/SWF/bitmap fonts, strip combining diacritics before shaping; if kept, ignore them when checking neighbor joins and keep them bound to their base letter. |
| **Diacritic on Lam-Alef** | Collapsing `لَا` into the ligature silently drops the Fatha. | Re-emit diacritics found between Lam and Alef right after the ligature glyph. |
| **Tatweel (`ـ`, `U+0640`)** | Checking `Initial != Isolated` marks Tatweel as non-connecting (`0x0640 == 0x0640`), disconnecting the following letter. | Explicitly return `true` for `U+0640` in both `ConnectsToPrev` and `ConnectsToNext`. |
| **Lam-Alef Ligatures** | Only handling `لا` misses `لأ`, `لإ`, `لآ` or uses wrong Unicode code points. | Map all 4 pairs to `U+FEF5/FEF6` (`لآ`), `U+FEF7/FEF8` (`لأ`), `U+FEF9/FEFA` (`لإ`), `U+FEFB/FEFC` (`لا`) and mark them as `ConnectsToPrev = true`. |
| **Extended letters (`ٱ پ چ ژ ڤ ک گ ی`)** | Letters missing from the shaping table stay unshaped and cut the joins of their neighbours (dialect names, `ڤ` for "V", Qur'anic `ٱ`). | Include them with their Presentation Forms-A glyphs (`U+FB50–FBFF`) and make sure the font covers those code points. |
| **Pure-LTR Lines** | Reversing English-only lines (`Butch!`, `Discord`) flips punctuation/word order (`!Butch`). | If a line contains zero Arabic characters (`U+0600–U+06FF`), return it **completely untouched**. |
| **Embedded LTR runs** | Reversing every token flips multi-token English inside Arabic: `HP +25%` → `+25% HP`, `Deal {amount} damage` → `damage {amount} Deal`. | Merge a run that starts with an English word and continues through spaces, placeholders, further English words and trailing numbers into one LTR unit (Unicode BiDi rules W7/N1). Placeholders *between Arabic words* stay separate so `أعطى {A} {B}` keeps RTL order. |
| **Brackets around LTR text (`HP (100)`)** | The closing `)` falls outside the LTR run, gets reversed and mirrored: `(HP (100`. | A bracket opened inside an LTR run is closed inside it (UBA N0); split the following neutral text so only the closer joins the run. |
| **Number right after Arabic (`تلقيت 50 XP`)** | Forcing `50 XP` into one LTR unit shows `50 XP` at the left, which reads `XP 50` right-to-left. | Leave it: digits after Arabic take the Arabic direction (UBA W2). Correct visual output is `XP 50 ...`, the same as a browser. Start LTR runs only at English words. |
| **`%` after a number (`25% damage`)** | A printf regex that allows a space flag reads `% d` / `% c` as placeholders, breaking placeholder parity and visible length. | No space flag, and never treat `%` right after a digit as a specifier: `(?<!\d)%[+\-#0]*\d*(?:\.\d+)?[diufFeEgGxXoscp]`. |
| **Tags with spaces (`<sprite name="hp">`)** | Wrapping with `Split(' ')` cuts the tag across two lines. | Split words with a tag-aware splitter that keeps `[...]` / `<...>` whole. |
| **Ranges & Ratios (`2-5`, `3/10`)** | Tokenizing `2` and `-5` separately reverses `2-5` into `-52` and `3/10` into `10/3`. | Match signed numbers, decimals, percents, ranges (`2-5`), and ratios (`3/10`) as **one atomic LTR token**. |
| **Arabic-Indic Digits (`٠–٩`)** | Non-ASCII digits fall outside `\d` and reverse (`٥٠` → `٠٥`). | Include `\u0660-\u0669` in the atomic numeric token (or normalize to Western `0-9` if the font lacks `٠–٩`). |
| **Digit-containing PUA placeholders (`\uE00000\uE001`)** | A later numeric regex (`\d+`) matches the `00` inside your own temporary marker, nesting it and leaking `U+E000`/`U+E001` while dropping `{0}`. | Use **single non-digit PUA characters** (`chr(0xE000 + idx)`) for temporary token placeholders. |
| **Custom highlight wrappers (`[[!...]]`, `[[$...]]`, `[[...]]`)** | Protecting the whole bracket as an opaque LTR token leaves inner Arabic unshaped/reversed; protecting only delimiters swaps them across multiple wrappers on one line. | Recursively shape/BiDi the Arabic inside each wrapper first, then protect the entire `[[!shaped]]` as a single atomic token. |
| **Line-delimited TSV cells (`\t` + `\r\n`)** | Inserting literal `\n` breaks the TSV row parser; skipping pre-wrap flips multi-line dialogue upside-down. | Pre-wrap with `<br>` (when Unity TMP/UI Toolkit rich text is enabled) and propagate paired tags across `<br>`; never emit raw `\n`, `\r`, or `\t` inside TSV cells. |

---

## 3. Pre-Wrapping & Rich-Text Tag Propagation

### Why Engine Soft-Wrap Breaks Reversed Arabic
When an LTR engine wraps a single long reversed Arabic string, it puts the **leftmost** characters (the *end* of the Arabic sentence) on line 1, and pushes the **rightmost** characters (the *start* of the Arabic sentence) to the bottom line, so it reads upside-down.

### Mandatory Fix
1. **Measure real container width** in-game during the Vertical Slice test (for proportional fonts, prefer glyph-width weights over naive character counts; narrow boxes like cards/bubbles often fit only 17–18 visible chars, while event dialogs fit 26–28).
2. **Calculate Visible Length** by stripping all markup (`[...]`, `<...>`), counting diacritics as zero width, and counting placeholders at their estimated runtime width. The reference code uses `PlaceholderWidth = 6` for `{Catname}`-style placeholders and `PrintfWidth = 3` for `%d`/`%s`; set these per project from the longest real values (player names, big numbers).
3. **Balance paired tags on every line**, for line breaks you insert *and* for `\n` already present in the source:
   * Input: `[s:.7]يمكن إلقاؤها مرة واحدة في كل معركة[/s]`
   * After `SmartWrap` + Tag Propagation (BEFORE reversal):
     ```text
     [s:.7]يمكن إلقاؤها مرة[/s]
     [s:.7]واحدة في كل معركة[/s]
     ```
   * The same applies to XML-style tags: `<color=red>...</color>` is closed with `</color>` and reopened with `<color=red>`.
   * Only then run per-line reversal (swapping `[s:.7]` and `[/s]` per line so `[s:.7]` lands at the left/start of the visual span and `[/s]` lands at the right/end).
4. **Only treat a tag as paired if its closing tag exists in the string.** Standalone tags (`[icon]`, `[img:coin]`, `[m:...]`, `<br/>`) must never receive an invented `[/icon]`, and the space after them must be kept.
5. **Detect upstream mismatched tags**: Some games contain developer typos (e.g., `[a:shake]*growl*[/s]`). `ProjectAudit` check 4 reports them; normalize them in the logical source before building.

---

## 4. Line-Start Control Directives (Anti-Freeze Rule)

Many game engines parse metadata prefixes strictly at byte/character `0` (e.g., `[m:whispering]`, `[speaker:frank]`, `#choice:`).
* If a standalone (non-paired) prefix tag gets reversed to the end of the line, the engine may fail to close a modal dialogue state, silently freezing mouse/combat input.
* **Always** extract known line-start directives with a leading regex (e.g., `^(\[m:[^\]]+\]\s*)`), run wrap/reshape/reverse on the body, and re-prepend the directive at `Index 0`.

---

## 5. Alignment & Input (things shaping cannot fix)

* **Alignment**: a correctly shaped and reversed line still looks wrong when the text box is left-aligned. Switch the box to right alignment in the engine/UI config; if the engine has no alignment option, left-pad each line with spaces up to the measured width (monospace/bitmap fonts only).
* **Mixed numbers in the UI**: health bars, counters and timers drawn by code (`hp + "/" + max`) never pass through the pipeline. Keep them in Western digits or patch the formatting code.
* **Text input**: legacy engines render typed Arabic disconnected and left-to-right. Restrict name/chat fields to Latin characters or clearly document the limitation.

---

## 6. Reference Implementation

[ArabicReshaperRef.cs](../scripts/ArabicReshaperRef.cs) is a zero-dependency, C# 5-compatible implementation (compiles with built-in Windows `csc.exe` or `dotnet`) containing all fixes above, an RFC 4180 CSV reader/writer (leading BOM ignored, pristine line endings preserved) and a 35-check `--self-test`. Write special characters in C# source as `\uXXXX` escapes, never as raw invisible characters (raw `U+202E` and friends trigger "Trojan Source" warnings, CVE-2021-42574, and make lines unreadable):

```powershell
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
& $csc /nologo /codepage:65001 /out:ArabicReshaperRef.exe ArabicReshaperRef.cs
if ($LASTEXITCODE -ne 0) { throw "Compilation failed!" }
.\ArabicReshaperRef.exe --self-test   # exits 1 if any check fails
```

Main entry point for a builder: `BuildVisualText(logicalText, maxVisibleChars, lineStartDirectivePattern, stripDiacritics)`.

Python alternative (when Python is available and the edge cases above are re-tested): `arabic-reshaper` + `python-bidi` (`get_display`). They do not pre-wrap, balance tags, or pin directives, so those steps must still be done around them.
