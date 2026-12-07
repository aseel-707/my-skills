using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;

/// <summary>
/// Reference Arabic Visual Processor & RFC 4180 CSV Parser for legacy LTR game engines.
/// Compiles with built-in Windows .NET Framework 4.x csc.exe (C# 5 compatible) or dotnet.
/// Handles: double-reshape guard, Hamza (U+0621) joining, Tatweel (U+0640), diacritics
/// (strip or keep attached, incl. on Lam-Alef), all 4 Lam-Alef ligatures, extended letters
/// (Alef Wasla, Peh, Tcheh, Jeh, Veh, Keheh, Gaf, Farsi Yeh), pure-LTR lines, embedded LTR
/// runs ("HP +25%", "Deal {amount} damage") kept in order, numeric ranges/ratios (2-5, 3/10),
/// Arabic-Indic digits, line-start control directives ([m:...]), and paired [tag]/<tag>
/// propagation across both inserted and pre-existing line breaks.
///
/// Usage:  ArabicReshaperRef.exe --self-test
/// Build:  csc /nologo /codepage:65001 /out:ArabicReshaperRef.exe ArabicReshaperRef.cs
/// </summary>
public class ArabicReshaperRef {
    private class Glyph {
        public char Isolated, Final, Initial, Medial;
        public Glyph(int iso, int fin, int ini, int med) {
            Isolated = (char)iso;
            Final = (char)fin;
            Initial = (char)ini;
            Medial = (char)med;
        }
    }

    private static readonly Dictionary<char, Glyph> Map = new Dictionary<char, Glyph>() {
        { '\u0621', new Glyph(0xFE80, 0xFE80, 0xFE80, 0xFE80) }, // Hamza (non-connecting)
        { '\u0622', new Glyph(0xFE81, 0xFE82, 0xFE81, 0xFE82) }, // Alef Madda
        { '\u0623', new Glyph(0xFE83, 0xFE84, 0xFE83, 0xFE84) }, // Alef Hamza Above
        { '\u0624', new Glyph(0xFE85, 0xFE86, 0xFE85, 0xFE86) }, // Waw Hamza
        { '\u0625', new Glyph(0xFE87, 0xFE88, 0xFE87, 0xFE88) }, // Alef Hamza Below
        { '\u0626', new Glyph(0xFE89, 0xFE8A, 0xFE8B, 0xFE8C) }, // Yeh Hamza
        { '\u0627', new Glyph(0xFE8D, 0xFE8E, 0xFE8D, 0xFE8E) }, // Alef
        { '\u0628', new Glyph(0xFE8F, 0xFE90, 0xFE91, 0xFE92) }, // Beh
        { '\u0629', new Glyph(0xFE93, 0xFE94, 0xFE93, 0xFE94) }, // Teh Marbuta
        { '\u062A', new Glyph(0xFE95, 0xFE96, 0xFE97, 0xFE98) }, // Teh
        { '\u062B', new Glyph(0xFE99, 0xFE9A, 0xFE9B, 0xFE9C) }, // Theh
        { '\u062C', new Glyph(0xFE9D, 0xFE9E, 0xFE9F, 0xFEA0) }, // Jeem
        { '\u062D', new Glyph(0xFEA1, 0xFEA2, 0xFEA3, 0xFEA4) }, // Hah
        { '\u062E', new Glyph(0xFEA5, 0xFEA6, 0xFEA7, 0xFEA8) }, // Khah
        { '\u062F', new Glyph(0xFEA9, 0xFEAA, 0xFEA9, 0xFEAA) }, // Dal
        { '\u0630', new Glyph(0xFEAB, 0xFEAC, 0xFEAB, 0xFEAC) }, // Thal
        { '\u0631', new Glyph(0xFEAD, 0xFEAE, 0xFEAD, 0xFEAE) }, // Reh
        { '\u0632', new Glyph(0xFEAF, 0xFEB0, 0xFEAF, 0xFEB0) }, // Zain
        { '\u0633', new Glyph(0xFEB1, 0xFEB2, 0xFEB3, 0xFEB4) }, // Seen
        { '\u0634', new Glyph(0xFEB5, 0xFEB6, 0xFEB7, 0xFEB8) }, // Sheen
        { '\u0635', new Glyph(0xFEB9, 0xFEBA, 0xFEBB, 0xFEBC) }, // Sad
        { '\u0636', new Glyph(0xFEBD, 0xFEBE, 0xFEBF, 0xFEC0) }, // Dad
        { '\u0637', new Glyph(0xFEC1, 0xFEC2, 0xFEC3, 0xFEC4) }, // Tah
        { '\u0638', new Glyph(0xFEC5, 0xFEC6, 0xFEC7, 0xFEC8) }, // Zah
        { '\u0639', new Glyph(0xFEC9, 0xFECA, 0xFECB, 0xFECC) }, // Ain
        { '\u063A', new Glyph(0xFECD, 0xFECE, 0xFECF, 0xFED0) }, // Ghain
        { '\u0640', new Glyph(0x0640, 0x0640, 0x0640, 0x0640) }, // Tatweel (dual-connecting)
        { '\u0641', new Glyph(0xFED1, 0xFED2, 0xFED3, 0xFED4) }, // Feh
        { '\u0642', new Glyph(0xFED5, 0xFED6, 0xFED7, 0xFED8) }, // Qaf
        { '\u0643', new Glyph(0xFED9, 0xFEDA, 0xFEDB, 0xFEDC) }, // Kaf
        { '\u0644', new Glyph(0xFEDD, 0xFEDE, 0xFEDF, 0xFEE0) }, // Lam
        { '\u0645', new Glyph(0xFEE1, 0xFEE2, 0xFEE3, 0xFEE4) }, // Meem
        { '\u0646', new Glyph(0xFEE5, 0xFEE6, 0xFEE7, 0xFEE8) }, // Noon
        { '\u0647', new Glyph(0xFEE9, 0xFEEA, 0xFEEB, 0xFEEC) }, // Heh
        { '\u0648', new Glyph(0xFEED, 0xFEEE, 0xFEED, 0xFEEE) }, // Waw
        { '\u0649', new Glyph(0xFEEF, 0xFEF0, 0xFEEF, 0xFEF0) }, // Alef Maksura
        { '\u064A', new Glyph(0xFEF1, 0xFEF2, 0xFEF3, 0xFEF4) }, // Yeh
        // Extended letters (Presentation Forms-A, U+FB50-FDFF): the font must cover these too if used.
        { '\u0671', new Glyph(0xFB50, 0xFB51, 0xFB50, 0xFB51) }, // Alef Wasla
        { '\u067E', new Glyph(0xFB56, 0xFB57, 0xFB58, 0xFB59) }, // Peh
        { '\u0686', new Glyph(0xFB7A, 0xFB7B, 0xFB7C, 0xFB7D) }, // Tcheh
        { '\u0698', new Glyph(0xFB8A, 0xFB8B, 0xFB8A, 0xFB8B) }, // Jeh
        { '\u06A4', new Glyph(0xFB6A, 0xFB6B, 0xFB6C, 0xFB6D) }, // Veh
        { '\u06A9', new Glyph(0xFB8E, 0xFB8F, 0xFB90, 0xFB91) }, // Keheh
        { '\u06AF', new Glyph(0xFB92, 0xFB93, 0xFB94, 0xFB95) }, // Gaf
        { '\u06CC', new Glyph(0xFBFC, 0xFBFD, 0xFBFE, 0xFBFF) }  // Farsi Yeh
    };

