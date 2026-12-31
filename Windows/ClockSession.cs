using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Text;

namespace SmokeOS;

// Invoked serially on the app dispatcher. Transport callbacks queue complete ATT records.
internal sealed class ClockSession(byte[] pairing, bool live, Action<byte[]> write,
    Func<byte[], CancellationToken, Task<string>> transcribe, SmokeSlack slack,
    Action<string> status, Action<string> reply, CancellationToken stop) : IDisposable
{
    private readonly byte[] hello = [.. "?W"u8, .. RandomNumberGenerator.GetBytes(16)];
    private AesGcm? cipher;
    private uint sent, received;
    private string? turn, transcript;
    private byte[] wav = [];
    private int offset;
    private bool working;
    public bool Active { get; private set; }
    public long LastContact { get; private set; } = Environment.TickCount64;
    public void Begin() { LastContact = Environment.TickCount64; write(hello); }

    private static byte[] Number(uint value)
    {
        byte[] b = new byte[4];
        BinaryPrimitives.WriteUInt32BigEndian(b, value);
        return b;
    }

    private void Send(byte[] body)
    {
        if (cipher == null || stop.IsCancellationRequested) return;
        byte[] sequence = Number(checked(++sent));
        byte[] packet = new byte[body.Length+21];
        packet[0] = (byte)'W';
        sequence.CopyTo(packet, 1);
        cipher.Encrypt([.. "toTC002!"u8, .. sequence], body, packet.AsSpan(5,body.Length), packet.AsSpan(5+body.Length));
        write(packet);
    }

    private void Text(string text) => Send(Encoding.UTF8.GetBytes(text));
    public void Heartbeat() => Text(live ? "P1" : "P0");
    public void Clear() { if (Active) Text("C"); }
    public void Notice(SlackNotice item)
    {
        if (!Active || item.Id.Length is 0 or > 31) return;
        var bytes = Encoding.UTF8.GetBytes("N" + item.Id + " " + item.Text);
        Send(bytes[..Math.Min(152,bytes.Length)]);
    }

    public void Packet(byte[] packet)
    {
        if (stop.IsCancellationRequested || packet.Length < 2) return;
        if (packet.Length == 18 && packet.AsSpan(0,2).SequenceEqual("!W"u8) && cipher == null)
        {
            var key = HMACSHA256.HashData(pairing.AsSpan(), [.. "smokeOS/1"u8, .. hello, .. packet]);
            cipher = new AesGcm(key,16);
            CryptographicOperations.ZeroMemory(key);
            Heartbeat();
            return;
        }
        if (cipher == null || packet[0] != 'W' || packet.Length is < 22 or > 182) return;
        uint n = BinaryPrimitives.ReadUInt32BigEndian(packet.AsSpan(1));
        if (n <= received) return;
        var msg = new byte[packet.Length-21];
        try
        {
            cipher.Decrypt([.. "fromTC02"u8, .. Number(n)], packet.AsSpan(5,msg.Length),
                           packet.AsSpan(packet.Length-16), msg);
        }
        catch (CryptographicException) { return; }
        received = n;
        LastContact = Environment.TickCount64;
        char op = (char)msg[0];
        if (op is 'Y' or 'Z')
        {
            Active = op == 'Y';
            if (!working) status(Active ? "Clock connected to this PC" : "Clock connected · PC on standby");
            return;
        }
        if (msg.Length < 17) return;
        string id = Encoding.ASCII.GetString(msg,1,16);
        if (!id.All(char.IsAsciiHexDigitLower)) return;
        if (op == 'Q' && live && !working)
        {
            turn = id;
            transcript = null;
            _ = Finish(id, null, msg.Length == 17 ? null : Encoding.ASCII.GetString(msg,17,msg.Length-17));
        }
        else if (op == 'G' && live && Active && id == turn && transcript is { } question)
        {
            transcript = null;
            _ = Finish(id,question,null);
        }
        else if (op is 'D' or 'd' && Active && msg.Length > 25)
        {
            int start = BinaryPrimitives.ReadInt32BigEndian(msg.AsSpan(17));
            int total = BinaryPrimitives.ReadInt32BigEndian(msg.AsSpan(21));
            if (working || total is < 46 or > ClockHandoff.MaxBytes || start < 0) return;
            if (turn != id)
            {
                if (start != 0) return;
                Array.Clear(wav);
                wav = new byte[total];
                turn = id;
                transcript = null;
                offset = 0;
            }
            if (wav.Length == total && start == offset && msg.Length-25 <= total-offset)
            {
                msg.AsSpan(25).CopyTo(wav.AsSpan(offset));
                offset += msg.Length-25;
            }
            if (op == 'd') Send([(byte)'A', .. msg[1..17], .. Number((uint)offset)]);
            if (wav.Length > 0 && offset == total)
            {
                var clip = wav;
                wav = [];
                _ = Decode(id,clip);
            }
        }
    }

    private async Task Decode(string id, byte[] clip)
    {
        working = true;
        try
        {
            if (!ClockHandoff.WaveValid(clip)) throw new InvalidDataException();
            status("Transcribing clock audio on this PC…");
            string text = (await transcribe(clip, stop)).Trim();
            stop.ThrowIfCancellationRequested();
            if (text.Length is 0 or > 500 || !Active || turn != id) throw new InvalidDataException();
            if (live) { transcript = text; Text("S"+id); }
            else Deliver(id,"Demo. I heard " + text);
        }
        catch { Text("E"+id); }
        finally { Array.Clear(clip); working = false; }
    }

    private async Task Finish(string id, string? question, string? root)
    {
        working = true;
        try
        {
            status(question == null ? "Checking for Smoke’s reply…" : "Asking Smoke…");
            var answer = await slack.ClockAsync(id, question, root, ts => Text("R"+id+ts),stop);
            stop.ThrowIfCancellationRequested();
            Deliver(id,answer);
        }
        catch { Text("E"+id); }
        finally { working = false; }
    }

    private void Deliver(string id,string text)
    {
        if (stop.IsCancellationRequested || turn != id) return;
        reply(text);
        var data = Encoding.UTF8.GetBytes(text);
        if (data.Length > 1000) data = [.. data[..980], .. "... SEE PC"u8];
        for (int pos=0; pos<data.Length; pos+=128)
        {
            int end = Math.Min(pos+128,data.Length);
            Send([(byte)(end == data.Length ? 'F' : 'T'), .. Encoding.ASCII.GetBytes(id),
                  .. Number((uint)pos), .. data[pos..end]]);
        }
    }

    public void Dispose()
    {
        cipher?.Dispose();
        cipher = null;
        Array.Clear(wav);
        transcript = null;
        Active = false;
    }
}
