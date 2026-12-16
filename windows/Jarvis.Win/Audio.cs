// Microphone 16 kHz mono Int16 → OnMic; model voice 24 kHz mono Int16 → speakers. NAudio (WinMM): Windows converts formats.
using System;
using System.Threading;
using System.Threading.Tasks;
using NAudio.Wave;

namespace Jarvis.Win;

sealed class AudioIO
{
    WaveInEvent? input;
    WaveOutEvent? output;
    BufferedWaveProvider? buffer;
    int frames; float peak; DateTime statAt = DateTime.Now;
    public bool Running { get; private set; }
    public Action<byte[], float>? OnMic;      // sound and level, on an audio thread
    public float PlayLevel { get; private set; }
    public float SilentSeconds { get; private set; }   // microphone gives exact zeros: blocked in Windows privacy settings
    // A headset that leaves (AirPods taken by the phone, Bluetooth off) stops WinMM recording/playback for good.
    // Restart the device when it stops, and restart the microphone if no sound arrives at all.
    Timer? watchdog;
    long lastMicTicks = DateTime.UtcNow.Ticks;
    int restarting;
    int silentRestarts;

    public void Start()
    {
        if (Running) return;
        OpenInput();
        buffer = new BufferedWaveProvider(new WaveFormat(24000, 16, 1)) { BufferDuration = TimeSpan.FromSeconds(120), DiscardOnBufferOverflow = true, ReadFully = true };
        OpenOutput();
        Running = true;
        SilentSeconds = 0;
        silentRestarts = 0;
        Interlocked.Exchange(ref lastMicTicks, DateTime.UtcNow.Ticks);
        watchdog = new Timer(_ => Watch(), null, 1000, 1000);
        Jarvis.Log.Write("audio: started");
    }

    void OpenInput()
    {
        if (WaveInEvent.DeviceCount == 0) throw new InvalidOperationException(Jarvis.Text.L("Микрофон не найден", "Микрофон табылмады", "No microphone found"));
        // -1 = the default recording device (Windows converts it to 16 kHz mono); device 0 as a fallback.
        foreach (var device in new[] { -1, 0 })
        {
            WaveInEvent? w = null;
            try
            {
                w = new WaveInEvent { DeviceNumber = device, WaveFormat = new WaveFormat(16000, 16, 1), BufferMilliseconds = 40, NumberOfBuffers = 4 };
                w.DataAvailable += (_, e) => { if (ReferenceEquals(w, input)) Mic(e.Buffer, e.BytesRecorded); };
                w.RecordingStopped += (_, e) => { if (Running && ReferenceEquals(w, input)) Later(() => RestartInput("microphone stopped: " + (e.Exception?.Message ?? "no reason"))); };
                input = w;
                w.StartRecording();
                return;
            }
            catch (Exception e)
            {
                Jarvis.Log.Write($"audio: input device {device}: {e.Message}");
                if (ReferenceEquals(input, w)) input = null;
                w?.Dispose();
                if (device == 0) throw;
            }
        }
    }

    void OpenOutput()
    {
        var o = new WaveOutEvent { DesiredLatency = 120 };
        o.Init(buffer);
        // Speakers gone: without a restart the reply never plays, Playing stays true and the microphone is never sent.
        o.PlaybackStopped += (_, e) => { if (Running && ReferenceEquals(o, output)) Later(() => RestartOutput(e.Exception?.Message ?? "no reason")); };
        output = o;
        o.Play();
    }

    // Device events arrive in bursts and on NAudio's own threads: act a little later, off that thread.
    static void Later(Action a) => Task.Delay(300).ContinueWith(_ => a());

    void RestartInput(string why)
    {
        if (!Running || Interlocked.Exchange(ref restarting, 1) == 1) return;
        try
        {
            var old = input; input = null;
            try { old?.StopRecording(); } catch { }
            try { old?.Dispose(); } catch { }
            if (!Running) return;
            OpenInput();
            Jarvis.Log.Write($"audio: {why} → restarted");
        }
        catch (Exception e) { Jarvis.Log.Write($"audio: {why} → restart failed: {e.Message}"); }   // the watchdog tries again
        finally
        {
            Interlocked.Exchange(ref lastMicTicks, DateTime.UtcNow.Ticks);
            Interlocked.Exchange(ref restarting, 0);
        }
    }

    void RestartOutput(string why)
    {
        try
        {
            var old = output; output = null;
            try { old?.Dispose(); } catch { }
            buffer?.ClearBuffer();
            if (!Running || buffer == null) return;
            OpenOutput();
            Jarvis.Log.Write($"audio: speakers stopped ({why}) → restarted");
        }
        catch (Exception e) { buffer?.ClearBuffer(); Jarvis.Log.Write($"audio: speakers restart failed: {e.Message}"); }
    }

    void Watch()
    {
        if (!Running || Volatile.Read(ref restarting) == 1) return;
        var age = (DateTime.UtcNow.Ticks - Interlocked.Read(ref lastMicTicks)) / (double)TimeSpan.TicksPerSecond;
        if (age < 1) { silentRestarts = 0; return; }
        double limit = silentRestarts < 3 ? 2.5 : 15;
        if (age > limit)
        {
            silentRestarts++;
            RestartInput($"no sound from the microphone for {limit} s");
        }
    }

    public void Stop()
    {
        if (!Running) return;
        Running = false;
        watchdog?.Dispose(); watchdog = null;
        try { input?.StopRecording(); } catch { }
        input?.Dispose(); input = null;
        try { output?.Stop(); } catch { }
        output?.Dispose(); output = null;
        buffer = null;
    }

    void Mic(byte[] data, int n)
    {
        if (n < 2) return;
        Interlocked.Exchange(ref lastMicTicks, DateTime.UtcNow.Ticks);
        var pcm = new byte[n];
        Buffer.BlockCopy(data, 0, pcm, 0, n);
        double sum = 0;
        bool allZero = true;
        for (int i = 0; i + 1 < n; i += 2)
        {
            short s = (short)(pcm[i] | pcm[i + 1] << 8);
            if (s != 0) allZero = false;
            float v = s / 32768f;
            sum += v * v;
        }
        float rms = (float)Math.Sqrt(sum / (n / 2));
        SilentSeconds = allZero ? SilentSeconds + n / 32000f : 0;
        frames += n / 2;
        peak = Math.Max(peak, rms);
        if ((DateTime.Now - statAt).TotalSeconds > 10)   // every 10 s: is the microphone delivering sound
        {
            Jarvis.Log.Write($"audio: mic {frames} frames/10s, peak rms {peak:F3}");
            frames = 0; peak = 0; statAt = DateTime.Now;
        }
        OnMic?.Invoke(pcm, rms);
    }

    public void Play(byte[] pcm)
    {
        if (!Running || buffer == null) return;
        double sum = 0;
        for (int i = 0; i + 1 < pcm.Length; i += 2) { float v = (short)(pcm[i] | pcm[i + 1] << 8) / 32768f; sum += v * v; }
        PlayLevel = pcm.Length > 1 ? (float)Math.Sqrt(sum / (pcm.Length / 2)) : 0;
        buffer.AddSamples(pcm, 0, pcm.Length);
    }

    public bool Playing => Running && buffer != null && buffer.BufferedBytes > 0;

    public void FlushPlayback() => buffer?.ClearBuffer();
}
