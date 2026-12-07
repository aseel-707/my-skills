using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;

/// <summary>
/// 10-point pre-flight QA gate for Arabic game localization (see SKILL.md Phase 5).
/// Exits 1 if any check reports an ERROR, 0 otherwise. Warnings never fail the gate
/// (use --strict-blacklist to turn blacklist hits into errors).
///
/// Build (needs ArabicReshaperRef.cs next to it):
///   csc /nologo /codepage:65001 /main:ProjectAudit /out:ProjectAudit.exe ProjectAudit.cs ArabicReshaperRef.cs
///
/// Usage:
///   ProjectAudit.exe --pristine en.csv --target ar.csv --src-col 1 --tgt-col 2 [options]
///
/// Options:
///   --mode logical|visual     logical = UTF-8 Arabic for RTL-capable engines or your logical dictionary (default)
///                             visual  = reshaped/reversed output for legacy LTR engines
///   --key-col N               column used to name rows in the report (default 0)
///   --no-header               row 0 is data, not a header
///   --max-width N             max visible chars per sub-line (check 5)
///   --max-lines N             max sub-lines per string (check 5)
///   --directive REGEX         line-start directive pattern (default ^\[m:[^\]]+\])
///   --font FILE               .ttf/.otf/.ttc whose cmap must cover every emitted character (check 8)
///   --no-diacritics           flag any diacritic (font has no combining marks)
///   --game-dir DIR            scan live game folder for stray backups and bad .bat/.cmd files (check 9)
///   --blacklist FILE          one banned term per line, optional "=> suggestion"; '#' starts a comment
///   --strict-blacklist        blacklist hits are errors instead of warnings
///   --dnt FILE                one Do-Not-Translate term per line; must survive wherever the source has it
///   --max-report N            max lines printed per check (default 15)
/// </summary>
public static class ProjectAudit {
    private class Options {
        public string Pristine, Target, Font, GameDir, Blacklist, Dnt;
        public int SrcCol = -1, TgtCol = -1, KeyCol = 0, MaxWidth = 0, MaxLines = 0, MaxReport = 15;
        public bool Visual, NoHeader, NoDiacritics, StrictBlacklist;
        public string Directive = @"^\[m:[^\]]+\]";
    }

    private class CheckResult {
        public string Name;
        public int Errors, Warnings;
        public List<string> Lines = new List<string>();
        public bool Skipped;
        public string SkipReason;
    }

    private static readonly List<CheckResult> Results = new List<CheckResult>();
    private static int maxReport = 15;

    private static CheckResult Begin(string name) {
        CheckResult r = new CheckResult();
        r.Name = name;
        Results.Add(r);
        return r;
    }

    private static void Err(CheckResult r, string msg) {
        r.Errors++;
        if (r.Lines.Count < maxReport) r.Lines.Add("  ERROR   " + msg);
    }

    private static void Warn(CheckResult r, string msg) {
        r.Warnings++;
        if (r.Lines.Count < maxReport) r.Lines.Add("  WARN    " + msg);
    }

    private static void Skip(CheckResult r, string why) {
        r.Skipped = true;
        r.SkipReason = why;
    }

    // printf specifiers: no space flag and never right after a digit, so "25% damage" is plain text.
    private static readonly Regex PlaceholderRegex = new Regex(@"\{[^{}]*\}|(?<![\d٠-٩])%(?:\d+\$)?[+\-#0]*\d*(?:\.\d+)?[diufFeEgGxXoscp]|\$[A-Za-z_][A-Za-z0-9_]*\$?", RegexOptions.Compiled);

    /// <summary>Matches term as a whole word on its alphanumeric edges (ASCII boundaries, so Arabic prefixes like لـ still match).</summary>
    private static Regex WholeTerm(string term) {
        string pre = char.IsLetterOrDigit(term[0]) ? "(?<![A-Za-z0-9_])" : "";
        string post = char.IsLetterOrDigit(term[term.Length - 1]) ? "(?![A-Za-z0-9_])" : "";
        return new Regex(pre + Regex.Escape(term) + post);
    }

