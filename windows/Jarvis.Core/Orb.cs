// Jarvis orb: geometry, signal simulation and drawing with SkiaSharp. Port of mac/Orb.swift + mac/Shaders.swift
// (same geometry, seeds and look; the GPU shaders became CPU projection + additive Skia drawing).
using System.Numerics;
using SkiaSharp;
using static Jarvis.Text;

namespace Jarvis;

public enum Mode { Idle = 0, Listen, Think, Speak, Send }

public readonly record struct Look(Vector3 Col, float Glow, float Spin, float Brain, float Shell, float Rate, float Amp, Vector3 Mix, string Title, string Sub)
{
    public static Look For(Mode m) => m switch
    {
        // Idle: a small pale white orb, almost still.
        Mode.Idle => new(new Vector3(225, 232, 245) / 255, 0.10f, 0.05f, 0.10f, 0.22f, 0.6f, 0, new(0.6f, 0.25f, 0.15f), "", ""),
        Mode.Listen => new(new Vector3(80, 220, 255) / 255, 0.85f, 0.22f, 0.55f, 0.78f, 8, 1, new(0.25f, 0.15f, 0.6f),
            L("Слушаю…", "Тыңдап тұрмын…", "Listening…"), ""),
        Mode.Think => new(new Vector3(160, 125, 255) / 255, 0.75f, 0.55f, 1.0f, 0.45f, 45, 0.12f, new(0.1f, 0.85f, 0.05f),
            L("Выполняю…", "Орындаудамын…", "Working…"), ""),
        Mode.Speak => new(new Vector3(110, 232, 205) / 255, 1.0f, 0.30f, 0.80f, 0.90f, 18, 1, new(0.45f, 0.25f, 0.3f),
            L("Вопрос", "Сұрақ", "Question"), ""),
        _ => new(new Vector3(255, 182, 72) / 255, 0.8f, 0.14f, 0.55f, 0.75f, 4, 0.35f, new(0.5f, 0.3f, 0.2f),
            L("Отправка", "Жіберу", "Sending"), L("Esc — отменить", "Esc — болдырмау", "Esc to cancel")),
    };
}

struct LCG
{
    ulong s;
    public LCG(ulong seed) { s = seed; }
    public float Next()
    {
        unchecked { s = s * 6364136223846793005UL + 1442695040888963407UL; }
        return (s >> 40) / (float)(1 << 24);
    }
}

public sealed class OrbGeometry
{
    public readonly List<Vector4> Base = new();   // x, y, z, kind (0 shell, 1 brain)
    public readonly List<Vector2> Meta = new();   // phase, big node
    public readonly List<(int A, int B, int Type)> Edges = new();   // type 0 shell, 1 brain, 2 axon
    public readonly List<int>[] Adj;
    public readonly List<int>[] ByType = { new(), new(), new() };
    readonly HashSet<ulong> seen = new();
    LCG r = new(20261216);

