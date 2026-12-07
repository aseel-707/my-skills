# Gaming Glossary, Linguistic Standards & Automated QA

Use this reference during Phase 3 (Translation) and Phase 5 (Pre-Flight QA).

---

## 1. Standard Arabic Gaming Glossary (Prevent Literal-MT Catastrophes)

Lock a project-specific glossary before translating any batch. Always ban raw literal machine translation on RPG stats, combat mechanics, and isolated UI labels. The recommendations below are defaults; confirm them with the user, then use the chosen term identically everywhere.

### Combat & RPG Mechanics
| English Term | Banned Literal Error | Recommended Arabic |
| :--- | :--- | :--- |
| `HP` / `Health Points` | `حصان` / `قدرة حصانية` | `نقاط صحة` / `الصحة` |
| `Constitution` | `الدستور` | `التحمل البدني` / `البنية` |
| `Intelligence Down` | `الاستخبارات أسفل` | `انخفاض الذكاء` |
| `Tank` (class/role) | `دبابة` / `خزان` | `المدافع` / `المدرّع` |
| `Melee Attack` | `هجوم مشاجرة` | `هجوم قريب` / `هجوم اشتباك` |
| `Turn` (combat) | `منعطف` | `دور` |
| `Tile` (tactical grid) | `بلاطة` | `مربع` / `خانة` |
| `Roll` (movement) | `لفّ` | `تدحرج` |
| `Spawn` | `تفرخ` / `تفريخ` | `ظهور` / `يظهر` (keep `استدعاء` for `Summon`) |
| `Summon` | `استدعاء قضائي` | `استدعاء` |
| `Familiar` | `الشخص المألوف` | `مرافق` |
| `Party` (team) | `الحفلة` | `الفريق` |
| `Cast` / `Castable` | `صبّ` / `قابلة للصب` | `إلقاء` / `قابلة للإلقاء` |
| `Brace` / `Guard` | `دعامة` / `حارس` (as a verb) | `تحصّن دفاعي` / `تأهّب` |
| `Body Slam` | `سلام الجسم` | `ارتطام الجسد` |
| `Knockback` | `الضربة القاضية` | `دفع للخلف` |
| `Miss Chance` | `ملكة جمال الفرصة` | `فرصة الإخفاق` |
| `Dodge Chance` | `دودج تشانس` | `فرصة المراوغة` |
| `Boss Fight` | `معركة بوس` | `قتال الزعيم` |
| `Passive` (ability) | `سلبي` alone (reads as "negative/harmful") | `قدرة دائمة` / `قدرة كامنة` (avoid `قدرة سلبية` when `Debuff` → `تأثير سلبي`, or players read it as a harmful ability) |
| `Debuff` / `Buff` | `إزالة التحسين` | `تأثير سلبي` / `تعزيز` |
| `Stacks` | `مداخن` / `مكدسات` | `طبقات` / `تراكمات` |
| `Cooldown` | `تبريد` | `مدة الانتظار` / `إعادة الشحن` |
| `Loot` | `نهب` (as a crime) | `غنائم` |
| `Quest` | `سعي` | `مهمة` |
| `Level Up` | `مستوى أعلى` | `ارتقاء المستوى` / `رفع المستوى` |

### High-Risk Homonyms (Always Inspect Item Description / UI Context First)
* **Items & Gear**:
  * `Staff` → `عصا سحرية` (NOT `طاقم` / `موظفون`)
  * `Log` → `جذع شجرة` (NOT `سجل` unless UI log)
  * `Stick` → `عصا خشبية` (NOT `يلصق`)
  * `Lighter` → `ولاعة` (NOT `أخف وزناً`)
  * `Spring` → `زنبرك` (NOT `فصل الربيع` unless season)
  * `Stool` → verify context (`كرسي خشبي` vs `فضلات`)
* **Short UI Buttons, Items & Idioms (Real-World Traps)**:
  * `Resume` → `استئناف` (NOT `سيرة ذاتية`)
  * `Back` → `رجوع` (NOT `ظهر`)
  * `Credits` → `فريق العمل` (NOT `الاعتمادات`)
  * `End Day` → `إنهاء اليوم` (NOT `يوم النهاية`)
  * `Discord` (app) → `Discord` (NOT `الخلاف`)
  * `Break` → `تحطيم` / `كسر` (NOT `استراحة` in combat/events)
  * `Patch up` → `تضميد الجراح` (NOT `تصحيح برمجي`)
  * `Crack open` → `كسر وفتح بالقوة` (NOT `الكراك مفتوح`)
  * `Shoot` → `إطلاق` (NOT `تصويب`, which collides with `Aim`)
  * `Enter {station}` → `الدخول إلى {0}` (NOT `أدخل`, which means "type/insert")
  * `Crate` → `صندوق شحن` (NOT `قفص` = "cage")
  * `Lock` (signal/target lock) → `تثبيت` (NOT `قفل` = door padlock)
  * `Coming right up!` → `سيكون جاهزا حالا!` (NOT `قادم حالا` = "I'm arriving")
  * `two pizzas` → `فطيرتي بيتزا` (NOT `قطعتي بيتزا` = "two slices")
  * `stock photos` → `صور أرشيفية` (NOT `صور مجانية` = "free photos")
  * `RAVE` → `حفلات صاخبة` (NOT `الريف` = "countryside")
  * **Unvoweled homographs** (when diacritics are stripped): avoid `مرض` (reads as "disease" for `مُرضٍ` / "satisfying"), `حرفيا` (reads as "literally" for `حِرفياً` / "artisan"), `جبن` (reads as "cowardice" for `جُبن` / "cheese").