    /// <summary>Distinct lower-case names of all opening tags in s (directives included).</summary>
    private static Dictionary<string, bool> TagNames(string s) {
        Dictionary<string, bool> names = new Dictionary<string, bool>();
        foreach (Match m in AnyTagRegex.Matches(s)) {
            if (m.Value.StartsWith("[/") || m.Value.StartsWith("</")) continue;
            names[ArabicReshaperRef.ExtractTagName(m.Value).ToLowerInvariant()] = true;
        }
        return names;
    }
    private static readonly Regex BraceRegex = new Regex(@"\{[^{}]*\}", RegexOptions.Compiled);
    private static readonly Regex AnyTagRegex = new Regex(@"\[[^\[\]]+\]|<[^<>]+>", RegexOptions.Compiled);
    private static readonly Regex StrayFileRegex = new Regex(@"(\.bak|\.old|\.orig|\.tmp|~)$|backup|copy of| - copy|\(\d+\)\.", RegexOptions.Compiled | RegexOptions.IgnoreCase);

    public static int Main(string[] args) {
        Options o;
        try { o = Parse(args); } catch (Exception e) {
            Console.WriteLine("Argument error: " + e.Message);
            Console.WriteLine("Usage: ProjectAudit.exe --pristine en.csv --target ar.csv --src-col 1 --tgt-col 2 [--mode logical|visual] [options]  (see header of ProjectAudit.cs)");
            return 2;
        }
        maxReport = o.MaxReport;

        byte[] pristineBytes = File.ReadAllBytes(o.Pristine);
        byte[] targetBytes = File.ReadAllBytes(o.Target);
        string pristineText = new UTF8Encoding(false).GetString(pristineBytes);
        string targetText = new UTF8Encoding(false).GetString(targetBytes);
        List<List<string>> pr = ArabicReshaperRef.ReadCsv(pristineText);
        List<List<string>> tg = ArabicReshaperRef.ReadCsv(targetText);
        int firstRow = o.NoHeader ? 0 : 1;

        Console.WriteLine("Arabic localization pre-flight audit");
        Console.WriteLine("  pristine: " + o.Pristine + " (" + pr.Count + " rows)");
        Console.WriteLine("  target:   " + o.Target + " (" + tg.Count + " rows), mode=" + (o.Visual ? "visual" : "logical"));
        Console.WriteLine();

        // 1. Table / schema integrity ---------------------------------------------------------
        CheckResult c1 = Begin("1. Table/schema integrity");
        if (pr.Count != tg.Count) Err(c1, "row count differs: pristine " + pr.Count + ", target " + tg.Count);
        int rows = Math.Min(pr.Count, tg.Count);
        for (int r = 0; r < rows; r++) {
            if (pr[r].Count != tg[r].Count) Err(c1, RowName(pr, r, o) + ": column count " + pr[r].Count + " -> " + tg[r].Count);
        }
        if (o.SrcCol >= 0 && pr.Count > 0 && o.SrcCol >= pr[0].Count) Err(c1, "--src-col " + o.SrcCol + " is outside the pristine header");
        if (o.TgtCol >= 0 && tg.Count > 0 && o.TgtCol >= tg[0].Count) Err(c1, "--tgt-col " + o.TgtCol + " is outside the target header");

        // Per-row string checks ------------------------------------------------------------------
        CheckResult c2 = Begin("2. Placeholder parity (1:1, case-sensitive)");
        CheckResult c3 = Begin("3. Line-start control directives");
        CheckResult c4 = Begin("4. Balanced rich-text tags" + (o.Visual ? " per line" : ""));
        CheckResult c5 = Begin("5. Visible line length & line count");
        CheckResult c6 = Begin("6. Shaping / idempotency sanity");
        CheckResult c7 = Begin("7. Invisible & unsupported characters");
        Regex directive = string.IsNullOrEmpty(o.Directive) ? null : new Regex(o.Directive);
        if (o.MaxWidth <= 0 && o.MaxLines <= 0) Skip(c5, "no --max-width / --max-lines given");
        int untranslated = 0;

        for (int r = firstRow; r < rows; r++) {
            string src = Cell(pr[r], o.SrcCol);
            string tgt = Cell(tg[r], o.TgtCol);
            string name = RowName(pr, r, o);
            if (tgt.Length == 0) {
                if (src.Trim().Length > 0) untranslated++;
                continue;
            }

            // 2
            List<string> ps = Placeholders(src), pt = Placeholders(tgt);
            if (!SameMultiset(ps, pt)) Err(c2, name + ": source {" + string.Join(" ", ps.ToArray()) + "} vs target {" + string.Join(" ", pt.ToArray()) + "}");
            if (Count(tgt, '{') != Count(tgt, '}')) Err(c2, name + ": unbalanced braces in target");
            foreach (Match m in BraceRegex.Matches(tgt)) {
                if (ArabicReshaperRef.ContainsArabic(m.Value) || ArabicReshaperRef.ContainsPresentationForms(m.Value)) Err(c2, name + ": Arabic inside placeholder " + m.Value);
            }

            // 3
            if (directive != null) {
                Match ms = directive.Match(src);
                if (ms.Success && ms.Index == 0 && !tgt.StartsWith(ms.Value, StringComparison.Ordinal)) Err(c3, name + ": source starts with " + ms.Value + " but target does not");
            }

            // 4
            string norm = tgt.Replace("\r\n", "\n");
            // A tag is "paired" if it is closed in the SOURCE or the target: a translator dropping
            // [/b] must fail, not make [b] look like a standalone tag.
            Dictionary<string, bool> paired = ArabicReshaperRef.CollectClosedTagNames(src);
            foreach (string n in ArabicReshaperRef.CollectClosedTagNames(norm).Keys) paired[n] = true;
            if (!o.Visual) {
                foreach (string n in TagNames(src).Keys) {
                    if (!TagNames(norm).ContainsKey(n)) Err(c4, name + ": tag '" + n + "' from the source is missing in the target");
                }
            }
            string[] subLines = o.Visual ? norm.Split('\n') : new string[] { norm };
            for (int li = 0; li < subLines.Length; li++) {
                string problem = TagProblem(subLines[li], paired);
                if (problem != null) Err(c4, name + (o.Visual ? " line " + (li + 1) : "") + ": " + problem);
            }

            // 5
            if (!c5.Skipped) {
                string[] ls = norm.Split('\n');
                if (o.MaxLines > 0 && ls.Length > o.MaxLines) Err(c5, name + ": " + ls.Length + " lines (max " + o.MaxLines + ")");
                if (o.MaxWidth > 0) {
                    for (int li = 0; li < ls.Length; li++) {
                        int vis = ArabicReshaperRef.GetVisibleLength(ls[li]);
                        if (vis > o.MaxWidth) Err(c5, name + " line " + (li + 1) + ": visible length " + vis + " > " + o.MaxWidth);
                    }
                }
            }

            // 6
            if (!o.Visual) {
                if (ArabicReshaperRef.ContainsPresentationForms(tgt)) Err(c6, name + ": logical text contains presentation-form glyphs (already reshaped?)");
            } else if (ArabicReshaperRef.ContainsArabic(tgt) || ArabicReshaperRef.ContainsPresentationForms(tgt)) {
                foreach (char ch in tgt) {
                    if (ArabicReshaperRef.IsShapeableLetter(ch)) { Err(c6, name + ": unshaped letter U+" + ((int)ch).ToString("X4") + " in visual output"); break; }
                }
            }

            // 7
            foreach (char ch in tgt) {
                string what = InvisibleName(ch, o.NoDiacritics);
                if (what != null) { Err(c7, name + ": " + what + " (U+" + ((int)ch).ToString("X4") + ")"); break; }
            }
        }
        if (untranslated > 0) Warn(c2, untranslated + " row(s) have source text but an empty target (untranslated)");

        // 8. Font cmap ---------------------------------------------------------------------------
        CheckResult c8 = Begin("8. Font cmap coverage");
        if (string.IsNullOrEmpty(o.Font)) {
            Skip(c8, "no --font given (export embedded SWF/asset fonts to .ttf first)");
        } else if (!File.Exists(o.Font)) {
            Err(c8, "font not found: " + o.Font);
        } else {
            Dictionary<int, bool> cmap = null;
            try { cmap = FontCmap.Read(o.Font); } catch (Exception e) { Err(c8, "cannot read cmap: " + e.Message); }
            if (cmap != null) {
                SortedDictionary<int, bool> missing = new SortedDictionary<int, bool>();
                for (int r = firstRow; r < rows; r++) {
                    // Tags and placeholders are consumed by the engine, never drawn with this font.
                    string tgt = PlaceholderRegex.Replace(AnyTagRegex.Replace(Cell(tg[r], o.TgtCol), ""), "");
                    for (int i = 0; i < tgt.Length; i++) {
                        int cp = char.IsSurrogatePair(tgt, i) ? char.ConvertToUtf32(tgt, i) : tgt[i];
                        if (cp > 0xFFFF) i++;
                        if (cp < 0x20) continue;
                        if (!cmap.ContainsKey(cp)) missing[cp] = true;
                    }
                }
                if (missing.Count > 0) {
                    StringBuilder sb = new StringBuilder();
                    int n = 0;
                    foreach (int cp in missing.Keys) { if (n++ == 40) { sb.Append(" ..."); break; } sb.Append(" U+").Append(cp.ToString("X4")); }
                    Err(c8, missing.Count + " code point(s) not in font:" + sb);
                }
            }
        }

        // 9. Byte hygiene --------------------------------------------------------------------------
        CheckResult c9 = Begin("9. Byte & line-ending hygiene");
        bool pBom = HasBom(pristineBytes), tBom = HasBom(targetBytes);
        if (tBom && !pBom) Err(c9, "target has a UTF-8 BOM but the pristine file does not");
        if (!tBom && pBom) Err(c9, "pristine file has a UTF-8 BOM but the target does not");
        string pEol = ArabicReshaperRef.DetectLineEnding(pristineText), tEol = ArabicReshaperRef.DetectLineEnding(targetText);
        if (pEol != tEol) Warn(c9, "line endings differ: pristine " + (pEol == "\r\n" ? "CRLF" : "LF") + ", target " + (tEol == "\r\n" ? "CRLF" : "LF"));
        if (!string.IsNullOrEmpty(o.GameDir)) {
            if (!Directory.Exists(o.GameDir)) {
                Err(c9, "game dir not found: " + o.GameDir);
            } else {
                foreach (string f in Directory.GetFiles(o.GameDir, "*", SearchOption.AllDirectories)) {
                    string fn = Path.GetFileName(f);
                    if (StrayFileRegex.IsMatch(fn)) Err(c9, "stray backup/temp file in live game folder: " + f);
                    string ext = Path.GetExtension(f).ToLowerInvariant();
                    if (ext == ".bat" || ext == ".cmd") {
                        byte[] b = File.ReadAllBytes(f);
                        if (HasBom(b)) Err(c9, fn + ": .bat/.cmd saved with BOM");
                        for (int i = 0; i < b.Length; i++) {
                            if (b[i] == (byte)'\n' && (i == 0 || b[i - 1] != (byte)'\r')) { Err(c9, fn + ": LF line ending (needs CRLF)"); break; }
                        }
                    }
                }
            }
        }

        // 10. Blacklist & DNT ----------------------------------------------------------------------
        CheckResult c10 = Begin("10. Linguistic blacklist & DNT");
        if (string.IsNullOrEmpty(o.Blacklist) && string.IsNullOrEmpty(o.Dnt)) Skip(c10, "no --blacklist / --dnt given");
        if (!string.IsNullOrEmpty(o.Blacklist)) {
            if (o.Visual) {
                Warn(c10, "blacklist skipped in visual mode: run the audit in logical mode on the logical dictionary");
            } else {
                List<string[]> terms = ReadTermFile(o.Blacklist, true);
                for (int r = firstRow; r < rows; r++) {
                    string tgt = Cell(tg[r], o.TgtCol);
                    foreach (string[] t in terms) {
                        if (tgt.IndexOf(t[0], StringComparison.Ordinal) >= 0) {
                            string msg = RowName(pr, r, o) + ": banned/suspicious term '" + t[0] + "'" + (t[1].Length > 0 ? " (use: " + t[1] + ")" : "") + " - check context";
                            if (o.StrictBlacklist) Err(c10, msg); else Warn(c10, msg);
                        }
                    }
                }
            }
        }
        if (!string.IsNullOrEmpty(o.Dnt)) {
            List<string[]> dnt = ReadTermFile(o.Dnt, false);
            for (int r = firstRow; r < rows; r++) {
                string src = Cell(pr[r], o.SrcCol), tgt = Cell(tg[r], o.TgtCol);
                if (tgt.Length == 0) continue;
                foreach (string[] t in dnt) {
                    Regex term = WholeTerm(t[0]); // "Butch" must not match "Butcher's", "Steam" not "Steaming"
                    if (term.IsMatch(src) && !term.IsMatch(tgt)) Err(c10, RowName(pr, r, o) + ": DNT term '" + t[0] + "' missing from target");
                }
            }
        }

        // Report -------------------------------------------------------------------------------------
        int totalErr = 0, totalWarn = 0;
        foreach (CheckResult r in Results) {
            totalErr += r.Errors;
            totalWarn += r.Warnings;
            string status = r.Errors > 0 ? "[FAIL]" : (r.Skipped ? "[SKIP]" : (r.Warnings > 0 ? "[WARN]" : "[PASS]"));
            string extra = r.Errors > 0 || r.Warnings > 0 ? "  (" + r.Errors + " errors, " + r.Warnings + " warnings)" : "";
            if (r.Skipped && r.Errors == 0) extra += "  - " + r.SkipReason;
            Console.WriteLine(status + " " + r.Name + extra);
            foreach (string l in r.Lines) Console.WriteLine(l);
            int hidden = r.Errors + r.Warnings - r.Lines.Count;
            if (hidden > 0) Console.WriteLine("  ... " + hidden + " more");
        }
        Console.WriteLine();
        Console.WriteLine(totalErr == 0 ? "GATE PASSED: 0 errors, " + totalWarn + " warnings." : "GATE FAILED: " + totalErr + " errors, " + totalWarn + " warnings.");
        return totalErr == 0 ? 0 : 1;
    }