    public OrbGeometry(int shellN = 620, int hemisphere = 400)
    {
        float ga = MathF.PI * (3 - MathF.Sqrt(5));
        for (int i = 0; i < shellN; i++)
        {
            float y = 1 - 2 * (i + 0.5f) / shellN;
            float rr = MathF.Sqrt(MathF.Max(0, 1 - y * y));
            float t = ga * i;
            Base.Add(new(MathF.Cos(t) * rr, y, MathF.Sin(t) * rr, 0));
            Meta.Add(new(r.Next() * 6.283f, r.Next() < 0.1f ? 1 : 0));
        }
        int brainStart = Base.Count;
        Ellipsoid(new(-0.115f, 0.03f, 0), new(0.2f, 0.25f, 0.37f), hemisphere, -1);   // left hemisphere
        Ellipsoid(new(0.115f, 0.03f, 0), new(0.2f, 0.25f, 0.37f), hemisphere, 1);     // right
        Ellipsoid(new(0, -0.19f, -0.26f), new(0.17f, 0.085f, 0.11f), 90, 0);          // cerebellum
        for (int i = 0; i < 10; i++)                                                   // brain stem
        {
            Base.Add(new(0, -0.17f - i * 0.024f, -0.12f + i * 0.007f, 1));
            Meta.Add(new(r.Next() * 6.283f, i == 9 ? 1 : 0));
        }
        Knn(0, shellN, 4, 0, 0);
        Knn(brainStart, Base.Count, 3, 0.1f, 1);
        for (int k = 0; k < 40; k++)   // axons: brain to shell
        {
            int n = Base.Count - brainStart;
            int b = brainStart + (int)(r.Next() * n) % n;
            var p = Vector3.Normalize(new Vector3(Base[b].X, Base[b].Y, Base[b].Z));
            int best = 0; float bd = float.MaxValue;
            for (int s = 0; s < shellN; s++)
            {
                float d = Vector3.DistanceSquared(new Vector3(Base[s].X, Base[s].Y, Base[s].Z), p);
                if (d < bd) { bd = d; best = s; }
            }
            Link(b, best, 2);
        }
        Adj = new List<int>[Base.Count];
        for (int i = 0; i < Adj.Length; i++) Adj[i] = new();
        for (int i = 0; i < Edges.Count; i++)
        {
            var e = Edges[i];
            Adj[e.A].Add(i); Adj[e.B].Add(i);
            ByType[e.Type].Add(i);
        }
    }

    void Ellipsoid(Vector3 c, Vector3 ax, int n, float side)
    {
        for (int i = 0; i < n; i++)
        {
            float u = r.Next() * 2 - 1, t = r.Next() * 6.283f, rr = MathF.Sqrt(MathF.Max(0, 1 - u * u));
            float dx = rr * MathF.Cos(t), dy = u;
            float dz = rr * MathF.Sin(t);
            float wr = 1, shrink = 1;
            if (side != 0)
            {
                if (dx * side < 0) dx *= 0.28f;   // flat inner wall
                if (dy < 0) dy *= 0.72f;           // flattened base
                // sulci and gyri
                wr = 1 + 0.06f * MathF.Sin(9 * MathF.Atan2(dz, dy) + side * 2) * MathF.Sin(11 * dx + 6 * dy) + 0.03f * MathF.Sin(23 * dz + 17 * dy);
                if (dz > 0) shrink = 1 - 0.12f * dz;
            }
            else wr = 1 + 0.05f * MathF.Sin(34 * dy);   // cerebellum folds
            Base.Add(new(c.X + dx * ax.X * wr, c.Y + dy * ax.Y * wr * shrink, c.Z + dz * ax.Z * wr, 1));
            Meta.Add(new(r.Next() * 6.283f, r.Next() < 0.08f ? 1 : 0));
        }
    }

    void Link(int a, int b, int type)
    {
        if (a == b) return;
        ulong k = (ulong)Math.Min(a, b) << 32 | (uint)Math.Max(a, b);
        if (!seen.Add(k)) return;
        Edges.Add((a, b, type));
    }

    void Knn(int from, int to, int k, float maxD, int type)
    {
        var best = new List<(float D, int J)>(k + 1);
        for (int i = from; i < to; i++)
        {
            var p = new Vector3(Base[i].X, Base[i].Y, Base[i].Z);
            best.Clear();
            for (int j = from; j < to; j++)
            {
                if (j == i) continue;
                float d = Vector3.DistanceSquared(p, new Vector3(Base[j].X, Base[j].Y, Base[j].Z));
                if (best.Count < k) { best.Add((d, j)); best.Sort((x, y) => x.D.CompareTo(y.D)); }
                else if (d < best[k - 1].D) { best[k - 1] = (d, j); best.Sort((x, y) => x.D.CompareTo(y.D)); }
            }
            foreach (var (d, j) in best) if (maxD <= 0 || d < maxD * maxD) Link(i, j, type);
        }
    }
}

public sealed class Orb
{
    public readonly OrbGeometry G = new();
    readonly float[] act;
    readonly Vector4[] proj;   // screen x, y, depth, kind + wave
    struct Sig { public int E, Dir, Hop; public float T, V; }
    readonly List<Sig> sigs = new();
    const int MaxSigs = 1500;
    LCG rng = new(99);