* **Playable Keyboard-Input DNT Rule**: Never translate or reshape strings the player must physically type on a keyboard (typing-minigame prompts, cipher codes, exact forgery target names).
* **Calendar Abbreviations** (Never send 2-letter codes to MT):
  * `Mo` → `الإثنين` (NOT `شهر`), `We` → `الأربعاء` (NOT `نحن`), `Fr` → `الجمعة` (NOT `الأب`), `May` → `مايو` (NOT `يمكن`).

---

## 2. Stylistic & Structural Rules

1. **Strict Semantic Fidelity (Zero Invention / Zero Drift)**: Always translate the **exact intended meaning** of the English source. Never invent extra words, jokes, or qualifiers not in the original; never drop negations (`not`, `never`, `don't`), numbers, proper nouns, or gameplay details; never swap nouns or flip directionality (e.g. "pays out" vs "you pay").
2. **Glossary vs Do-Not-Translate (DNT)**: The glossary fixes *how* a term is translated (`HP` → `الصحة`). The DNT registry lists what stays in English (character/pet names, profanity the user wants kept, brand names, keybinds, and playable keyboard-input prompts). Confirm both with the user upfront and protect DNT strings before batch translation. A term is in one list or the other, never both.
3. **No Dual-Language Clutter**: Do not append English next to Arabic in titles/cards (`شقلبة Tumble` → `شقلبة`). Dual labels inflate line width and break compact card UIs.
4. **Natural Arabic Syntax (VSO) Around Placeholders**:
   * Bad (SVO calque): `{Catname} شفاء {amount} الصحة`
   * Good (Natural VSO): `استعاد {Catname} مقدار {amount} من الصحة`
5. **Placeholder Immunity**: Before any translation step (human or LLM), validate that every `{var}`, `{0}`, `%s`, `%d`, `%.1f`, `$VAR` is preserved character-for-character and case-for-case.
6. **Length budget**: Arabic is often shorter in characters but taller; still respect each container's measured limit and prefer short synonyms over abbreviations (Arabic has no natural abbreviations like `Lv.`/`Atk`; use `مستوى`/`هجوم`).

---

## 3. Plurals, Dual & Gender

Arabic number agreement has six CLDR categories:

| Category | Numbers | Example (`coin` / `عملة`) |
| :--- | :--- | :--- |
| zero | 0 | `لا توجد عملات` |
| one | 1 | `عملة واحدة` |
| two | 2 | `عملتان` |
| few | 3–10 (n % 100 in 3..10) | `{n} عملات` |
| many | 11–99 (n % 100 in 11..99) | `{n} عملة` |
| other | 100, 101, 102, ... | `{n} عملة` |

* **Engine has plural support** (ICU MessageFormat, Unreal `{n}|plural(...)`, gettext): provide all six forms. gettext header:
  `Plural-Forms: nplurals=6; plural=(n==0 ? 0 : n==1 ? 1 : n==2 ? 2 : n%100>=3 && n%100<=10 ? 3 : n%100>=11 ? 4 : 5);`
* **Engine has only one string** (`"You found {n} coins"`): rephrase so the noun does not change with the number: `العملات التي وجدتها: {n}` or `+{n} عملة` in compact UI. Never ship `{n} عملات` for all values.
* **Gender**: when the player or a character's gender is a runtime variable and the engine cannot select variants, use neutral phrasing (`تمت الترقية` instead of `ترقيتَ/ترقيتِ`), or address the player with the masculine generic only if the user approves it.

---

## 4. LLM Batch Translation Prompt Template

Send strings in batches of 30–80 with their context; never send isolated words. Example:

```text
You are translating the video game "<title>" (genre: <genre>) into Modern Standard Arabic
with a natural, modern gaming tone (<dialect/tone notes from the user>).

Rules:
- Preserve the EXACT intended meaning of every English line: never invent/add words, never drop negations/numbers/names/details, and avoid unvoweled Arabic homographs (`مرض`, `حرفيا`, `جبن`).
- Use exactly these glossary terms: <term = ترجمة, ...>
- Keep these in English, unchanged (including playable typing/name-entry inputs): <DNT list>
- Keep every placeholder and tag exactly as written, same case: {..} %s %d [..] <..>
- Verb-first phrasing around placeholders; no English next to the Arabic.
- Respect max_len (visible characters, placeholders count as ~6).
- If a string is ambiguous, translate it and add a short note in "note".
- Digits: <Western 0-9 | Arabic-Indic ٠-٩>.

Return JSON only: [{"key": "...", "ar": "...", "note": ""}]

Strings:
[{"key": "ITEM_STAFF", "en": "Staff", "context": "weapon, description: 'A gnarled staff humming with magic'", "max_len": 14},
 {"key": "UI_RESUME", "en": "Resume", "context": "pause menu button", "max_len": 10}]
```

Merge the returned JSON into the logical dictionary, then run `ProjectAudit --mode logical` before anything else.

---

## 5. Automated Pre-Flight QA Audit

[ProjectAudit.cs](../scripts/ProjectAudit.cs) implements the 10 checks below and exits non-zero if **any** check has an error:

1. **CSV/Table Row & Column Parity**: Logical row count and column count per row match `pristine/` exactly (parsed via RFC 4180 state machine, never `ReadAllLines`).
2. **Placeholder Parity (1:1)**: Multisets of `{...}`, `%...`, `$...` tokens in source and target are identical; balanced braces `{` == `}`; zero Arabic Unicode chars inside `{...}`. A `%` right after a digit (`25% damage`) is plain text, not a printf specifier. Untranslated rows are reported as warnings.
3. **Control Directive Pinning**: Every string whose source begins with a control directive (e.g., `[m:...]`) still begins with the identical directive at `Index 0` in the output.
4. **Tag Balance**: Every paired tag (`[b]`/`[/b]`, `[s:...]`/`[/s]`, `<color>`/`</color>`) opens and closes in order: per string in logical mode, per sub-line in visual mode. A tag counts as paired if it is closed in the source *or* the target, so a dropped `[/b]` fails. In logical mode every tag name in the source must also appear in the target. Closing tags without an opener (upstream typos) are errors.
5. **Visible Line Width & Line Count Ceiling**: No sub-line exceeds `--max-width` visible characters and no string exceeds `--max-lines`. Run once per UI container category (filter the CSV by key prefix) with that category's limits.
6. **Shaping & Idempotency Sanity**:
   * Logical mode: zero chars in `U+FB50–U+FDFF` / `U+FE70–U+FEFC`.
   * Visual mode: zero unshaped Arabic letters (`U+0621–U+064A` except Tatweel, plus extended letters).
7. **Unsupported / Invisible Character Scan**: `U+200B–U+200F`, BiDi controls `U+202A–U+202E` and `U+2066–U+2069`, `U+00A0`, in-string `U+FEFF`, and diacritics when `--no-diacritics` is given.
8. **Font cmap Verification**: `--font` must cover every code point the font actually draws in the target column; tags and placeholders are removed first because the engine consumes them (`.ttf`, `.otf`, first face of `.ttc`; export SWF/Unity fonts to `.ttf` first). Also confirm by hand that the font file sits at the verified archive-relative path.
9. **Byte & Line-Ending Hygiene**: Target BOM and line endings match pristine; with `--game-dir`, `.bat`/`.cmd` files have no BOM and strict `CRLF`, and no stray backup/temp files exist in the live game folder.
10. **Blacklist & DNT Regression Scan**: Scan logical Arabic for banned literal-MT artifacts from `--blacklist` (warnings for human review because words like `حصان` or `حفلة` can be legitimate in context; errors with `--strict-blacklist`), and verify every `--dnt` term present in the source survives in the target. DNT terms match as whole words (`Butch` does not match `Butcher's`, `Steam` does not match `Steaming`). `--mode` accepts only `logical` or `visual`; anything else stops with exit code 2.

### Build & run

```powershell
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
& $csc /nologo /codepage:65001 /main:ProjectAudit /out:ProjectAudit.exe ProjectAudit.cs ArabicReshaperRef.cs
.\ProjectAudit.exe --pristine pristine\strings.csv --target work\strings_ar_logical.csv --src-col 1 --tgt-col 2 --mode logical --blacklist qa\blacklist.txt --dnt qa\dnt.txt
.\ProjectAudit.exe --pristine pristine\strings.csv --target build\strings.csv --src-col 1 --tgt-col 2 --mode visual --max-width 28 --max-lines 4 --font build\fonts\arabic.ttf --game-dir "<game folder>"
```

### Example `blacklist.txt`

```text
# term => preferred translation (hits are reviewed in context)
حصان => الصحة (HP)
الدستور => التحمل البدني
الاستخبارات => الذكاء
منعطف => دور
بلاطة => مربع
تفرخ => ظهور
الحفلة => الفريق
ملكة جمال => فرصة الإخفاق
مداخن => تراكمات
سيرة ذاتية => استئناف
الخلاف => Discord
```

### Example `dnt.txt`

```text
Discord
Steam
Butch
```