    // ------------------------------------------------------------------------------- helpers

    private static Options Parse(string[] a) {
        Options o = new Options();
        for (int i = 0; i < a.Length; i++) {
            string k = a[i];
            Func<string> next = delegate {
                if (i + 1 >= a.Length) throw new ArgumentException(k + " needs a value");
                return a[++i];
            };
            switch (k) {
                case "--pristine": o.Pristine = next(); break;
                case "--target": o.Target = next(); break;
                case "--src-col": o.SrcCol = int.Parse(next()); break;
                case "--tgt-col": o.TgtCol = int.Parse(next()); break;
                case "--key-col": o.KeyCol = int.Parse(next()); break;
                case "--mode": {
                    string mode = next();
                    if (mode != "logical" && mode != "visual") throw new ArgumentException("--mode must be 'logical' or 'visual', got '" + mode + "'");
                    o.Visual = mode == "visual";
                    break;
                }
                case "--no-header": o.NoHeader = true; break;
                case "--max-width": o.MaxWidth = int.Parse(next()); break;
                case "--max-lines": o.MaxLines = int.Parse(next()); break;
                case "--directive": o.Directive = next(); break;
                case "--font": o.Font = next(); break;
                case "--no-diacritics": o.NoDiacritics = true; break;
                case "--game-dir": o.GameDir = next(); break;
                case "--blacklist": o.Blacklist = next(); break;
                case "--strict-blacklist": o.StrictBlacklist = true; break;
                case "--dnt": o.Dnt = next(); break;
                case "--max-report": o.MaxReport = int.Parse(next()); break;
                default: throw new ArgumentException("unknown option " + k);
            }
        }
        if (o.Pristine == null || o.Target == null) throw new ArgumentException("--pristine and --target are required");
        if (o.SrcCol < 0 || o.TgtCol < 0) throw new ArgumentException("--src-col and --tgt-col are required");
        return o;
    }