    public event Action<Mode>? ModeChanged;
    public Mode Mode { get; private set; } = Mode.Idle;
    public bool Demo;
    public float? Level;      // real sound level 0…1; null means simulated (demo)
    float demoT; int demoI;
    static readonly (Mode, float)[] DemoSeq = { (Mode.Idle, 2.5f), (Mode.Listen, 4.2f), (Mode.Think, 3.6f), (Mode.Send, 3.0f), (Mode.Speak, 4.2f) };

    Vector3 col = new Vector3(90, 200, 255) / 255;
    float glow = 0.35f, spin = 0.1f, brain = 0.4f, shell = 0.4f, rate = 2, amp = 0;
    float T, yaw, lvl, spawnAcc;
    public float RadiusPt = 46, TargetRadiusPt = 46;
    public float CenterTopPt = 60, TargetCenterTopPt = 60;
    public Vector3 Color => col;

    public Orb()
    {
        act = new float[G.Base.Count];
        proj = new Vector4[G.Base.Count];
    }

    public void SetMode(Mode m, bool fromDemo = false)
    {
        if (!fromDemo) Demo = false;
        Mode = m;
        ModeChanged?.Invoke(m);
    }

    public void StartDemo() { Demo = true; demoT = 0; demoI = 0; SetMode(DemoSeq[0].Item1, true); }

    // Jump the smoothed look to its target (snapshots).
    public void Settle(float seconds = 3)
    {
        for (float t = 0; t < seconds; t += 1 / 60f) Step(1 / 60f);
        RadiusPt = TargetRadiusPt; CenterTopPt = TargetCenterTopPt;
    }

    void Spawn(Vector3 mix)
    {
        float x = rng.Next();
        int type = x < mix.X ? 0 : x < mix.X + mix.Y ? 1 : 2;
        var list = G.ByType[type];
        if (list.Count == 0) return;
        int e = list[(int)(rng.Next() * list.Count) % list.Count];
        sigs.Add(new Sig { E = e, Dir = rng.Next() < 0.5f ? 1 : -1, T = 0, V = 1.6f + rng.Next() * 2.0f, Hop = 0 });
    }

    public void Step(float dtIn)
    {
        float dt = Math.Clamp(dtIn, 0, 0.05f);
        T += dt;
        if (Demo)
        {
            demoT += dt;
            if (demoT > DemoSeq[demoI].Item2) { demoT = 0; demoI = (demoI + 1) % DemoSeq.Length; SetMode(DemoSeq[demoI].Item1, true); }
        }
        var L = Look.For(Mode);
        float k = 1 - MathF.Exp(-dt * 3.2f);
        col += (L.Col - col) * k;
        glow += (L.Glow - glow) * k; spin += (L.Spin - spin) * k; brain += (L.Brain - brain) * k;
        shell += (L.Shell - shell) * k; rate += (L.Rate - rate) * k; amp += (L.Amp - amp) * k;
        float kz = 1 - MathF.Exp(-dt * 5);
        RadiusPt += (TargetRadiusPt - RadiusPt) * kz;
        CenterTopPt += (TargetCenterTopPt - CenterTopPt) * kz;

        float syll = MathF.Max(0, MathF.Sin(T * 9.5f) * 0.6f + MathF.Sin(T * 4.1f + 1) * 0.5f + MathF.Sin(T * 15.7f) * 0.25f);
        float phrase = MathF.Sin(T * 1.3f) > -0.55f ? 1 : 0.15f;
        float target;
        if (Level is { } ext && !Demo)
            target = Mode is Mode.Listen or Mode.Speak ? MathF.Min(1, ext) : Mode == Mode.Send ? MathF.Min(1, ext) * 0.4f : 0;
        else
            target = Mode switch
            {
                Mode.Speak => MathF.Min(1, syll * phrase * 0.9f + 0.1f),
                Mode.Listen => MathF.Min(1, syll * phrase),
                Mode.Send => MathF.Min(1, syll * phrase) * 0.4f,
                _ => 0,
            };
        lvl += (target - lvl) * (1 - MathF.Exp(-dt * 14));
        yaw += dt * spin;

        float decay = MathF.Exp(-dt * 3);
        for (int i = 0; i < act.Length; i++) act[i] *= decay;
        spawnAcc += dt * rate;
        while (spawnAcc > 1) { spawnAcc -= 1; Spawn(L.Mix); }
        for (int i = sigs.Count - 1; i >= 0; i--)
        {
            var s = sigs[i];
            s.T += dt * s.V;
            if (s.T >= 1)
            {
                var e = G.Edges[s.E];
                int to = s.Dir > 0 ? e.B : e.A;
                act[to] = 1;
                var nb = G.Adj[to];
                if (s.Hop < 6 && nb.Count > 0 && rng.Next() < (Mode == Mode.Think ? 0.78f : 0.5f))
                {
                    int ne = nb[(int)(rng.Next() * nb.Count) % nb.Count];
                    sigs[i] = new Sig { E = ne, Dir = G.Edges[ne].A == to ? 1 : -1, T = 0, V = s.V, Hop = s.Hop + 1 };
                }
                else
                {
                    sigs[i] = sigs[^1];
                    sigs.RemoveAt(sigs.Count - 1);
                }
            }
            else sigs[i] = s;
        }
        if (sigs.Count > MaxSigs) sigs.RemoveRange(0, sigs.Count - MaxSigs);
    }