    /// <summary>Estimated runtime width of a {placeholder} (e.g. {Catname}) when measuring visible length.</summary>
    public static int PlaceholderWidth = 6;
    /// <summary>Estimated runtime width of a printf specifier (%d, %s) when measuring visible length.</summary>
    public static int PrintfWidth = 3;

    // Atomic LTR tokens: placeholders, BBCode/XML tags, printf specifiers, English runs,
    // signed numbers/percents, ranges (2-5), ratios (3/10), and Arabic-Indic digits.
    private const string LtrTokenPattern =
        @"\{[^{}]+\}" +
        @"|\[[^\[\]]*\]" +
        @"|<[^<>]+>" +
        @"|(?<![\d٠-٩])%(?:\d+\$)?[+\-#0]*\d*(?:\.\d+)?[diufFeEgGxXoscpa%]" +
        @"|[a-zA-Z]+(?:[\s'’.\-/][a-zA-Z0-9]+)*" +
        @"|[+\-]?[\d٠-٩]+(?:[.,][\d٠-٩]+)?(?:\s*[-/x×]\s*[+\-]?[\d٠-٩]+(?:[.,][\d٠-٩]+)?)?%?";

    private static readonly Regex LtrTokenRegex = new Regex(LtrTokenPattern, RegexOptions.Compiled);
    private static readonly Regex StripMarkupRegex = new Regex(@"\[[^\[\]]*\]|<[^<>]+>", RegexOptions.Compiled);
    private static readonly Regex AnyTagRegex = new Regex(@"\[[^\[\]]+\]|<[^<>]+>", RegexOptions.Compiled);
    private static readonly Regex CloseTagRegex = new Regex(@"\[/([^\[\]]+)\]|</([^<>]+)>", RegexOptions.Compiled);
    // printf specifiers: no space flag, and never right after a digit, so "25% damage" / "50% chance" are plain text.
    private static readonly Regex PlaceholderRegex = new Regex(@"\{[^{}]+\}|(?<![\d٠-٩])%(?:\d+\$)?[+\-#0]*\d*(?:\.\d+)?[diufFeEgGxXoscpa]", RegexOptions.Compiled);

    // ---------------------------------------------------------------- character classes

    public static bool ContainsArabic(string s) {
        if (string.IsNullOrEmpty(s)) return false;
        for (int i = 0; i < s.Length; i++) {
            char c = s[i];
            if (c >= '\u0600' && c <= '\u06FF') return true;
        }
        return false;
    }

    /// <summary>True for Presentation Forms-A (FB50-FDFF) and -B (FE70-FEFC). U+FEFF (BOM) is NOT included.</summary>
    public static bool IsPresentationForm(char c) {
        return (c >= '\uFB50' && c <= '\uFDFF') || (c >= '\uFE70' && c <= '\uFEFC');
    }

    public static bool ContainsPresentationForms(string s) {
        if (string.IsNullOrEmpty(s)) return false;
        for (int i = 0; i < s.Length; i++) {
            if (IsPresentationForm(s[i])) return true;
        }
        return false;
    }

    /// <summary>True if c is a logical Arabic letter that a legacy pipeline must have shaped (Tatweel excluded).</summary>
    public static bool IsShapeableLetter(char c) {
        return c != '\u0640' && Map.ContainsKey(c);
    }

    public static bool IsDiacritic(char c) {
        return (c >= '\u064B' && c <= '\u065F') || c == '\u0670';
    }