    private static string Cell(List<string> row, int col) {
        return col < row.Count ? (row[col] ?? "") : "";
    }

    private static string RowName(List<List<string>> rows, int r, Options o) {
        string key = r < rows.Count ? Cell(rows[r], o.KeyCol) : "";
        return "row " + (r + 1) + (key.Length > 0 ? " [" + (key.Length > 40 ? key.Substring(0, 40) + "..." : key) + "]" : "");
    }

    private static List<string> Placeholders(string s) {
        List<string> l = new List<string>();
        foreach (Match m in PlaceholderRegex.Matches(s)) l.Add(m.Value);
        l.Sort(StringComparer.Ordinal);
        return l;
    }

    private static bool SameMultiset(List<string> a, List<string> b) {
        if (a.Count != b.Count) return false;
        for (int i = 0; i < a.Count; i++) if (!string.Equals(a[i], b[i], StringComparison.Ordinal)) return false;
        return true;
    }

    private static int Count(string s, char c) {
        int n = 0;
        foreach (char x in s) if (x == c) n++;
        return n;
    }

    /// <summary>Null if every paired tag opens and closes in order; otherwise a description of the first problem.</summary>
    private static string TagProblem(string text, Dictionary<string, bool> paired) {
        List<string> stack = new List<string>();
        foreach (Match m in AnyTagRegex.Matches(text)) {
            string t = m.Value;
            if (t.StartsWith("[/") || t.StartsWith("</")) {
                string name = t.Substring(2, t.Length - 3).Trim().ToLowerInvariant();
                if (stack.Count == 0) return "closing " + t + " without an opening tag (upstream typo?)";
                string top = stack[stack.Count - 1];
                if (top != name) return "closing " + t + " while '" + top + "' is open (mismatched tags)";
                stack.RemoveAt(stack.Count - 1);
            } else if (!t.EndsWith("/>") && !t.EndsWith("/]")) {
                string name = ArabicReshaperRef.ExtractTagName(t).ToLowerInvariant();
                if (paired.ContainsKey(name)) stack.Add(name);
            }
        }
        return stack.Count == 0 ? null : "unclosed tag(s): " + string.Join(", ", stack.ToArray());
    }