    static Vector3 RotY(Vector3 p, float a) { float c = MathF.Cos(a), s = MathF.Sin(a); return new(p.X * c + p.Z * s, p.Y, -p.X * s + p.Z * c); }
    static Vector3 RotX(Vector3 p, float a) { float c = MathF.Cos(a), s = MathF.Sin(a); return new(p.X, p.Y * c - p.Z * s, p.Y * s + p.Z * c); }

    void Project(float R, float cx, float cy)
    {
        float t = T, m = (float)Mode;
        float tilt = 0.32f + 0.06f * MathF.Sin(T * 0.4f), brainYaw = yaw * 0.55f + 0.5f;
        for (int id = 0; id < proj.Length; id++)
        {
            var b = G.Base[id];
            float ph = G.Meta[id].X;
            var p = new Vector3(b.X, b.Y, b.Z);
            float wave = 0;
            if (b.W < 0.5f)
            {
                var n0 = Vector3.Normalize(p);
                float breathe = Noise.Simplex(n0 * 1.5f + new Vector3(t * 0.21f, t * 0.17f, -t * 0.13f));
                float fine = Noise.Simplex(n0 * 4.0f + new Vector3(-t * 0.40f, t * 0.33f, t * 0.27f));
                float r = 1 + 0.06f * breathe + 0.02f * fine + 0.02f * MathF.Sin(t * 1.7f + ph * 0.25f);
                var v = RotX(RotY(p, yaw), tilt);
                var n = Vector3.Normalize(v);
                float a = MathF.Acos(Math.Clamp(-n.Z, -1, 1));
                if ((m > 0.5f && m < 1.5f) || m > 3.5f)
                    r += amp * lvl * 0.17f * (0.5f + 0.5f * Noise.Simplex(n0 * 3.2f + new Vector3(t * 2.6f)));
                else if (m > 2.5f && m < 3.5f)
                {
                    float w1 = MathF.Max(0, MathF.Sin(t * 7.5f - a * 7.0f));
                    float w2 = MathF.Sin(t * 12.0f - a * 14.0f + 1.3f);
                    r += amp * lvl * (0.11f * w1 * w1 + 0.03f * w2);
                    wave = amp * lvl * w1 * w1;
                }
                else if (m > 1.5f && m < 2.5f)
                    r += 0.025f * Noise.Simplex(n0 * 6.0f + new Vector3(t * 1.4f));
                p = v * r;
            }
            else
            {
                float s = 1.22f * (1 + 0.03f * brain * MathF.Sin(t * 2.2f));
                var q = p * s;
                if (m > 1.5f && m < 2.5f)
                    q += 0.008f * new Vector3(Noise.Simplex(q * 9 + new Vector3(t)), Noise.Simplex(q * 9 + new Vector3(t + 17)), Noise.Simplex(q * 9 + new Vector3(t + 31)));
                p = RotX(RotY(q, brainYaw), tilt);
            }
            float per = 3 / (3 + p.Z);
            float depth = Math.Clamp((1 - p.Z) * 0.5f, 0, 1);
            proj[id] = new(cx + p.X * R * per, cy - p.Y * R * per, depth, b.W + Math.Clamp(wave, 0, 0.95f));
        }
    }