    private static bool IsLamAlefBase(char c) {
        return c == '\uFEF5' || c == '\uFEF7' || c == '\uFEF9' || c == '\uFEFB';
    }

    private static bool ConnectsToNext(char c) {
        if (c == '\u0640') return true;
        Glyph g;
        if (!Map.TryGetValue(c, out g)) return false;
        return g.Initial != g.Isolated;
    }

    private static bool ConnectsToPrev(char c) {
        if (c == '\u0621') return false; // Standalone Hamza NEVER connects to previous
        if (c == '\u0640') return true;
        if (IsLamAlefBase(c)) return true;
        return Map.ContainsKey(c);
    }

    public static string SanitizeInvisibleChars(string input, bool stripDiacritics) {
        if (string.IsNullOrEmpty(input)) return input;
        StringBuilder sb = new StringBuilder(input.Length);
        for (int i = 0; i < input.Length; i++) {
            char c = input[i];
            if (c == '\uFEFF' || (c >= '\u200B' && c <= '\u200F') || (c >= '\u202A' && c <= '\u202E') || (c >= '\u2066' && c <= '\u2069')) {
                continue; // Strip BOM, ZWSP/ZWNJ/ZWJ, LRM/RLM, BiDi embeddings/isolates: missing-glyph boxes in legacy fonts
            }
            if (c == '\u00A0') {
                sb.Append(' ');
                continue;
            }
            if (stripDiacritics && IsDiacritic(c)) {
                continue;
            }
            sb.Append(c);
        }
        return sb.ToString();
    }

    // ---------------------------------------------------------------- shaping

    public static string Reshape(string input, bool stripDiacritics) {
        if (string.IsNullOrEmpty(input)) return input;

        // Sanitize first so an in-string BOM (U+FEFF) can never trip the guard below.
        string clean = SanitizeInvisibleChars(input, stripDiacritics);
        if (ContainsPresentationForms(clean)) {
            throw new InvalidOperationException("Double-reshape guard triggered: input already contains presentation-form glyphs (U+FB50-FDFF / U+FE70-FEFC).");
        }

        // Collapse Lam + Alef variants. Diacritics between them are kept (placed after the ligature).
        StringBuilder pre = new StringBuilder(clean.Length);
        for (int i = 0; i < clean.Length; i++) {
            if (clean[i] == '\u0644') {
                int j = i + 1;
                while (j < clean.Length && IsDiacritic(clean[j])) j++;
                if (j < clean.Length) {
                    char next = clean[j];
                    char lig = '\0';
                    if (next == '\u0622') lig = '\uFEF5';
                    else if (next == '\u0623') lig = '\uFEF7';
                    else if (next == '\u0625') lig = '\uFEF9';
                    else if (next == '\u0627') lig = '\uFEFB';
                    if (lig != '\0') {
                        pre.Append(lig);
                        for (int k = i + 1; k < j; k++) pre.Append(clean[k]);
                        i = j;
                        continue;
                    }
                }
            }
            pre.Append(clean[i]);
        }

        string s = pre.ToString();
        StringBuilder outChars = new StringBuilder(s.Length);

        for (int i = 0; i < s.Length; i++) {
            char c = s[i];
            if (IsDiacritic(c)) {
                outChars.Append(c);
                continue;
            }

            int prevIdx = i - 1;
            while (prevIdx >= 0 && IsDiacritic(s[prevIdx])) prevIdx--;
            bool prevConnects = prevIdx >= 0 && ConnectsToNext(s[prevIdx]);

            int nextIdx = i + 1;
            while (nextIdx < s.Length && IsDiacritic(s[nextIdx])) nextIdx++;
            bool nextConnects = nextIdx < s.Length && ConnectsToPrev(s[nextIdx]);

            Glyph g;
            if (Map.TryGetValue(c, out g)) {
                if (c == '\u0640') {
                    outChars.Append(c);
                } else if (prevConnects && nextConnects && g.Medial != g.Isolated) {
                    outChars.Append(g.Medial);
                } else if (prevConnects && g.Final != g.Isolated) {
                    outChars.Append(g.Final);
                } else if (nextConnects && g.Initial != g.Isolated) {
                    outChars.Append(g.Initial);
                } else {
                    outChars.Append(g.Isolated);
                }
            } else if (IsLamAlefBase(c)) {
                outChars.Append(prevConnects ? (char)(c + 1) : c);
            } else {
                outChars.Append(c);
            }
        }
        return outChars.ToString();
    }

    // ---------------------------------------------------------------- BiDi (visual reordering)

    private enum TokKind { Text, Latin, Number, Placeholder, Tag, LtrRun }

    private class Tok {
        public string Text;
        public TokKind Kind;
        public Tok(string text, TokKind kind) { Text = text; Kind = kind; }
        public bool IsLtr { get { return Kind != TokKind.Text; } }
    }

    private static TokKind Classify(string tokenText) {
        char c = tokenText[0];
        if (c == '{' || c == '%') return TokKind.Placeholder;
        if (c == '[' || c == '<') return TokKind.Tag;
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')) return TokKind.Latin;
        return TokKind.Number;
    }

    private static List<Tok> Tokenize(string s) {
        List<Tok> toks = new List<Tok>();
        int lastIndex = 0;
        foreach (Match m in LtrTokenRegex.Matches(s)) {
            if (m.Length == 0) continue;
            if (m.Index > lastIndex) toks.Add(new Tok(s.Substring(lastIndex, m.Index - lastIndex), TokKind.Text));
            toks.Add(new Tok(m.Value, Classify(m.Value)));
            lastIndex = m.Index + m.Length;
        }
        if (lastIndex < s.Length) toks.Add(new Tok(s.Substring(lastIndex), TokKind.Text));
        return toks;
    }

