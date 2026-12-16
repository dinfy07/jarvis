// Checks of Jarvis.Core that run on any OS (CI and Mac): self-test, orb snapshots, key check and a real Live session.
// The key is read from stdin only, never printed or stored.
using System.Diagnostics;
using System.Text.Json.Nodes;
using Jarvis;

Log.Console = args.Contains("-v");
Settings.UseMemory();
var cmd = args.FirstOrDefault() ?? "selftest";
switch (cmd)
{
    case "selftest":
    {
        bool ok = KeyCheck.SelfTest(Console.Out) & SpeechGate.SelfTest(Console.Out) & Names.SelfTest(Console.Out);
        var tools = SessionSetup.ToolDeclarations();
        bool toolsOk = tools.Count == 8 && tools.All(t => t?["name"] != null);
        Console.WriteLine($"{(toolsOk ? "PASS" : "FAIL")} tools: {tools.Count}");
        var setup = SessionSetup.Build();
        var prompt = setup["systemInstruction"]!["parts"]![0]!["text"]!.GetValue<string>();
        bool setupOk = prompt.StartsWith("You are Jarvis") && setup["realtimeInputConfig"] != null;
        Console.WriteLine($"{(setupOk ? "PASS" : "FAIL")} setup: model {AppInfo.LiveModelName}, executor {AppInfo.ExecutorModel}, prompt {prompt.Length} chars");
        var orb = new Orb();
        bool geoOk = orb.G.Base.Count == 620 + 400 * 2 + 90 + 10 && orb.G.Edges.Count > 2000;
        Console.WriteLine($"{(geoOk ? "PASS" : "FAIL")} orb geometry: {orb.G.Base.Count} nodes, {orb.G.Edges.Count} edges");
        float n = Noise.Simplex(new(0.3f, 0.7f, 1.1f));
        bool noiseOk = n > -1.01f && n < 1.01f && n != 0;
        Console.WriteLine($"{(noiseOk ? "PASS" : "FAIL")} noise: {n:F4}");
        foreach (var l in Enum.GetValues<Lang>())
        {
            Langs.Override = l;
            Console.WriteLine($"  {l}: {Look.For(Mode.Listen).Title} | {new KeyStatus(KeyKind.Quota).Message[..30]}…");
        }
        Langs.Override = null;
        ok = ok && toolsOk && setupOk && geoOk && noiseOk;
        Console.WriteLine(ok ? "ALL PASS" : "SOME FAILED");
        return ok ? 0 : 1;
    }
    case "snap":
    {
        var dir = args.Length > 1 ? args[1] : "snaps";
        Directory.CreateDirectory(dir);
        foreach (var m in Enum.GetValues<Mode>())
        {
            var orb = new Orb { TargetRadiusPt = m == Mode.Idle ? 15 : 46, TargetCenterTopPt = m == Mode.Idle ? 20 : 60 };
            orb.SetMode(m);
            orb.Settle();
            var path = Path.Combine(dir, $"orb-{m.ToString().ToLowerInvariant()}.png");
            orb.SavePng(path);
            Console.WriteLine(path);
        }
        var perf = new Orb();
        perf.SetMode(Mode.Speak);
        var sw = Stopwatch.StartNew();
        using (var surface = SkiaSharp.SKSurface.Create(new SkiaSharp.SKImageInfo(760, 400)))
            for (int i = 0; i < 120; i++) { perf.Step(1 / 60f); perf.Render(surface.Canvas, 760, 400, 2); surface.Canvas.Flush(); }
        Console.WriteLine($"render: {sw.Elapsed.TotalMilliseconds / 120:F1} ms/frame at 760×400");
        return 0;
    }
    case "check-key":
    {
        var key = Console.In.ReadToEnd();
        var r = await KeyCheck.CheckAsync(key);
        Console.WriteLine($"key check: {r}\n{r.Message}");
        return r.IsOK ? 0 : 2;
    }
    case "live":
    {
        // Real Gemini Live session: a typed command must come back as a tool call.
        var key = Console.In.ReadToEnd().Trim();
        var command = args.Length > 1 ? args[1] : "открой Калькулятор";
        var live = new LiveSession { SetupExtra = SessionSetup.Build };
        var done = new TaskCompletionSource<string>();
        var sw = Stopwatch.StartNew();
        live.Ready += () => { Console.WriteLine($"ready in {sw.ElapsedMilliseconds} ms"); sw.Restart(); live.SendText(command); };
        live.ToolCalls += calls =>
        {
            foreach (var c in calls) Console.WriteLine($"tool: {c.Name} {c.Args.ToJsonString()} after {sw.ElapsedMilliseconds} ms");
            live.SendToolResponses(new JsonArray(calls.Select(c => (JsonNode)new JsonObject
            {
                ["id"] = c.Id, ["name"] = c.Name, ["response"] = new JsonObject { ["result"] = "ok" },
            }).ToArray()));
            done.TrySetResult(calls[0].Name);
        };
        live.OutText += t => Console.Write(t);
        live.Fail += why => done.TrySetResult("fail: " + why);
        live.Start(key);
        var finished = await Task.WhenAny(done.Task, Task.Delay(30000));
        var result = finished == done.Task ? done.Task.Result : "timeout";
        live.Stop();
        Console.WriteLine($"\nresult: {result}");
        return result.StartsWith("fail") || result == "timeout" ? 1 : 0;
    }
    default:
        Console.Error.WriteLine("usage: selftest | snap DIR | check-key < key | live [command] < key");
        return 64;
}
