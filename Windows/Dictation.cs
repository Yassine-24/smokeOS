using System.Buffers.Binary;
using System.Security.Cryptography;
using Whisper.net;

namespace SmokeOS;

internal static class Dictation
{
    internal const int Rate = 16000, Limit = Rate * 60 * 2;
    internal const string FileName = "ggml-tiny.en-q5_1.bin";
    private const string Digest = "c77c5766f1cef09b6b7d47f21b546cbddd4157886b3b5d6d4f709e91e66c7c2b";

    // Mono 16-bit PCM from the PC microphone. Never save a recording or post a transcript.
    internal static async Task<string> Transcribe(byte[] pcm, CancellationToken stop)
    {
        if (pcm.Length < Rate || pcm.Length > Limit || pcm.Length % 2 != 0)
            throw new InvalidDataException("Speak for half a second to one minute, then stop.");
        string path = await CheckModel(stop);
        var samples = new float[pcm.Length / 2];
        for (int i = 0; i < samples.Length; ++i)
            samples[i] = BinaryPrimitives.ReadInt16LittleEndian(pcm.AsSpan(2 * i)) / 32768f;
        if (!samples.Any(value => Math.Abs(value) > .004f)) return "";
        using var model = WhisperFactory.FromPath(path);
        using var processor = model.CreateBuilder().WithLanguage("en").WithThreads(4).Build();
        var parts = new List<string>();
        await foreach (var segment in processor.ProcessAsync(samples, stop))
            parts.Add(segment.Text.Trim());
        return string.Join(" ", parts).Trim();
    }

    internal static async Task Probe(CancellationToken stop)
    {
        string path = await CheckModel(stop);
        using var model = WhisperFactory.FromPath(path);
        using var processor = model.CreateBuilder().WithLanguage("en").WithThreads(4).Build();
    }

    internal static async Task<string> CheckModel(CancellationToken stop)
    {
        string path = Path.Combine(AppContext.BaseDirectory, FileName);
        using var stream = File.OpenRead(path);
        if (!Convert.ToHexString(await SHA256.HashDataAsync(stream, stop)).Equals(Digest, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Extract a fresh copy of the speech model from the ZIP.");
        return path;
    }

    internal static async Task<string> FromWave(byte[] wav, CancellationToken stop)
    {
        if (!ClockHandoff.WaveValid(wav)) throw new InvalidDataException("Use a mono 16 kHz PCM16 WAV of up to 20 seconds.");
        var pcm = wav[44..];
        try { return await Task.Run(() => Transcribe(pcm,stop),stop); }
        finally { Array.Clear(pcm); }
    }
}