    private static bool IsNeutralText(Tok t) {
        return t.Kind == TokKind.Text && !ContainsArabic(t.Text) && !ContainsPresentationForms(t.Text);
    }

    /// <summary>
    /// Approximates UBA rules W7/N1: a run that starts with an English word and continues through
    /// neutrals, placeholders, further English words and trailing numbers stays one LTR unit, so
    /// "HP +25%" and "Deal {amount} damage" keep their order. Placeholders between Arabic words
    /// are NOT merged, so "{A} {B}" inside an Arabic sentence still reads right-to-left.
    /// A bracket opened inside the run is closed inside it too (UBA N0), so "HP (100)" stays intact.
    /// A run never STARTS with a number: after Arabic, digits take the Arabic direction (UBA W2), so
    /// "تلقيت 50 XP" correctly shows XP at the far left ("XP 50 ..." visually, read right-to-left as
    /// تلقيت 50 XP), exactly like a browser or HarfBuzz renders it.
    /// </summary>
    private static List<Tok> MergeLtrRuns(List<Tok> toks) {
        toks = new List<Tok>(toks);
        List<Tok> result = new List<Tok>();
        int i = 0;
        while (i < toks.Count) {
            if (toks[i].Kind != TokKind.Latin) { result.Add(toks[i]); i++; continue; }
            int end = i;
            int j = i + 1;
            while (j < toks.Count) {
                Tok t = toks[j];
                if (t.Kind == TokKind.Latin || t.Kind == TokKind.Number) { end = j; j++; continue; }
                if (t.Kind == TokKind.Placeholder || IsNeutralText(t)) { j++; continue; }
                break; // Arabic text or a tag ends the run
            }
            end = ExtendToClosingBracket(toks, i, end, j);
            if (end == i) { result.Add(toks[i]); i++; continue; }
            StringBuilder sb = new StringBuilder();
            for (int k = i; k <= end; k++) sb.Append(toks[k].Text);
            result.Add(new Tok(sb.ToString(), TokKind.LtrRun));
            i = end + 1;
        }
        return result;
    }

    /// <summary>
    /// If neutral text inside toks[start..end] opens '(' or '[' that is not closed yet, extend the run
    /// up to the matching closer found in the neutral tokens before limit, splitting that token so
    /// only the closer (not the following space) joins the run.
    /// </summary>
    private static int ExtendToClosingBracket(List<Tok> toks, int start, int end, int limit) {
        int balance = 0;
        for (int k = start; k <= end; k++) {
            if (toks[k].Kind != TokKind.Text) continue;
            foreach (char ch in toks[k].Text) {
                if (ch == '(' || ch == '[') balance++;
                else if ((ch == ')' || ch == ']') && balance > 0) balance--;
            }
        }
        // Scan the neutral tokens after the run and also the first non-neutral one (e.g. ") كاملة"),
        // stopping at the first Arabic letter: a closer after Arabic text does not belong to the run.
        for (int k = end + 1; k <= limit && k < toks.Count && balance > 0; k++) {
            Tok t = toks[k];
            if (t.Kind != TokKind.Text) continue;
            for (int p = 0; p < t.Text.Length; p++) {
                char ch = t.Text[p];
                if ((ch >= '\u0600' && ch <= '\u06FF') || IsPresentationForm(ch)) return end;
                if (ch == '(' || ch == '[') balance++;
                else if (ch == ')' || ch == ']') {
                    balance--;
                    if (balance == 0) {
                        if (p + 1 < t.Text.Length) {
                            toks.Insert(k + 1, new Tok(t.Text.Substring(p + 1), TokKind.Text));
                            toks[k] = new Tok(t.Text.Substring(0, p + 1), TokKind.Text);
                        }
                        return k;
                    }
                }
            }
        }
        return end;
    }

    /// <summary>Splits on spaces, but never inside [...] or &lt;...&gt; (e.g. &lt;sprite name="hp"&gt;).</summary>
    private static List<string> SplitWordsKeepingTags(string para) {
        List<string> words = new List<string>();
        StringBuilder cur = new StringBuilder();
        for (int i = 0; i < para.Length; i++) {
            char ch = para[i];
            if (ch == '[' || ch == '<') {
                Match tag = AnyTagRegex.Match(para, i);
                if (tag.Success && tag.Index == i) { // a real tag: keep it whole, spaces included
                    cur.Append(tag.Value);
                    i += tag.Length - 1;
                    continue;
                }
            }
            if (ch == ' ') {
                words.Add(cur.ToString());
                cur.Length = 0;
            } else {
                cur.Append(ch);
            }
        }
        words.Add(cur.ToString());
        return words;
    }

    private static string ReverseArabicSegment(string s) {
        // Keep combining diacritics attached after their base glyph even when reversed
        List<string> clusters = new List<string>();
        for (int i = 0; i < s.Length; i++) {
            char c = s[i];
            if (IsDiacritic(c) && clusters.Count > 0) {
                clusters[clusters.Count - 1] += c;
            } else {
                char mirrored = c;
                if (c == '(') mirrored = ')';
                else if (c == ')') mirrored = '(';
                else if (c == '[') mirrored = ']';
                else if (c == ']') mirrored = '[';
                else if (c == '{') mirrored = '}';
                else if (c == '}') mirrored = '{';
                else if (c == '<') mirrored = '>';
                else if (c == '>') mirrored = '<';
                else if (c == '\u00AB') mirrored = '\u00BB';
                else if (c == '\u00BB') mirrored = '\u00AB';
                clusters.Add(mirrored.ToString());
            }
        }
        clusters.Reverse();
        return string.Concat(clusters.ToArray());
    }