    private static string InvisibleName(char c, bool noDiacritics) {
        if (c == '\u200B') return "zero-width space";
        if (c == '\u200C') return "ZWNJ";
        if (c == '\u200D') return "ZWJ";
        if (c == '\u200E') return "LRM";
        if (c == '\u200F') return "RLM";
        if (c >= '\u202A' && c <= '\u202E') return "BiDi embedding control";
        if (c >= '\u2066' && c <= '\u2069') return "BiDi isolate control";
        if (c == '\u00A0') return "no-break space";
        if (c == '\uFEFF') return "in-string BOM";
        if (noDiacritics && ArabicReshaperRef.IsDiacritic(c)) return "diacritic (font has no combining marks)";
        return null;
    }

    private static bool HasBom(byte[] b) {
        return b.Length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF;
    }

    /// <summary>Lines of "term" or "term => note"; blank lines and '#' comments ignored.</summary>
    private static List<string[]> ReadTermFile(string path, bool allowNote) {
        List<string[]> list = new List<string[]>();
        foreach (string raw in File.ReadAllLines(path, new UTF8Encoding(false))) {
            string line = raw.Trim().TrimStart('\uFEFF');
            if (line.Length == 0 || line.StartsWith("#")) continue;
            string term = line, note = "";
            int arrow = line.IndexOf("=>", StringComparison.Ordinal);
            if (allowNote && arrow > 0) { term = line.Substring(0, arrow).Trim(); note = line.Substring(arrow + 2).Trim(); }
            if (term.Length > 0) list.Add(new string[] { term, note });
        }
        return list;
    }
}

