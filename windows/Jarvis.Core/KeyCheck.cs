// Checks a Gemini API key with real, nearly free requests and explains the error in plain words.
using System.Net;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using static Jarvis.Text;

namespace Jarvis;

public enum KeyKind { Ok, Invalid, NoAccess, Quota, Region, Network, Server }

public readonly record struct KeyStatus(KeyKind Kind, string Detail = "")
{
    public bool IsOK => Kind == KeyKind.Ok;

    public string Message
    {
        get
        {
            string extra = Detail.Length == 0 ? "" : $"\n({(Detail.Length > 140 ? Detail[..140] : Detail)})";
            return Kind switch
            {
                KeyKind.Ok => L("Ключ работает ✓", "Кілт жұмыс істейді ✓", "The key works ✓"),
                KeyKind.Invalid => L("Неверный ключ. Скопируйте его заново в Google AI Studio целиком (начинается с «AIza»).",
                    "Кілт қате. Google AI Studio-дан қайта толық көшіріңіз («AIza» деп басталады).",
                    "Invalid key. Copy it again from Google AI Studio in full (it starts with “AIza”)."),
                KeyKind.NoAccess => L("Нет доступа: для этого ключа не включён Gemini API или модель недоступна. Создайте ключ в Google AI Studio заново.",
                    "Рұқсат жоқ: бұл кілтке Gemini API қосылмаған немесе модель қолжетімсіз. Google AI Studio-да жаңа кілт жасаңыз.",
                    "No access: Gemini API is not enabled for this key or the model is unavailable. Create a new key in Google AI Studio.") + extra,
                KeyKind.Quota => L("Закончилась квота или деньги на счёте Google. Подождите (бесплатный лимит обновляется) или пополните баланс в AI Studio.",
                    "Квота немесе Google шотындағы ақша бітті. Күтіңіз (тегін лимит жаңарады) немесе AI Studio-да балансты толтырыңыз.",
                    "Quota or Google billing balance is used up. Wait (the free limit resets) or add billing in AI Studio."),
                KeyKind.Region => L("Gemini API недоступен в вашей стране или регионе.",
                    "Gemini API сіздің еліңізде немесе аймағыңызда қолжетімсіз.",
                    "Gemini API is not available in your country or region."),
                KeyKind.Network => L("Нет сети или Google не отвечает. Проверьте интернет и попробуйте снова.",
                    "Желі жоқ немесе Google жауап бермейді. Интернетті тексеріп, қайталаңыз.",
                    "No network or Google is not responding. Check the internet and try again."),
                _ => L("Gemini временно не отвечает, попробуйте через минуту.",
                    "Gemini уақытша жауап бермейді, бір минуттан соң қайталаңыз.",
                    "Gemini is temporarily unavailable, try again in a minute.") + extra,
            };
        }
    }

    public override string ToString() => Detail.Length == 0 ? Kind.ToString() : $"{Kind}({Detail})";
}

public static class KeyCheck
{
    // Pure: what an HTTP answer or a transport error means for the user.
    public static KeyStatus Classify(int status, string? body, Exception? error)
    {
        if (error != null) return new(KeyKind.Network);
        if (status >= 200 && status < 300) return new(KeyKind.Ok);
        string message = "", reason = "", st = "";
        try
        {
            if (!string.IsNullOrEmpty(body))
            {
                using var doc = JsonDocument.Parse(body);
                if (doc.RootElement.TryGetProperty("error", out var err))
                {
                    if (err.TryGetProperty("message", out var m)) message = m.GetString() ?? "";
                    if (err.TryGetProperty("status", out var s)) st = s.GetString() ?? "";
                    if (err.TryGetProperty("details", out var ds) && ds.ValueKind == JsonValueKind.Array)
                        foreach (var d in ds.EnumerateArray())
                            if (d.TryGetProperty("reason", out var r)) reason = r.GetString() ?? "";
                }
            }
        }
        catch (JsonException) { }
        var ml = message.ToLowerInvariant();
        if (reason == "API_KEY_INVALID" || ml.Contains("api key not valid") || ml.Contains("api key expired") || ml.Contains("invalid api key"))
            return new(KeyKind.Invalid);
        if (ml.Contains("location is not supported") || ml.Contains("not available in your country") || (ml.Contains("region") && st == "FAILED_PRECONDITION"))
            return new(KeyKind.Region);
        if (status == 429 || status == 402 || st == "RESOURCE_EXHAUSTED" || ml.Contains("quota") || ml.Contains("billing")
            || ml.Contains("credit") || ml.Contains("prepay"))
            return new(KeyKind.Quota);
        if (status == 401 || status == 403 || status == 404 || st == "PERMISSION_DENIED" || reason == "SERVICE_DISABLED"
            || reason == "API_KEY_SERVICE_BLOCKED")
            return new(KeyKind.NoAccess, message);
        if (status == 400) return new(KeyKind.Invalid);
        return new(KeyKind.Server, message.Length == 0 ? $"HTTP {status}" : message);
    }