    /// <summary>Reshape + visually reorder ONE line (no '\n') for an LTR-only renderer.</summary>
    public static string ProcessLine(string input, bool stripDiacritics) {
        if (string.IsNullOrWhiteSpace(input)) return input;
        if (!ContainsArabic(input)) {
            // Pure LTR line: do NOT reverse words or punctuation
            return SanitizeInvisibleChars(input, false);
        }

        string reshaped = Reshape(input, stripDiacritics);
        List<Tok> tokens = MergeLtrRuns(Tokenize(reshaped));

        // Swap matching open/close BBCode ([tag]...[/tag]) and XML (<tag>...</tag>) pairs before reversal
        SwapTagPairs(tokens, '[', ']');
        SwapTagPairs(tokens, '<', '>');

        tokens.Reverse();

        StringBuilder sb = new StringBuilder(reshaped.Length);
        for (int i = 0; i < tokens.Count; i++) {
            Tok t = tokens[i];
            sb.Append(t.IsLtr ? t.Text : ReverseArabicSegment(t.Text));
        }
        return sb.ToString();
    }

    private static void SwapTagPairs(List<Tok> tokens, char openCh, char closeCh) {
        string openStr = openCh.ToString();
        string closeEnd = closeCh.ToString();
        string closePrefix = openStr + "/";
        List<int> openStack = new List<int>();
        Dictionary<int, int> pairs = new Dictionary<int, int>();

        for (int i = 0; i < tokens.Count; i++) {
            if (tokens[i].Kind != TokKind.Tag) continue;
            string t = tokens[i].Text;
            if (!t.StartsWith(openStr) || !t.EndsWith(closeEnd)) continue;
            if (t.StartsWith(closePrefix)) {
                string closeName = t.Substring(2, t.Length - 3).Trim();
                for (int j = openStack.Count - 1; j >= 0; j--) {
                    int openIdx = openStack[j];
                    if (string.Equals(ExtractTagName(tokens[openIdx].Text), closeName, StringComparison.OrdinalIgnoreCase)) {
                        pairs[openIdx] = i;
                        openStack.RemoveAt(j);
                        break;
                    }
                }
            } else if (!t.EndsWith("/" + closeEnd)) {
                openStack.Add(i);
            }
        }

        foreach (KeyValuePair<int, int> pair in pairs) {
            string tmp = tokens[pair.Key].Text;
            tokens[pair.Key].Text = tokens[pair.Value].Text;
            tokens[pair.Value].Text = tmp;
        }
    }

    // ---------------------------------------------------------------- tags & wrapping

    /// <summary>Tag name of an open tag: [s:.7] -> s, [b] -> b, &lt;color=#fff&gt; -> color.</summary>
    public static string ExtractTagName(string openToken) {
        string inner = openToken.Substring(1, openToken.Length - 2).Trim();
        int sep = inner.IndexOfAny(new char[] { ':', '=', ' ' });
        return sep > 0 ? inner.Substring(0, sep) : inner;
    }

    /// <summary>Closing tag for an open tag, in the same bracket style.</summary>
    public static string CloseTagFor(string openToken) {
        string name = ExtractTagName(openToken);
        return openToken[0] == '<' ? "</" + name + ">" : "[/" + name + "]";
    }

    /// <summary>
    /// Names (lower-case) of tags that are actually closed somewhere in the text. Only these are
    /// treated as paired; standalone tags such as [icon], [m:...], [img:...] or &lt;br/&gt; are never
    /// given an invented closing tag.
    /// </summary>
    public static Dictionary<string, bool> CollectClosedTagNames(string text) {
        Dictionary<string, bool> names = new Dictionary<string, bool>();
        if (string.IsNullOrEmpty(text)) return names;
        foreach (Match m in CloseTagRegex.Matches(text)) {
            string n = (m.Groups[1].Success ? m.Groups[1].Value : m.Groups[2].Value).Trim().ToLowerInvariant();
            names[n] = true;
        }
        return names;
    }

    private static void UpdateTagStack(string fragment, List<string> openTags, Dictionary<string, bool> pairedNames) {
        foreach (Match m in AnyTagRegex.Matches(fragment)) {
            string tok = m.Value;
            if (tok.StartsWith("[/") || tok.StartsWith("</")) {
                string closeName = tok.Substring(2, tok.Length - 3).Trim();
                for (int i = openTags.Count - 1; i >= 0; i--) {
                    if (string.Equals(ExtractTagName(openTags[i]), closeName, StringComparison.OrdinalIgnoreCase)) {
                        openTags.RemoveAt(i);
                        break;
                    }
                }
            } else if (!tok.EndsWith("/>") && !tok.EndsWith("/]")) {
                if (pairedNames.ContainsKey(ExtractTagName(tok).ToLowerInvariant())) openTags.Add(tok);
            }
        }
    }

    private static void AppendCloses(StringBuilder sb, List<string> openTags) {
        for (int t = openTags.Count - 1; t >= 0; t--) sb.Append(CloseTagFor(openTags[t]));
    }

    private static void AppendOpens(StringBuilder sb, List<string> openTags) {
        for (int t = 0; t < openTags.Count; t++) sb.Append(openTags[t]);
    }

