// Speech gate: only speech (plus a short lead-in and tail) is streamed to Gemini, because silence is billed too.
namespace Jarvis;

public sealed class SpeechGate
{
    float floor = 0.004f;            // background noise level, adapts slowly
    bool open;
    double lastLoud;
    readonly List<byte[]> preroll = new();
    readonly float minLevel = (float)Shared.Num("gate.minLevel", 0.006);
    readonly float floorFactor = (float)Shared.Num("gate.floorFactor", 2.5);
    readonly double tail = Shared.Num("gate.tailSec", 1.2);            // keep streaming this long after speech
    readonly int prerollChunks = (int)Shared.Num("gate.prerollChunks", 16);   // ≈0.5 s before the first loud chunk
    public bool StreamSilence;       // old behaviour, costs more

    public struct Out { public List<byte[]> Send; public bool Opened; public bool Ended; }

    public void Reset() { open = false; preroll.Clear(); lastLoud = 0; }

    public Out Feed(byte[] pcm, float rms, double now)
    {
        var o = new Out { Send = new List<byte[]>() };
        if (StreamSilence) { o.Send.Add(pcm); return o; }
        bool loud = rms > Math.Max(minLevel, floor * floorFactor);
        if (!loud && !open) floor = Math.Min(0.03f, floor * 0.98f + rms * 0.02f);
        if (loud)
        {
            lastLoud = now;
            if (!open)
            {
                open = true;
                o.Opened = true;
                o.Send.AddRange(preroll);
                preroll.Clear();
            }
            o.Send.Add(pcm);
        }
        else if (open)
        {
            o.Send.Add(pcm);
            if (now - lastLoud > tail) { open = false; o.Ended = true; }
        }
        else
        {
            preroll.Add(pcm);
            if (preroll.Count > prerollChunks) preroll.RemoveRange(0, preroll.Count - prerollChunks);
        }
        return o;
    }

    public static bool SelfTest(TextWriter w)
    {
        var g = new SpeechGate();
        var chunk = new byte[1066];
        double t = 0; int sent = 0, opened = 0, ended = 0;
        void Step(float rms, int n)
        {
            for (int i = 0; i < n; i++)
            {
                var o = g.Feed(chunk, rms, t);
                sent += o.Send.Count; opened += o.Opened ? 1 : 0; ended += o.Ended ? 1 : 0; t += 0.033;
            }
        }
        Step(0.002f, 300);              // 10 s of room noise: nothing is sent
        int silentSent = sent;
        Step(0.05f, 60);                // 2 s of speech
        Step(0.002f, 90);               // 3 s of silence: tail, then end
        bool ok = silentSent == 0 && opened == 1 && ended == 1 && sent > 60 && sent < 60 + 16 + 45;
        w.WriteLine($"{(ok ? "PASS" : "FAIL")} speech gate: silent {silentSent}, sent {sent}, opened {opened}, ended {ended}");
        return ok;
    }
}
