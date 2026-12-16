// Jarvis: names, models, settings and UI language (Kazakh, Russian, English). Same values as the Mac app (shared/).
using System.Globalization;
using System.Reflection;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Jarvis;

public static class Shared
{
    static string Res(string name)
    {
        using var s = typeof(Shared).Assembly.GetManifestResourceStream(name)
            ?? throw new InvalidOperationException("missing resource " + name);
        using var r = new StreamReader(s);
        return r.ReadToEnd();
    }

    public static readonly string Prompt = Res("shared.prompt.txt").Trim();
    public static readonly string ToolsJson = Res("shared.tools.json");
    public static readonly JsonObject Config = JsonNode.Parse(Res("shared.config.json"))!.AsObject();

    public static double Num(string path, double fallback)
    {
        JsonNode? n = Config;
        foreach (var p in path.Split('.')) n = n?[p];
        return n is JsonValue v && v.TryGetValue<double>(out var d) ? d : fallback;
    }

    public static string Str(string key, string fallback) =>
        Config[key] is JsonValue v && v.TryGetValue<string>(out var s) ? s : fallback;
}

public static class AppInfo
{
    public const string Name = "Jarvis";
    public const string CredentialTarget = "jarvis.gemini-api-key";
    public static string Version =>
        typeof(AppInfo).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion?.Split('+')[0] ?? "1.0.0";

    public static readonly string LiveModel = Shared.Str("liveModel", "gemini-4-live");
    public static readonly string CheapExecutor = Shared.Str("cheapExecutor", "gemini-3.5-flash-lite");
    public static readonly string SmartExecutor = Shared.Str("smartExecutor", "gemini-3.8-flash");
    public static readonly string KeyPage = Shared.Str("keyPage", "https://aistudio.google.com/apikey");
    public static readonly string Repo = Shared.Str("repo", "https://github.com/dinfy07/jarvis");

    // %APPDATA%\Jarvis: settings, profile, memory. %LOCALAPPDATA%\Jarvis: log.
    public static string DataDir => Dir(Environment.SpecialFolder.ApplicationData);
    public static string LogDir => Dir(Environment.SpecialFolder.LocalApplicationData);
    static string Dir(Environment.SpecialFolder f)
    {
        var d = Path.Combine(Environment.GetFolderPath(f), Name);
        Directory.CreateDirectory(d);
        return d;
    }

    public static string LiveModelName
    {
        get
        {
            var m = Settings.Str("model") ?? LiveModel;
            return m.StartsWith("models/") ? m[7..] : m;
        }
    }

    public static string ExecutorModel =>
        Settings.Str("executorModel") is { Length: > 0 } m ? m : Settings.Bool("smartExecutor") ? SmartExecutor : CheapExecutor;
}

// settings.json in %APPDATA%\Jarvis. Plain JSON the user may edit (same keys as `defaults write` on the Mac).
public static class Settings
{
    static readonly object Lock = new();
    static JsonObject? cache;
    public static string FilePath => Path.Combine(AppInfo.DataDir, "settings.json");

    static JsonObject Data
    {
        get
        {
            if (cache != null) return cache;
            try { cache = JsonNode.Parse(File.ReadAllText(FilePath))?.AsObject(); } catch { }
            return cache ??= new JsonObject();
        }
    }

    public static string? Str(string k) { lock (Lock) return Data[k] is JsonValue v && v.TryGetValue<string>(out var s) ? s : null; }
    public static bool Bool(string k) { lock (Lock) return Data[k] is JsonValue v && v.TryGetValue<bool>(out var b) && b; }
    public static double? Num(string k) { lock (Lock) return Data[k] is JsonValue v && v.TryGetValue<double>(out var d) ? d : null; }

    public static void Set(string k, object? value)
    {
        lock (Lock)
        {
            if (value == null) Data.Remove(k); else Data[k] = JsonValue.Create(value);
            try { File.WriteAllText(FilePath, Data.ToJsonString(new JsonSerializerOptions { WriteIndented = true })); }
            catch (Exception e) { Log.Write("settings: " + e.Message); }
        }
    }

    // Tests only: settings in memory, nothing written.
    public static void UseMemory() { lock (Lock) cache = new JsonObject(); }
}

public enum Lang { kk, ru, en }

public static class Langs
{
    public static Lang? Override;
    public static Lang Current
    {
        get
        {
            if (Override is { } o) return o;
            if (Enum.TryParse<Lang>(Settings.Str("lang"), out var l)) return l;
            var c = CultureInfo.CurrentUICulture.TwoLetterISOLanguageName;
            return c == "kk" ? Lang.kk : c == "ru" ? Lang.ru : Lang.en;
        }
    }
    public static string Title(Lang l) => l switch { Lang.kk => "Қазақша", Lang.ru => "Русский", _ => "English" };
}

public static class Text
{
    public static string L(string ru, string kk, string en) => Langs.Current switch { Lang.ru => ru, Lang.kk => kk, _ => en };
}

// %LOCALAPPDATA%\Jarvis\jarvis.log. Never contains the key or audio.
public static class Log
{
    static readonly object Lock = new();
    static string? path;
    public static bool Console;
    static string PathNow
    {
        get
        {
            if (path != null) return path;
            path = System.IO.Path.Combine(AppInfo.LogDir, "jarvis.log");
            try { if (File.Exists(path) && new FileInfo(path).Length > 2_000_000) File.Delete(path); } catch { }
            return path;
        }
    }
    public static string FilePath => PathNow;

    public static void Write(string text)
    {
        var line = $"{DateTime.Now:yyyy-MM-ddTHH:mm:ss} {text}";
        lock (Lock)
        {
            if (Console) System.Console.Error.WriteLine(line);
            try { File.AppendAllText(PathNow, line + Environment.NewLine); } catch { }
        }
    }
}