    /// <summary>
    /// Visible width of logical text: markup removed, diacritics count 0, {placeholders} count
    /// PlaceholderWidth and printf specifiers count PrintfWidth (their estimated runtime width).
    /// </summary>
    public static int GetVisibleLength(string s) {
        if (string.IsNullOrEmpty(s)) return 0;
        string text = StripMarkupRegex.Replace(s, "");
        int len = 0;
        int last = 0;
        foreach (Match m in PlaceholderRegex.Matches(text)) {
            len += CountVisible(text, last, m.Index);
            len += m.Value[0] == '{' ? PlaceholderWidth : PrintfWidth;
            last = m.Index + m.Length;
        }
        len += CountVisible(text, last, text.Length);
        return len;
    }

    private static int CountVisible(string s, int from, int to) {
        int n = 0;
        for (int i = from; i < to; i++) if (!IsDiacritic(s[i])) n++;
        return n;
    }

    /// <summary>
    /// Wraps logical text to maxVisibleChars BEFORE reshaping/reversing. Every output line is
    /// tag-balanced: paired [tag]/&lt;tag&gt; spans are closed at each line end and reopened on the
    /// next line, for inserted breaks AND for '\n' already present in the text.
    /// Pass int.MaxValue to only balance tags across existing line breaks without wrapping.
    /// </summary>
    public static string SmartWrapWithTagPropagation(string text, int maxVisibleChars) {
        if (string.IsNullOrEmpty(text) || maxVisibleChars <= 0) return text;

        Dictionary<string, bool> pairedNames = CollectClosedTagNames(text);
        string[] paragraphs = text.Replace("\r\n", "\n").Split('\n');
        List<string> wrappedLines = new List<string>();
        List<string> openTags = new List<string>(); // exact open tags, e.g. "[s:.7]", carried across lines

        for (int p = 0; p < paragraphs.Length; p++) {
            string para = paragraphs[p];
            StringBuilder current = new StringBuilder();
            AppendOpens(current, openTags); // reopen tags still open from the previous line

            if (GetVisibleLength(para) <= maxVisibleChars) {
                current.Append(para);
                UpdateTagStack(para, openTags, pairedNames);
            } else {
                List<string> words = SplitWordsKeepingTags(para);
                bool hasContent = false;
                for (int w = 0; w < words.Count; w++) {
                    string word = words[w];
                    if (word.Length == 0 && !hasContent) continue;
                    int currVis = GetVisibleLength(current.ToString());
                    int wordVis = GetVisibleLength(word);

                    if (hasContent && currVis > 0 && currVis + 1 + wordVis > maxVisibleChars) {
                        AppendCloses(current, openTags);
                        wrappedLines.Add(current.ToString());
                        current.Length = 0;
                        AppendOpens(current, openTags);
                        hasContent = false;
                        if (word.Length == 0) continue;
                    }

                    if (hasContent) current.Append(' ');
                    current.Append(word);
                    hasContent = true;
                    UpdateTagStack(word, openTags, pairedNames);
                }
            }

            AppendCloses(current, openTags); // close at line end; reopened at the start of the next line
            wrappedLines.Add(current.ToString());
        }

        return string.Join("\n", wrappedLines.ToArray());
    }

    /// <summary>
    /// Full one-way visual pipeline: pin line-start control directive -> SmartWrap (tag-balanced) ->
    /// Reshape & BiDi per line -> re-attach directive at index 0. maxVisibleChars &lt;= 0 disables wrapping
    /// but still balances tags across existing line breaks.
    /// </summary>
    public static string BuildVisualText(string logicalText, int maxVisibleChars, string lineStartDirectivePattern, bool stripDiacritics) {
        if (string.IsNullOrEmpty(logicalText)) return logicalText;

        string prefix = "";
        string body = logicalText;
        if (!string.IsNullOrEmpty(lineStartDirectivePattern)) {
            Match m = Regex.Match(body, lineStartDirectivePattern);
            if (m.Success && m.Index == 0) {
                prefix = m.Value;
                body = body.Substring(m.Length);
            }
        }

        string wrapped = SmartWrapWithTagPropagation(body, maxVisibleChars > 0 ? maxVisibleChars : int.MaxValue);
        string[] lines = wrapped.Split('\n');
        for (int i = 0; i < lines.Length; i++) {
            lines[i] = ProcessLine(lines[i], stripDiacritics);
        }

        return prefix + string.Join("\n", lines);
    }

    // ---------------------------------------------------------------- CSV (RFC 4180)

    /// <summary>RFC 4180 state-machine parser (multi-line quoted fields, escaped ""). A leading BOM is ignored.</summary>
    public static List<List<string>> ReadCsv(string text) {
        List<List<string>> rows = new List<List<string>>();
        List<string> row = new List<string>();
        StringBuilder field = new StringBuilder();
        bool inQuotes = false;
        int start = (text.Length > 0 && text[0] == '\uFEFF') ? 1 : 0;

        for (int i = start; i < text.Length; i++) {
            char c = text[i];
            if (inQuotes) {
                if (c == '"') {
                    if (i + 1 < text.Length && text[i + 1] == '"') {
                        field.Append('"');
                        i++;
                    } else {
                        inQuotes = false;
                    }
                } else {
                    field.Append(c);
                }
            } else {
                if (c == '"') {
                    inQuotes = true;
                } else if (c == ',') {
                    row.Add(field.ToString());
                    field.Length = 0;
                } else if (c == '\r' || c == '\n') {
                    if (c == '\r' && i + 1 < text.Length && text[i + 1] == '\n') i++;
                    row.Add(field.ToString());
                    field.Length = 0;
                    rows.Add(row);
                    row = new List<string>();
                } else {
                    field.Append(c);
                }
            }
        }

        if (field.Length > 0 || row.Count > 0) {
            row.Add(field.ToString());
            rows.Add(row);
        }
        return rows;
    }

