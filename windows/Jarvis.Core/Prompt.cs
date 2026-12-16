// Session setup for Gemini Live: shared prompt + profile + memory, shared tool schemas, cheap settings.
using System.Text.Json.Nodes;
using static Jarvis.Text;

namespace Jarvis;

public static class Store
{
    public static string ProfilePath => Path.Combine(AppInfo.DataDir, "profile.md");
    public static string MemoryPath => Path.Combine(AppInfo.DataDir, "memory.md");

    public static void EnsureProfile()
    {
        if (File.Exists(ProfilePath)) return;
        var seed = L(
            "# О вас — для Джарвиса\nДжарвис читает этот файл при каждом включении и передаёт в Gemini. Не пишите сюда пароли, ключи и номера карт.\n\n- Имя:\n- Языки: казахский, русский\n- Мессенджеры: WhatsApp и Telegram. Если мессенджер не назван — WhatsApp.\n",
            "# Сіз туралы — Джарвис үшін\nДжарвис бұл файлды әр қосылған сайын оқып, Gemini-ге жібереді. Мұнда құпиясөз, кілт, карта нөмірін жазбаңыз.\n\n- Аты-жөні:\n- Тілдер: қазақша, орысша\n- Мессенджерлер: WhatsApp және Telegram. Мессенджер аталмаса — WhatsApp.\n",
            "# About you, for Jarvis\nJarvis reads this file every time it turns on and sends it to Gemini. Never put passwords, keys or card numbers here.\n\n- Name:\n- Languages:\n- Messengers: WhatsApp and Telegram. If no messenger is named, WhatsApp.\n");
        try { File.WriteAllText(ProfilePath, seed); } catch (Exception e) { Log.Write("profile: " + e.Message); }
    }

    static string Read(string p) { try { return File.ReadAllText(p); } catch { return ""; } }

    public static bool Remember(string fact)
    {
        var clean = fact.Replace("\n", " ").Trim();
        if (clean.Length == 0 || clean.Length >= 300) return false;
        try { File.AppendAllText(MemoryPath, $"- {DateTime.Now:yyyy-MM-dd}: {clean}\n"); return true; }
        catch { return false; }
    }

    // Full prompt: rules + profile + memory (capped to keep tokens low).
    public static string SystemPrompt()
    {
        EnsureProfile();
        var s = Shared.Prompt;
        var profile = Read(ProfilePath).Trim();
        if (profile.Length > 0) s += "\n\nAbout the user:\n" + (profile.Length > 2000 ? profile[..2000] : profile);
        var memory = Read(MemoryPath).Trim();
        if (memory.Length > 0) s += "\n\nMemory (facts the user asked to remember):\n" + (memory.Length > 2000 ? memory[^2000..] : memory);
        s += "\n\nThe computer runs Windows.";
        return s;
    }
}

public static class SessionSetup
{
    public static JsonArray ToolDeclarations() => JsonNode.Parse(Shared.ToolsJson)!.AsArray();

    public static JsonObject Build()
    {
        var langs = new JsonArray();
        if (Shared.Config["transcriptionLanguages"] is JsonArray tl) foreach (var l in tl) langs.Add(l?.DeepClone());
        return new JsonObject
        {
            ["generationConfig"] = new JsonObject
            {
                ["responseModalities"] = new JsonArray("AUDIO"),
                ["speechConfig"] = new JsonObject { ["languageCode"] = Langs.Current == Lang.en ? "en-US" : "ru-RU" },
            },
            ["systemInstruction"] = new JsonObject { ["parts"] = new JsonArray(new JsonObject { ["text"] = Store.SystemPrompt() }) },
            ["tools"] = new JsonArray(new JsonObject { ["functionDeclarations"] = ToolDeclarations() }),
            ["inputAudioTranscription"] = new JsonObject { ["languageCodes"] = langs },
            ["realtimeInputConfig"] = new JsonObject
            {
                ["automaticActivityDetection"] = new JsonObject
                {
                    ["startOfSpeechSensitivity"] = "START_SENSITIVITY_HIGH",
                    ["endOfSpeechSensitivity"] = "END_SENSITIVITY_HIGH",
                    ["prefixPaddingMs"] = 200,
                    ["silenceDurationMs"] = (int)(Settings.Num("silenceMs") ?? Shared.Num("silenceDurationMs", 600)),
                },
            },
            ["outputAudioTranscription"] = new JsonObject(),
            ["contextWindowCompression"] = new JsonObject { ["slidingWindow"] = new JsonObject() },
        };
    }
}