    static float Frac(float x) => x - MathF.Floor(x);
    static SKColor Col(Vector3 c, float a) =>
        new((byte)(Math.Clamp(c.X, 0, 1) * 255), (byte)(Math.Clamp(c.Y, 0, 1) * 255), (byte)(Math.Clamp(c.Z, 0, 1) * 255), (byte)(Math.Clamp(a, 0, 1) * 255));

    readonly SKPaint linePaint = new() { IsAntialias = true, Style = SKPaintStyle.Stroke, BlendMode = SKBlendMode.Plus, StrokeCap = SKStrokeCap.Butt };
    readonly SKPaint fillPaint = new() { IsAntialias = true, Style = SKPaintStyle.Fill, BlendMode = SKBlendMode.Plus };

    // Radial falloff as gradient stops (the shaders' exp/pow curves, sampled).
    static SKShader Falloff(SKPoint c, float radius, SKColor color, Func<float, float> f, int n = 8)
    {
        var cols = new SKColor[n + 1];
        var pos = new float[n + 1];
        for (int i = 0; i <= n; i++)
        {
            float x = i / (float)n;
            pos[i] = x;
            cols[i] = color.WithAlpha((byte)(Math.Clamp(f(x) * color.Alpha / 255f, 0, 1) * 255));
        }
        return SKShader.CreateRadialGradient(c, Math.Max(radius, 0.5f), cols, pos, SKShaderTileMode.Clamp);
    }