    const string Base = "https://generativelanguage.googleapis.com/v1beta/models/";

    // 1) model info for the voice model: free, checks key, API and model access;
    // 2) one-token answer from the executor model: checks quota and billing (costs a fraction of a cent).
    public static async Task<KeyStatus> CheckAsync(string key, CancellationToken ct = default)
    {
        var k = key.Trim();
        if (k.Length == 0 || k.Contains(' ')) return new(KeyKind.Invalid);
        using var http = new HttpClient();
        var s1 = await Send(http, new HttpRequestMessage(HttpMethod.Get, Base + AppInfo.LiveModelName), k, 15, ct);
        if (!s1.IsOK) return s1;
        var body = JsonSerializer.Serialize(new
        {
            contents = new[] { new { parts = new[] { new { text = "Hi" } } } },
            generationConfig = new { maxOutputTokens = 1, thinkingConfig = new { thinkingLevel = "minimal" } },
        });
        var r2 = new HttpRequestMessage(HttpMethod.Post, Base + AppInfo.ExecutorModel + ":generateContent")
        {
            Content = new StringContent(body, Encoding.UTF8, "application/json"),
        };
        return await Send(http, r2, k, 20, ct);
    }

    static async Task<KeyStatus> Send(HttpClient http, HttpRequestMessage r, string key, int timeoutSec, CancellationToken ct)
    {
        r.Headers.Add("x-goog-api-key", key);
        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        cts.CancelAfter(TimeSpan.FromSeconds(timeoutSec));
        try
        {
            using var resp = await http.SendAsync(r, cts.Token);
            var text = await resp.Content.ReadAsStringAsync(cts.Token);
            var s = Classify((int)resp.StatusCode, text, null);
            if (s.Kind == KeyKind.Server) Log.Write("key check: " + (text.Length > 300 ? text[..300] : text));
            return s;
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or SocketException or IOException)
        {
            return Classify(0, null, e);
        }
    }

    // --self-test: classification of typical Gemini answers, without network.
    public static bool SelfTest(TextWriter o)
    {
        static string B(int code, string status, string msg, string reason = "")
        {
            var e = new Dictionary<string, object> { ["code"] = code, ["status"] = status, ["message"] = msg };
            if (reason.Length > 0) e["details"] = new[] { new Dictionary<string, string> { ["@type"] = "type.googleapis.com/google.rpc.ErrorInfo", ["reason"] = reason } };
            return JsonSerializer.Serialize(new { error = e });
        }
        var cases = new (string, KeyStatus, KeyStatus)[]
        {
            ("ok", Classify(200, "{}", null), new(KeyKind.Ok)),
            ("invalid", Classify(400, B(400, "INVALID_ARGUMENT", "API key not valid. Please pass a valid API key.", "API_KEY_INVALID"), null), new(KeyKind.Invalid)),
            ("disabled", Classify(403, B(403, "PERMISSION_DENIED", "Generative Language API has not been used in project 1 before or it is disabled.", "SERVICE_DISABLED"), null),
                new(KeyKind.NoAccess, "Generative Language API has not been used in project 1 before or it is disabled.")),
            ("quota", Classify(429, B(429, "RESOURCE_EXHAUSTED", "You exceeded your current quota, please check your plan and billing details."), null), new(KeyKind.Quota)),
            ("region", Classify(400, B(400, "FAILED_PRECONDITION", "User location is not supported for the API use."), null), new(KeyKind.Region)),
            ("offline", Classify(0, null, new HttpRequestException("No such host is known.")), new(KeyKind.Network)),
            ("timeout", Classify(0, null, new TaskCanceledException()), new(KeyKind.Network)),
            ("server", Classify(503, B(503, "UNAVAILABLE", "The model is overloaded."), null), new(KeyKind.Server, "The model is overloaded.")),
        };
        bool ok = true;
        foreach (var (name, got, want) in cases)
        {
            bool pass = got == want;
            ok &= pass;
            o.WriteLine($"{(pass ? "PASS" : "FAIL")} {name}: {got}");
        }
        return ok;
    }
}
