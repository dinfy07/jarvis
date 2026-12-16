// Microphone 16 kHz mono Int16 → OnMic; model voice 24 kHz mono Int16 → speakers. NAudio (WinMM): Windows converts formats.
using System;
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

    public void Start()
    {
        if (Running) return;
        if (WaveInEvent.DeviceCount == 0) throw new InvalidOperationException(Jarvis.Text.L("Микрофон не найден", "Микрофон табылмады", "No microphone found"));
        // -1 = the default recording device (Windows converts it to 16 kHz mono); device 0 as a fallback.
        foreach (var device in new[] { -1, 0 })
        {
            try
            {
                input = new WaveInEvent { DeviceNumber = device, WaveFormat = new WaveFormat(16000, 16, 1), BufferMilliseconds = 40, NumberOfBuffers = 4 };
                input.DataAvailable += (_, e) => Mic(e.Buffer, e.BytesRecorded);
                input.StartRecording();
                break;
            }
            catch (Exception e)
            {
                Jarvis.Log.Write($"audio: input device {device}: {e.Message}");
                input?.Dispose(); input = null;
                if (device == 0) throw;
            }
        }
        buffer = new BufferedWaveProvider(new WaveFormat(24000, 16, 1)) { BufferDuration = TimeSpan.FromSeconds(120), DiscardOnBufferOverflow = true, ReadFully = true };
        output = new WaveOutEvent { DesiredLatency = 120 };
        output.Init(buffer);
        output.Play();
        Running = true;
        SilentSeconds = 0;
        Jarvis.Log.Write("audio: started");
    }

    public void Stop()
    {
        if (!Running) return;
        Running = false;
        try { input?.StopRecording(); } catch { }
        input?.Dispose(); input = null;
        try { output?.Stop(); } catch { }
        output?.Dispose(); output = null;
        buffer = null;
    }

    void Mic(byte[] data, int n)
    {
        if (n < 2) return;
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