    /// <summary>Row terminator used by the pristine file ("\r\n" or "\n"), so output can match it.</summary>
    public static string DetectLineEnding(string text) {
        return text.Contains("\r\n") ? "\r\n" : "\n";
    }

    /// <summary>Writes UTF-8 without BOM. Pass the pristine file's line ending (see DetectLineEnding).</summary>
    public static void WriteCsvUtf8NoBom(string path, List<List<string>> rows, string lineEnding = "\n", bool trailingNewline = true) {
        using (StreamWriter sw = new StreamWriter(path, false, new UTF8Encoding(false))) {
            for (int r = 0; r < rows.Count; r++) {
                List<string> row = rows[r];
                for (int c = 0; c < row.Count; c++) {
                    if (c > 0) sw.Write(',');
                    string val = row[c] ?? "";
                    if (val.IndexOfAny(new char[] { ',', '"', '\r', '\n' }) >= 0) {
                        sw.Write('"');
                        sw.Write(val.Replace("\"", "\"\""));
                        sw.Write('"');
                    } else {
                        sw.Write(val);
                    }
                }
                if (r < rows.Count - 1 || trailingNewline) sw.Write(lineEnding);
            }
        }
    }

    // ---------------------------------------------------------------- self-test

    private static int passed = 0;

    private static void Assert(bool cond, string name) {
        if (!cond) throw new Exception("TEST FAILED: " + name);
        passed++;
        Console.WriteLine("[PASS] " + name);
    }

    private static bool LinesTagBalanced(string text) {
        foreach (string line in text.Split('\n')) {
            int opens = 0, closes = 0;
            foreach (Match m in AnyTagRegex.Matches(line)) {
                if (m.Value.StartsWith("[/") || m.Value.StartsWith("</")) closes++; else opens++;
            }
            if (opens != closes) return false;
        }
        return true;
    }

