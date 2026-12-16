// Name matching for apps and chats (Kazakh, Russian, English). Same rules as the Mac app.
using System.Text;

namespace Jarvis;

public static class Names
{
    public static string Norm(string s)
    {
        var sb = new StringBuilder();
        foreach (var ch in s.ToLowerInvariant().Replace('ё', 'е'))
            if (char.IsLetterOrDigit(ch) || ch == ' ') sb.Append(ch);
        return sb.ToString().Trim();
    }

    // Similarity 0…1 (Levenshtein); the query is compared with the start of the name.
    public static double Similarity(string a, string b)
    {
        var x = Norm(a);
        var yFull = Norm(b);
        var y = yFull.Length > x.Length + 2 ? yFull[..Math.Max(x.Length + 2, 1)] : yFull;
        if (x.Length == 0 || y.Length == 0) return 0;
        var prev = new int[y.Length + 1];
        var cur = new int[y.Length + 1];
        for (int j = 0; j <= y.Length; j++) prev[j] = j;
        for (int i = 1; i <= x.Length; i++)
        {
            cur[0] = i;
            for (int j = 1; j <= y.Length; j++)
                cur[j] = Math.Min(Math.Min(prev[j] + 1, cur[j - 1] + 1), prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1));
            (prev, cur) = (cur, prev);
        }
        return 1 - (double)prev[y.Length] / Math.Max(x.Length, y.Length);
    }

    static readonly Dictionary<char, string> Kk = new()
    {
        ['қ'] = "к", ['ғ'] = "г", ['ө'] = "о", ['ү'] = "у", ['ұ'] = "у", ['ә'] = "а", ['і'] = "и", ['һ'] = "х", ['ң'] = "н", ['ё'] = "е",
    };
    static readonly Dictionary<char, string> Lat = new()
    {
        ['a'] = "а", ['b'] = "б", ['c'] = "к", ['d'] = "д", ['e'] = "е", ['f'] = "ф", ['g'] = "г", ['h'] = "х", ['i'] = "и", ['j'] = "ж",
        ['k'] = "к", ['l'] = "л", ['m'] = "м", ['n'] = "н", ['o'] = "о", ['p'] = "п", ['q'] = "к", ['r'] = "р", ['s'] = "с", ['t'] = "т",
        ['u'] = "у", ['v'] = "в", ['w'] = "в", ['x'] = "кс", ['y'] = "й", ['z'] = "з",
    };

    // Phonetic key: Kazakh letters → Russian, Latin → Cyrillic, no vowels or repeats. «айгүл» and «айгуль» → «гл».
    public static string Phonetic(string s)
    {
        var t = new StringBuilder();
        foreach (var ch in s.ToLowerInvariant())
        {
            if (Kk.TryGetValue(ch, out var r)) t.Append(r);
            else if (Lat.TryGetValue(ch, out var l)) t.Append(l);
            else if (char.IsLetter(ch)) t.Append(ch);
            else if (ch == ' ') t.Append(' ');
        }
        var u = t.ToString().Replace("дж", "ж");
        const string vowels = "аеиоуыэюяйьъ";
        var o = new StringBuilder();
        char last = ' ';
        foreach (var ch in u)
        {
            if (vowels.Contains(ch) || ch == last) continue;
            o.Append(ch); last = ch;
        }
        return o.ToString().Trim();
    }

    public static bool StartsWord(string name, string query)
    {
        var n = Norm(name); var q = Norm(query);
        return q.Length > 0 && (n.StartsWith(q) || n.Split(' ').Any(w => w.StartsWith(q)));
    }

    // What to type into the messenger search: as heard, or corrected by known chat names (ru/kk phonetics).
    public static string SearchTerm(string query, IReadOnlyCollection<string> known)
    {
        if (known.Any(n => Norm(n).StartsWith(Norm(query)))) return query;
        var k = Phonetic(query);
        var byKey = known.Where(n => k.Length > 0 && (Phonetic(n).StartsWith(k) || n.Split(' ').Any(w => Phonetic(w) == k))).ToList();
        var bySim = known.Select(n => (n, s: Similarity(query, n))).Where(p => p.s >= 0.6).OrderByDescending(p => p.s).Select(p => p.n).ToList();
        var fix = byKey.FirstOrDefault() ?? bySim.FirstOrDefault();
        if (fix == null) return query;
        var first = fix.Split(' ')[0];
        return byKey.Count > 1 || bySim.Count > 1 ? first : fix;
    }

    public enum PickKind { Open, Ambiguous, None }

    // Which found chat to open: the exact name, the only one, or ask the user.
    public static (PickKind Kind, int Index, List<string> Options) Pick(string query, IList<string> found)
    {
        var names = found.Distinct().ToList();
        if (names.Count == 0) return (PickKind.None, -1, names);
        int exact = found.ToList().FindIndex(f => Norm(f) == Norm(query));
        if (exact >= 0) return (PickKind.Open, exact, names);
        if (names.Count == 1) return (PickKind.Open, 0, names);
        return (PickKind.Ambiguous, -1, names.Take(6).ToList());
    }

    public static bool SelfTest(TextWriter w)
    {
        bool ok = true;
        void Check(string name, bool pass) { ok &= pass; w.WriteLine($"{(pass ? "PASS" : "FAIL")} {name}"); }
        Check("phonetic айгүл = айгуль", Phonetic("айгүл") == "гл" && Phonetic("айгуль") == "гл");
        Check("phonetic latin Aigul", Phonetic("Aigul") == "гл");
        Check("similarity", Similarity("Асхат", "Асхат Работа") > 0.7 && Similarity("Асхат", "Марат") < 0.6);
        var known = new[] { "Айгуль Работа", "Мама", "Асхат" };
        Check("search term by phonetics", SearchTerm("айгүл", known) == "Айгуль Работа");
        Check("pick exact", Pick("мама", new[] { "Мама", "Мама 2" }).Kind == PickKind.Open);
        Check("pick ambiguous", Pick("айгуль", new[] { "Айгуль Работа", "Айгуль Сестра" }).Kind == PickKind.Ambiguous);
        Check("pick none", Pick("x", Array.Empty<string>()).Kind == PickKind.None);
        return ok;
    }
}