/// <summary>Minimal OpenType/TrueType cmap reader (formats 4 and 12; first face of a .ttc).</summary>
public static class FontCmap {
    public static Dictionary<int, bool> Read(string path) {
        byte[] d = File.ReadAllBytes(path);
        int face = 0;
        if (Tag(d, 0) == "ttcf") face = (int)U32(d, 12);
        int numTables = U16(d, face + 4);
        int cmap = -1;
        for (int i = 0; i < numTables; i++) {
            int rec = face + 12 + 16 * i;
            if (Tag(d, rec) == "cmap") cmap = (int)U32(d, rec + 8);
        }
        if (cmap < 0) throw new InvalidDataException("no cmap table (is this a .ttf/.otf file?)");

        Dictionary<int, bool> covered = new Dictionary<int, bool>();
        int numSub = U16(d, cmap + 2);
        for (int s = 0; s < numSub; s++) {
            int platform = U16(d, cmap + 4 + 8 * s);
            int encoding = U16(d, cmap + 6 + 8 * s);
            int off = cmap + (int)U32(d, cmap + 8 + 8 * s);
            bool unicode = platform == 0 || (platform == 3 && (encoding == 1 || encoding == 10));
            if (!unicode) continue;
            int format = U16(d, off);
            if (format == 4) ReadFormat4(d, off, covered);
            else if (format == 12) ReadFormat12(d, off, covered);
        }
        return covered;
    }

