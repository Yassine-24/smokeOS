using NAudio.Wave;
using System.Media;
using System.Text;

namespace SmokeOS;

internal sealed class Microphone : IDisposable
{
    private readonly WaveInEvent input = new() { WaveFormat = new WaveFormat(Dictation.Rate, 16, 1), BufferMilliseconds = 80 };
    private readonly TaskCompletionSource<byte[]> completion = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly MemoryStream samples = new();
    private int stopped;
    internal volatile float Level;

    internal Task<byte[]> Begin()
    {
        input.DataAvailable += (_, data) =>
        {
            int count = Math.Min(data.BytesRecorded, Dictation.Limit - (int)samples.Length);
            samples.Write(data.Buffer, 0, count);
            int peak = 0;
            for (int i = 0; i < count-1; i += 2)
                peak = Math.Max(peak, Math.Abs((int)BitConverter.ToInt16(data.Buffer, i)));
            Level = peak / 32768f;
        };
        input.RecordingStopped += (_, e) =>
        {
            if (e.Exception != null) completion.TrySetException(e.Exception);
            else completion.TrySetResult(samples.ToArray());
        };
        input.StartRecording();
        return completion.Task;
    }

    internal void Stop()
    {
        if (Interlocked.Exchange(ref stopped, 1) != 0) return;
        try { input.StopRecording(); }
        catch (Exception error) { completion.TrySetException(error); }
    }

    public void Dispose()
    {
        input.Dispose();
        samples.Dispose();
    }
}

internal static class Chirp
{
    // Match the 160 ms rising sweep in the menu-bar app. Respect the system mixer.
    internal static void Play()
    {
        _ = Task.Run(() =>
        {
            try
            {
                const int rate = 24000, count = 3840;
                using var wave = new MemoryStream();
                using var data = new BinaryWriter(wave, Encoding.ASCII, true);
                data.Write("RIFF"u8);
                data.Write(36 + 2*count);
                data.Write("WAVEfmt "u8);
                data.Write(16);
                data.Write((short)1);
                data.Write((short)1);
                data.Write(rate);
                data.Write(2*rate);
                data.Write((short)2);
                data.Write((short)16);
                data.Write("data"u8);
                data.Write(2*count);
                for (int i = 0; i < count; ++i)
                {
                    double t = i / (double)rate, f = i / (double)count;
                    double envelope = Math.Sin(Math.PI*f) * Math.Exp(-2*f);
                    data.Write((short)(18000 * envelope * Math.Sin(2*Math.PI*t*(740 + 320*f))));
                }
                wave.Position = 0;
                using var player = new SoundPlayer(wave);
                player.PlaySync();
            }
            catch (Exception) { /* Sound is optional, including on PCs without speakers. */ }
        });
    }
}