    private static void RunSelfTests() {
        // Shaping
        string shay = Reshape("شيء", true);
        Assert(shay.Length == 3 && shay[1] == '\uFEF2' && shay[2] == '\uFE80', "Hamza non-connecting join (شيء)");

        string tahassun = Reshape("تحص\u0651ن", true);
        Assert(tahassun.Length == 4 && tahassun[2] == '\uFEBC' && tahassun[3] == '\uFEE6', "Diacritic stripped without broken joins (تحص\u0651ن)");

        Assert(Reshape("سلام", true) == "\uFEB3\uFEFC\uFEE1", "Lam-Alef final form after a connecting letter (سلام)");
        Assert(Reshape("لأ", true) == "\uFEF7" && Reshape("لإ", true) == "\uFEF9" && Reshape("لآ", true) == "\uFEF5", "All Lam-Alef variants (لأ لإ لآ)");
        Assert(Reshape("ل\u064Eا", false) == "\uFEFB\u064E", "Diacritic kept on Lam-Alef when not stripping (ل\u064Eا)");
        Assert(Reshape("بـب", true) == "\uFE91ـ\uFE90", "Tatweel stays dual-connecting (بـب)");
        Assert(Reshape("بٱل", true) == "\uFE91\uFB51\uFEDD", "Alef Wasla shaped (بٱل)");
        Assert(Reshape("گل", true) == "\uFB94\uFEDE", "Gaf shaped (گل)");

        // Guards & invisible characters
        bool caughtDouble = false;
        try { Reshape(shay, true); } catch (InvalidOperationException) { caughtDouble = true; }
        Assert(caughtDouble, "Double-reshape guard triggers on FE70-FEFC");
        bool caughtA = false;
        try { Reshape("\uFB51", true); } catch (InvalidOperationException) { caughtA = true; }
        Assert(caughtA, "Double-reshape guard triggers on Presentation Forms-A");
        string bomLine = ProcessLine("\uFEFFمرحبا", true);
        Assert(bomLine.IndexOf('\uFEFF') < 0 && bomLine.Length == 5, "In-string BOM is stripped, not mistaken for a shaped glyph");

        // BiDi
        Assert(ProcessLine("Butch! Press A.", true) == "Butch! Press A.", "Pure-LTR bypass");
        string stats = ProcessLine("ضرر 2-5 وصحة 3/10 بنسبة +25%", true);
        Assert(stats.Contains("2-5") && stats.Contains("3/10") && stats.Contains("+25%") && stats.StartsWith("+25%"), "Atomic ranges/ratios/percents in RTL order");
        Assert(ProcessLine("العدد ١٢٣", true).StartsWith("١٢٣"), "Arabic-Indic digits not reversed");
        Assert(ProcessLine("زيادة HP +25%", true).StartsWith("HP +25%"), "Embedded LTR run keeps order (HP +25%)");
        Assert(ProcessLine("نص: Deal {amount} damage", true).StartsWith("Deal {amount} damage"), "Embedded LTR run with placeholder keeps order");
        string ab = ProcessLine("أعطى {A} {B}", true);
        Assert(ab.IndexOf("{B}") < ab.IndexOf("{A}"), "Placeholders between Arabic words keep RTL order");
        Assert(ProcessLine("الصحة HP (100)", true).StartsWith("HP (100) "), "Brackets opened inside an LTR run stay with it (HP (100))");
        Assert(ProcessLine("الصحة HP (100) كاملة", true).Contains(" HP (100) "), "Bracket closer split from following space");
        Assert(ProcessLine("تلقيت 50 XP", true).StartsWith("XP 50 "), "Number after Arabic follows UBA W2 (visual XP 50, read RTL as 50 XP)");
        Assert(ProcessLine("الصحة HP < 50", true).StartsWith("HP < 50"), "Stray '<' is plain text, not a tag");
        string bold = ProcessLine("[b]كلمة[/b] عادية", true);
        Assert(bold.EndsWith("[/b]") && bold.Contains("[b]") && bold.IndexOf("[b]") < bold.IndexOf("[/b]"), "Tag pair swapped so it opens on the left");

        // Wrapping & tags
        string dialogue = BuildVisualText("[m:whispering][s:.7]هاجم من الخلف لإلحاق ضرر أكبر[/s]", 17, @"^\[m:[^\]]+\]\s*", true);
        string[] lines = dialogue.Split('\n');
        Assert(dialogue.StartsWith("[m:whispering]"), "Line-start control directive pinned at Index 0");
        Assert(lines.Length >= 2 && lines[0].Contains("[s:.7]") && lines[0].Contains("[/s]") && lines[1].Contains("[s:.7]") && lines[1].Contains("[/s]"), "SmartWrap with tag propagation");

        string across = SmartWrapWithTagPropagation("[s:.7]مرحبا\nعالم[/s]", 30);
        Assert(across == "[s:.7]مرحبا[/s]\n[s:.7]عالم[/s]", "Tag propagated across a pre-existing line break");

        string xml = SmartWrapWithTagPropagation("<color=red>هاجم من الخلف لإلحاق ضرر أكبر</color>", 12);
        bool xmlOk = LinesTagBalanced(xml);
        foreach (string l in xml.Split('\n')) xmlOk &= l.StartsWith("<color=red>") && l.EndsWith("</color>");
        Assert(xmlOk, "XML <color> tag propagated across wrapped lines");

        string icon = SmartWrapWithTagPropagation("[icon] هاجم من الخلف لإلحاق ضرر أكبر", 12);
        Assert(!icon.Contains("[/icon]") && icon.StartsWith("[icon] "), "Standalone tag gets no invented close and keeps its space");

        Assert(GetVisibleLength("{Catname}") == PlaceholderWidth && GetVisibleLength("[b]تحص\u0651ن[/b]") == 4 && GetVisibleLength("%d") == PrintfWidth, "Visible length: markup/diacritics ignored, placeholders estimated");
        Assert(GetVisibleLength("25% damage, 50% chance, 10%d") == 28, "Percent signs after digits are not printf specifiers");

        string sprite = SmartWrapWithTagPropagation("<sprite name=\"hp\"> هاجم من الخلف لإلحاق ضرر", 10);
        Assert(sprite.StartsWith("<sprite name=\"hp\"> ") && !sprite.Contains("<sprite\n"), "Tags with spaces (<sprite name=\"hp\">) are never split by wrapping");
        string lt = SmartWrapWithTagPropagation("HP < 50 يعني خطر شديد جدا\u064B", 12);
        Assert(lt.Replace("\n", " ") == "HP < 50 يعني خطر شديد جدا\u064B", "Stray '<' does not swallow the rest of the line when wrapping");

        string built = BuildVisualText("استعاد {Catname} مقدار {amount} من الصحة", 18, null, true);
        bool unshaped = false;
        foreach (char c in built) if (IsShapeableLetter(c)) unshaped = true;
        Assert(!unshaped && LinesTagBalanced(built), "Built output has zero unshaped letters");

        // CSV
        List<List<string>> rows = ReadCsv("KEY,en,ar\nK1,\"Line1\nLine2\",\"مرحبا \"\"عالم\"\"\"\n");
        Assert(rows.Count == 2 && rows[1].Count == 3 && rows[1][1] == "Line1\nLine2" && rows[1][2] == "مرحبا \"عالم\"", "RFC 4180 multi-line CSV parser");
        Assert(ReadCsv("\uFEFFKEY,en\nK1,a\n")[0][0] == "KEY", "CSV leading BOM ignored");

        string tmp = Path.GetTempFileName();
        try {
            WriteCsvUtf8NoBom(tmp, rows, DetectLineEnding("a,b\r\nc,d\r\n"));
            byte[] bytes = File.ReadAllBytes(tmp);
            string back = Encoding.UTF8.GetString(bytes);
            Assert(!(bytes.Length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) && back.EndsWith("\r\n") && ReadCsv(back).Count == 2, "CSV written UTF-8 without BOM, pristine CRLF preserved, round-trips");
        } finally {
            File.Delete(tmp);
        }
    }

    public static int Main(string[] args) {
        if (args.Length > 0 && args[0] == "--self-test") {
            try {
                RunSelfTests();
            } catch (Exception e) {
                Console.WriteLine(e.Message);
                Console.WriteLine("SELF-TEST FAILED after " + passed + " passing checks.");
                return 1;
            }
            Console.WriteLine("ALL " + passed + " SELF-TESTS PASSED (" + DateTime.UtcNow.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) + ")");
            return 0;
        }
        Console.WriteLine("Usage: ArabicReshaperRef.exe --self-test");
        return 0;
    }
}
