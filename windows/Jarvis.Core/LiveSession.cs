// One Gemini Live session over WebSocket. Reconnects with the resumption handle on goAway and drops.
// Events are raised on a background thread: the UI marshals them itself.
using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Jarvis;

public sealed record ToolCall(string Id, string Name, JsonObject Args)
{
    public string Arg(string k, string fallback = "") => Args[k] is JsonValue v && v.TryGetValue<string>(out var s) ? s : fallback;
    public bool Flag(string k) => Args[k] is JsonValue v && v.TryGetValue<bool>(out var b) && b;
}

public sealed class LiveSession
{
    const string Url = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent";

    public string Model = "models/" + AppInfo.LiveModelName;
    public Func<JsonObject> SetupExtra = () => new JsonObject();   // systemInstruction, tools and the rest
    public event Action? Ready;
    public event Action<byte[]>? Audio;
    public event Action<string>? OutText;
    public event Action<string>? InText;
    public event Action? TurnComplete;
    public event Action? Interrupted;
    public event Action<List<ToolCall>>? ToolCalls;
    public event Action<List<string>>? ToolCancel;
    public event Action<string>? Fail;

    readonly object gate = new();
    readonly SemaphoreSlim sendLock = new(1, 1);
    ClientWebSocket? ws;
    CancellationTokenSource? cts;
    string key = "";
    string? handle;
    volatile bool ready;
    volatile bool wanted;
    int retries;
    int generation;
    readonly List<byte[]> buffered = new();   // audio before the session is ready (up to ~8 s)

    public bool IsReady => ready;

    public void Start(string apiKey)
    {
        key = apiKey;
        wanted = true;
        retries = 0;
        handle = null;
        Open();
    }

    public void Stop()
    {
        wanted = false;
        ready = false;
        lock (gate) buffered.Clear();
        Close(WebSocketCloseStatus.NormalClosure);
    }

    void Close(WebSocketCloseStatus status)
    {
        ClientWebSocket? old;
        lock (gate) { old = ws; ws = null; cts?.Cancel(); cts = null; generation++; }
        if (old == null) return;
        _ = Task.Run(async () =>
        {
            try { using var t = new CancellationTokenSource(1000); await old.CloseOutputAsync(status, null, t.Token); } catch { }
            old.Dispose();
        });
    }

    void Open()
    {
        ready = false;
        var socket = new ClientWebSocket();
        var c = new CancellationTokenSource();
        int gen;
        lock (gate) { ws = socket; cts = c; gen = ++generation; }
        var setup = new JsonObject { ["model"] = Model };
        foreach (var (k, v) in SetupExtra()) setup[k] = v?.DeepClone();
        setup["sessionResumption"] = handle != null ? new JsonObject { ["handle"] = handle } : new JsonObject();
        Log.Write($"live: connect {Model} resume={handle != null}");
        _ = Task.Run(async () =>
        {
            try
            {
                await socket.ConnectAsync(new Uri(Url + "?key=" + Uri.EscapeDataString(key)), c.Token);
                await SendRaw(socket, new JsonObject { ["setup"] = setup }.ToJsonString(), c.Token);
                await ReceiveLoop(socket, gen, c.Token);
            }
            catch (OperationCanceledException) { }
            catch (Exception e)
            {
                if (gen != generation) return;
                var reason = socket.CloseStatusDescription ?? "";
                Log.Write($"live: closed code={(int?)socket.CloseStatus} {reason} {e.Message}");
                Closed(reason, e.Message);
            }
        });
    }

    void Closed(string reason, string error)
    {
        if (!ready && reason.Length > 0 && retries == 0 && handle == null)
        {
            wanted = false;
            Fail?.Invoke(Text.L("Gemini отклонил подключение: ", "Gemini қосылымнан бас тартты: ", "Gemini refused the connection: ") + reason);
        }
        else Reconnect(reason.Length > 0 ? reason : error);
    }

    void Reconnect(string why)
    {
        if (!wanted) return;
        retries++;
        if (retries > 4)
        {
            wanted = false;
            Fail?.Invoke(Text.L("Связь с Gemini потеряна: ", "Gemini-мен байланыс үзілді: ", "Lost connection to Gemini: ") + why);
            return;
        }
        Log.Write($"live: reconnect ({why}), try {retries}");
        Close(WebSocketCloseStatus.EndpointUnavailable);
        _ = Task.Delay(retries > 1 ? 1000 : 50).ContinueWith(_ => { if (wanted) Open(); });
    }

    async Task ReceiveLoop(ClientWebSocket socket, int gen, CancellationToken ct)
    {
        var buf = new byte[64 * 1024];
        var ms = new MemoryStream();
        while (!ct.IsCancellationRequested)
        {
            var r = await socket.ReceiveAsync(buf, ct);
            if (r.MessageType == WebSocketMessageType.Close)
            {
                if (gen != generation) return;
                var reason = socket.CloseStatusDescription ?? "";
                Log.Write($"live: closed code={(int?)socket.CloseStatus} {reason}");
                Closed(reason, "closed");
                return;
            }
            ms.Write(buf, 0, r.Count);
            if (!r.EndOfMessage) continue;
            if (ms.Length > 16 << 20) { ms.SetLength(0); continue; }
            JsonNode? obj = null;
            try { obj = JsonNode.Parse(ms.GetBuffer().AsSpan(0, (int)ms.Length)); } catch (JsonException) { }
            ms.SetLength(0);
            if (gen != generation) return;
            if (obj is JsonObject o) Handle(o);
        }
    }