    // Draws one frame. width/height in pixels, scale = pixels per point.
    public void Render(SKCanvas canvas, int width, int height, float scale, bool clear = true)
    {
        if (clear) canvas.Clear(SKColors.Transparent);
        float breath = 1 + 0.025f * MathF.Sin(T * 1.6f);
        float R = RadiusPt * scale * breath * (1 + 0.05f * lvl * amp);
        float lw = MathF.Max(1, R / 150);
        float cx = width / 2f, cy = CenterTopPt * scale;
        Project(R, cx, cy);
        var brainCol = new Vector3(MathF.Min(col.X + 0.24f, 1), MathF.Min(col.Y + 0.16f, 1), 1);

        // glow
        float gr = R * (1.9f + 0.5f * lvl * amp);
        fillPaint.Shader = Falloff(new SKPoint(cx, cy), gr, Col(col, 1), x => glow * 0.30f * MathF.Pow(MathF.Max(0, 1 - x), 2.2f), 12);
        canvas.DrawCircle(cx, cy, gr, fillPaint);
        fillPaint.Shader?.Dispose();
        fillPaint.Shader = null;

        // edges
        foreach (var (ea, eb, et) in G.Edges)
        {
            var A = proj[ea]; var B = proj[eb];
            float depth = (A.Z + B.Z) * 0.5f;
            float w = lw * (et == 1 ? 0.8f : 1.0f) * (0.55f + 0.6f * depth);
            float ac = MathF.Max(act[ea], act[eb]);
            float wave = (Frac(A.W) + Frac(B.W)) * 0.5f;
            float alpha; Vector3 c;
            if (et == 0) { alpha = shell * (0.06f + 0.5f * depth * depth) + ac * 0.35f + wave * 0.55f; c = col; }
            else if (et == 1) { alpha = brain * (0.08f + 0.42f * depth) + ac * 0.5f; c = brainCol; }
            else { alpha = (0.04f + 0.1f * brain) * (0.4f + depth) + ac * 0.3f; c = col; }
            c = Vector3.Lerp(c, Vector3.One, MathF.Min(0.6f, ac * 0.5f + wave * 0.4f));
            if (alpha < 0.004f) continue;
            linePaint.Color = Col(c, MathF.Min(1, alpha));
            linePaint.StrokeWidth = w;
            canvas.DrawLine(A.X, A.Y, B.X, B.Y, linePaint);
        }

        // nodes
        for (int i = 0; i < proj.Length; i++)
        {
            var P = proj[i]; var m = G.Meta[i];
            float kind = MathF.Floor(P.W), wave = Frac(P.W);
            float d = P.Z, ac = act[i];
            float baseA = kind > 0.5f ? brain : shell;
            float pulse = 0.6f + 0.4f * MathF.Sin(m.X + T * (kind > 0.5f ? 3.0f : 2.0f));
            float a = MathF.Min(1, baseA * (0.2f + 0.8f * d) * pulse + ac + wave * 0.6f);
            float r = lw * (m.Y > 0.5f ? 1.9f : 1.1f) * (0.6f + 0.6f * d) * (1 + ac * 1.2f + wave * 0.8f);
            bool halo = m.Y > 0.5f || ac > 0.3f || wave > 0.3f;
            var c = Vector3.Lerp(kind > 0.5f ? brainCol : col, Vector3.One, MathF.Min(0.7f, ac * 0.6f + wave * 0.4f));
            if (a < 0.004f) continue;
            if (halo)
            {
                float ext = r * 3.4f + 1;
                float rr = r;
                fillPaint.Shader = Falloff(new SKPoint(P.X, P.Y), ext, Col(c, a), x => 0.22f * MathF.Exp(-MathF.Pow(x * ext / (rr * 1.6f), 2)), 6);
                canvas.DrawCircle(P.X, P.Y, ext, fillPaint);
                fillPaint.Shader.Dispose();
                fillPaint.Shader = null;
            }
            fillPaint.Color = Col(c, a);
            canvas.DrawCircle(P.X, P.Y, r, fillPaint);
        }

        // signals
        foreach (var s in sigs)
        {
            var e = G.Edges[s.E];
            var A = proj[s.Dir > 0 ? e.A : e.B]; var B = proj[s.Dir > 0 ? e.B : e.A];
            float x = A.X + (B.X - A.X) * s.T, y = A.Y + (B.Y - A.Y) * s.T;
            float d = A.Z + (B.Z - A.Z) * s.T;
            float r = lw * 1.5f, ext = r * 4, b = 0.5f + 0.5f * d;
            fillPaint.Shader = Falloff(new SKPoint(x, y), ext, Col(col, b), xx => 0.45f * MathF.Exp(-MathF.Pow(xx * ext / (r * 1.8f), 2)), 6);
            canvas.DrawCircle(x, y, ext, fillPaint);
            fillPaint.Shader.Dispose();
            fillPaint.Shader = null;
            fillPaint.Color = Col(Vector3.One, b);
            canvas.DrawCircle(x, y, r, fillPaint);
        }
    }

    // Snapshot over a dark background, for checks without screen recording.
    public void SavePng(string path, int widthPt = 380, int heightPt = 200, float scale = 2)
    {
        int w = (int)(widthPt * scale), h = (int)(heightPt * scale);
        using var surface = SKSurface.Create(new SKImageInfo(w, h, SKColorType.Rgba8888, SKAlphaType.Premul));
        var c = surface.Canvas;
        c.Clear(new SKColor(18, 23, 33));
        Render(c, w, h, scale, clear: false);
        using var img = surface.Snapshot();
        using var data = img.Encode(SKEncodedImageFormat.Png, 100);
        using var f = File.Create(path);
        data.SaveTo(f);
    }
}

// 3D simplex noise (Ashima Arts / Stefan Gustavson, MIT), same as the Mac shader.
public static class Noise
{
    static Vector3 Mod289(Vector3 x) => x - Floor(x * (1f / 289f)) * 289f;
    static Vector4 Mod289(Vector4 x) => x - Floor(x * (1f / 289f)) * 289f;
    static Vector4 Permute(Vector4 x) => Mod289((x * 34f + Vector4.One) * x);
    static Vector3 Floor(Vector3 v) => new(MathF.Floor(v.X), MathF.Floor(v.Y), MathF.Floor(v.Z));
    static Vector4 Floor(Vector4 v) => new(MathF.Floor(v.X), MathF.Floor(v.Y), MathF.Floor(v.Z), MathF.Floor(v.W));
    static float StepF(float edge, float x) => x < edge ? 0 : 1;