    private static void ReadFormat4(byte[] d, int off, Dictionary<int, bool> covered) {
        int segX2 = U16(d, off + 6);
        int ends = off + 14, starts = ends + segX2 + 2, deltas = starts + segX2, ranges = deltas + segX2;
        for (int i = 0; i < segX2 / 2; i++) {
            int end = U16(d, ends + 2 * i), start = U16(d, starts + 2 * i);
            int delta = (short)U16(d, deltas + 2 * i);
            int rangeOffPos = ranges + 2 * i;
            int rangeOff = U16(d, rangeOffPos);
            for (int c = start; c <= end && c != 0xFFFF; c++) {
                int glyph;
                if (rangeOff == 0) {
                    glyph = (c + delta) & 0xFFFF;
                } else {
                    int addr = rangeOffPos + rangeOff + 2 * (c - start);
                    glyph = addr + 1 < d.Length ? U16(d, addr) : 0;
                    if (glyph != 0) glyph = (glyph + delta) & 0xFFFF;
                }
                if (glyph != 0) covered[c] = true;
            }
        }
    }

    private static void ReadFormat12(byte[] d, int off, Dictionary<int, bool> covered) {
        long groups = U32(d, off + 12);
        for (long g = 0; g < groups; g++) {
            int p = off + 16 + (int)(12 * g);
            long start = U32(d, p), end = U32(d, p + 4), startGlyph = U32(d, p + 8);
            for (long c = start; c <= end && c <= 0x10FFFF; c++) {
                if (startGlyph + (c - start) != 0) covered[(int)c] = true;
            }
        }
    }

    private static int U16(byte[] d, int p) { return (d[p] << 8) | d[p + 1]; }
    private static long U32(byte[] d, int p) { return ((long)d[p] << 24) | ((long)d[p + 1] << 16) | ((long)d[p + 2] << 8) | d[p + 3]; }
    private static string Tag(byte[] d, int p) { return Encoding.ASCII.GetString(d, p, 4); }
}