    public void SendAudio(byte[] pcm)
    {
        if (!wanted) return;
        lock (gate)
        {
            if (!ready || ws == null)
            {
                buffered.Add(pcm);
                if (buffered.Count > 80) buffered.RemoveRange(0, buffered.Count - 80);
                return;
            }
        }
        SendRealtime(pcm);
    }

    void SendRealtime(byte[] pcm) =>
        Send(new JsonObject { ["realtimeInput"] = new JsonObject { ["audio"] = new JsonObject { ["data"] = Convert.ToBase64String(pcm), ["mimeType"] = "audio/pcm;rate=16000" } } });

    public void SendText(string text) => Send(new JsonObject { ["realtimeInput"] = new JsonObject { ["text"] = text } });

    // Local speech ended: the server can answer without waiting for more (silent audio is not streamed, it costs tokens).
    public void SendAudioStreamEnd() { if (ready) Send(new JsonObject { ["realtimeInput"] = new JsonObject { ["audioStreamEnd"] = true } }); }

    public void SendToolResponses(JsonArray list) => Send(new JsonObject { ["toolResponse"] = new JsonObject { ["functionResponses"] = list } });

    void Send(JsonObject obj)
    {
        ClientWebSocket? s; CancellationToken ct;
        lock (gate) { s = ws; ct = cts?.Token ?? CancellationToken.None; }
        if (s == null) return;
        var text = obj.ToJsonString();
        _ = Task.Run(async () =>
        {
            try { await SendRaw(s, text, ct); }
            catch (Exception e) when (e is not OperationCanceledException) { Log.Write("live: send error " + e.Message); }
            catch (OperationCanceledException) { }
        });
    }

    async Task SendRaw(ClientWebSocket s, string text, CancellationToken ct)
    {
        await sendLock.WaitAsync(ct);
        try { if (s.State == WebSocketState.Open) await s.SendAsync(Encoding.UTF8.GetBytes(text), WebSocketMessageType.Text, true, ct); }
        finally { sendLock.Release(); }
    }

    void Handle(JsonObject m)
    {
        if (m.ContainsKey("setupComplete"))
        {
            List<byte[]> pending;
            lock (gate) { ready = true; pending = new(buffered); buffered.Clear(); }
            retries = 0;
            Log.Write("live: ready");
            foreach (var p in pending) SendRealtime(p);
            Ready?.Invoke();
        }
        if (m["serverContent"] is JsonObject sc)
        {
            if (sc["modelTurn"]?["parts"] is JsonArray parts)
                foreach (var p in parts)
                    if (p?["inlineData"]?["data"]?.GetValue<string>() is { } b)
                    {
                        byte[]? d = null;
                        try { d = Convert.FromBase64String(b); } catch (FormatException) { }
                        if (d != null) Audio?.Invoke(d);
                    }
            if (sc["outputTranscription"]?["text"]?.GetValue<string>() is { Length: > 0 } ot) OutText?.Invoke(ot);
            if (sc["inputTranscription"]?["text"]?.GetValue<string>() is { Length: > 0 } it) InText?.Invoke(it);
            if (sc["interrupted"] is JsonValue iv && iv.TryGetValue<bool>(out var ib) && ib) Interrupted?.Invoke();
            if (sc["turnComplete"] is JsonValue tv && tv.TryGetValue<bool>(out var tb) && tb) TurnComplete?.Invoke();
        }
        if (m["toolCall"]?["functionCalls"] is JsonArray fcs)
        {
            var calls = new List<ToolCall>();
            foreach (var f in fcs)
            {
                if (f?["name"]?.GetValue<string>() is not { } name) continue;
                var args = f["args"] as JsonObject ?? new JsonObject();
                calls.Add(new ToolCall(f["id"]?.GetValue<string>() ?? "", name, (JsonObject)args.DeepClone()));
            }
            ToolCalls?.Invoke(calls);
        }
        if (m["toolCallCancellation"]?["ids"] is JsonArray ids)
            ToolCancel?.Invoke(ids.Select(x => x?.GetValue<string>() ?? "").ToList());
        if (m["sessionResumptionUpdate"] is JsonObject u && u["resumable"] is JsonValue rv && rv.TryGetValue<bool>(out var rb) && rb
            && u["newHandle"]?.GetValue<string>() is { Length: > 0 } h)
            handle = h;
        if (m["goAway"] is JsonObject g)
        {
            Log.Write($"live: goAway {g["timeLeft"]}");
            Reconnect("goAway");
        }
    }
}