    public static float Simplex(Vector3 v)
    {
        const float Cx = 1f / 6f, Cy = 1f / 3f;
        float dotC = (v.X + v.Y + v.Z) * Cy;
        var i = Floor(v + new Vector3(dotC));
        var x0 = v - i + new Vector3((i.X + i.Y + i.Z) * Cx);
        var g = new Vector3(StepF(x0.Y, x0.X), StepF(x0.Z, x0.Y), StepF(x0.X, x0.Z));
        var l = Vector3.One - g;
        var lzxy = new Vector3(l.Z, l.X, l.Y);
        var i1 = Vector3.Min(g, lzxy);
        var i2 = Vector3.Max(g, lzxy);
        var x1 = x0 - i1 + new Vector3(Cx);
        var x2 = x0 - i2 + new Vector3(Cy);
        var x3 = x0 - new Vector3(0.5f);
        i = Mod289(i);
        var p = Permute(Permute(Permute(new Vector4(i.Z) + new Vector4(0, i1.Z, i2.Z, 1))
                                + new Vector4(i.Y) + new Vector4(0, i1.Y, i2.Y, 1))
                        + new Vector4(i.X) + new Vector4(0, i1.X, i2.X, 1));
        const float n_ = 0.142857142857f;
        var ns = new Vector3(n_ * 2 - 0, n_ * 0.5f - 1, n_ * 1 - 0);   // n_ * D.wyz - D.xzx
        var j = p - 49f * Floor(p * ns.Z * ns.Z);
        var x_ = Floor(j * ns.Z);
        var y_ = Floor(j - 7f * x_);
        var x = x_ * ns.X + new Vector4(ns.Y);
        var y = y_ * ns.X + new Vector4(ns.Y);
        var h = Vector4.One - Vector4.Abs(x) - Vector4.Abs(y);
        var b0 = new Vector4(x.X, x.Y, y.X, y.Y);
        var b1 = new Vector4(x.Z, x.W, y.Z, y.W);
        var s0 = Floor(b0) * 2f + Vector4.One;
        var s1 = Floor(b1) * 2f + Vector4.One;
        // -step(h, 0): -1 where h <= 0
        var sh = new Vector4(h.X <= 0 ? -1 : 0, h.Y <= 0 ? -1 : 0, h.Z <= 0 ? -1 : 0, h.W <= 0 ? -1 : 0);
        var a0 = new Vector4(b0.X, b0.Z, b0.Y, b0.W) + new Vector4(s0.X, s0.Z, s0.Y, s0.W) * new Vector4(sh.X, sh.X, sh.Y, sh.Y);
        var a1 = new Vector4(b1.X, b1.Z, b1.Y, b1.W) + new Vector4(s1.X, s1.Z, s1.Y, s1.W) * new Vector4(sh.Z, sh.Z, sh.W, sh.W);
        var p0 = new Vector3(a0.X, a0.Y, h.X);
        var p1 = new Vector3(a0.Z, a0.W, h.Y);
        var p2 = new Vector3(a1.X, a1.Y, h.Z);
        var p3 = new Vector3(a1.Z, a1.W, h.W);
        var norm = new Vector4(1.79284291400159f) - 0.85373472095314f * new Vector4(Vector3.Dot(p0, p0), Vector3.Dot(p1, p1), Vector3.Dot(p2, p2), Vector3.Dot(p3, p3));
        p0 *= norm.X; p1 *= norm.Y; p2 *= norm.Z; p3 *= norm.W;
        var m = Vector4.Max(new Vector4(0.6f) - new Vector4(Vector3.Dot(x0, x0), Vector3.Dot(x1, x1), Vector3.Dot(x2, x2), Vector3.Dot(x3, x3)), Vector4.Zero);
        m *= m;
        return 42f * Vector4.Dot(m * m, new Vector4(Vector3.Dot(p0, x0), Vector3.Dot(p1, x1), Vector3.Dot(p2, x2), Vector3.Dot(p3, x3)));
    }
}
