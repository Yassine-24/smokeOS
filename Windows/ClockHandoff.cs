using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace SmokeOS;

// In-memory TC002 reference only. Future transports must authenticate peers before
// reporting readiness. A Link identifies a session, not an authentication secret.
internal sealed class ClockHandoff(bool requireLive = false)
{
    internal enum Host { Mac, Windows }
    internal enum Readiness { Unavailable, Local, Online }
    internal sealed record Link(Host Host, Guid Id);
    internal sealed record Pending(Guid Turn, string Marker, string? SentTs);
    internal enum Stage { Idle, Receiving, Transcribing, Lookup }
    internal sealed record Panel(string Text = "", Guid? Turn = null, int Unread = 0, string Notice = "");
    internal readonly record struct Chunk(int? NextOffset = null, byte[]? Audio = null);

    private readonly object gate = new();
    private readonly Queue<string> notices = new(), questions = new();
    private Link? active;
    private Pending? pending;
    private Panel panel = new();
    private Stage stage;
    private byte[] buffer = [];
    private int received;
    internal const int MaxBytes = 44 + 20030 * 32;

    public Panel Display { get { lock (gate) return panel; } }
    public Pending? Lookup(Link from) { lock (gate) return active != null && from == active ? pending : null; }

    private void Reset(string error, Guid? turn = null)
    {
        stage = Stage.Idle;
        pending = null;
        Array.Clear(buffer);
        buffer = [];
        received = 0;
        panel = panel with { Text = error, Turn = turn };
    }

    public Link? Update(Readiness mac, Readiness windows)
    {
        bool Ready(Readiness r) => r == Readiness.Online || (!requireLive && r == Readiness.Local);
        lock (gate)
        {
            if (active != null && Ready(active.Host == Host.Mac ? mac : windows)) return active;
            active = Ready(mac) ? new Link(Host.Mac, Guid.NewGuid()) :
                     Ready(windows) ? new Link(Host.Windows, Guid.NewGuid()) : null;
            if (stage is Stage.Receiving or Stage.Transcribing) Reset(active == null ? "NO HOST" : "ASK AGAIN");
            else if (stage == Stage.Idle && active != null && panel.Text == "NO HOST" && panel.Turn == null) Reset("");
            return active;
        }
    }

    public Guid? Begin(int size)
    {
        lock (gate)
        {
            if (stage != Stage.Idle) return null;
            if (active == null) { Reset("NO HOST"); return null; }
            if (size is < 46 or > MaxBytes || size % 2 != 0) { Reset("BAD AUDIO"); return null; }
            buffer = new byte[size];
            panel = panel with { Text = "LISTENING", Turn = Guid.NewGuid() };
            stage = Stage.Receiving;
            return panel.Turn;
        }
    }

    // Canonical TC002 PCM16, mono, 16 kHz, with one extra 30 ms frame allowed.
    internal static bool WaveValid(ReadOnlySpan<byte> b) =>
        b.Length is >= 46 and <= MaxBytes && b.Length % 2 == 0 &&
        b[..4].SequenceEqual("RIFF"u8) && BinaryPrimitives.ReadInt32LittleEndian(b[4..]) == b.Length - 8 &&
        b[8..16].SequenceEqual("WAVEfmt "u8) && BinaryPrimitives.ReadInt32LittleEndian(b[16..]) == 16 &&
        BinaryPrimitives.ReadInt32LittleEndian(b[20..]) == 0x00010001 &&
        BinaryPrimitives.ReadInt32LittleEndian(b[24..]) == 16000 &&
        BinaryPrimitives.ReadInt32LittleEndian(b[28..]) == 32000 &&
        BinaryPrimitives.ReadInt32LittleEndian(b[32..]) == 0x00100002 &&
        b[36..40].SequenceEqual("data"u8) && BinaryPrimitives.ReadInt32LittleEndian(b[40..]) == b.Length - 44;

    public Chunk Receive(ReadOnlySpan<byte> bytes, int offset, Guid turn, Link from)
    {
        lock (gate)
        {
            if (active != from || stage != Stage.Receiving || panel.Turn != turn || bytes.IsEmpty ||
                offset < 0 || offset > received || bytes.Length > buffer.Length - offset) return default;
            if (offset < received)
                return bytes.Length <= received - offset && bytes.SequenceEqual(buffer.AsSpan(offset, bytes.Length))
                    ? new Chunk(received) : default;
            bytes.CopyTo(buffer.AsSpan(offset));
            received += bytes.Length;
            if (received < buffer.Length) return new Chunk(received);
            if (!WaveValid(buffer)) { Reset("BAD AUDIO", turn); return default; }
            var complete = buffer;
            buffer = [];
            received = 0;
            stage = Stage.Transcribing;
            panel = panel with { Text = "THINKING" };
            return new Chunk(Audio: complete);
        }
    }

    // This grant is consumed even if its acknowledgement or Slack's response is lost.
    public bool Authorize(string marker, Guid turn, Link from)
    {
        lock (gate)
        {
            if (active != from || stage != Stage.Transcribing || panel.Turn != turn ||
                !Regex.IsMatch(marker, @"\ADONE [a-fA-F0-9]{8}\z")) return false;
            pending = new Pending(turn, marker, null);
            stage = Stage.Lookup;
            return true;
        }
    }

    public bool RecordRoot(JsonElement message, Guid turn, Link from)
    {
        lock (gate)
        {
            var item = Lookup(from);
            if (item?.Turn != turn || !SmokeSlack.IsRoot(message, item.Marker)) return false;
            var ts = SmokeSlack.Field(message, "ts")!;
            if (item.SentTs != null) return item.SentTs == ts;
            if (questions.Contains(ts)) return false;
            pending = item with { SentTs = ts };
            questions.Enqueue(ts);
            if (questions.Count > 80) questions.Dequeue();
            return true;
        }
    }

    public bool AcceptReply(IEnumerable<JsonElement> messages, Guid turn, Link from)
    {
        lock (gate)
        {
            var item = Lookup(from);
            if (item?.Turn != turn || item.SentTs == null) return false;
            var answer = SmokeSlack.Match(messages, item.SentTs, item.Marker);
            if (answer == null) return false;
            Reset(answer, turn);
            return true;
        }
    }

    public SlackNotice? Banner(JsonElement message, Link from)
    {
        lock (gate)
        {
            if (active == null || active != from) return null;
            var notice = SmokeSlack.UpdateMessage(message, questions);
            if (notice == null || notices.Contains(notice.Id)) return null;
            notices.Enqueue(notice.Id);
            if (notices.Count > 64) notices.Dequeue();
            panel = panel with { Unread = panel.Unread + 1, Notice = notice.Text };
            return notice;
        }
    }

    public void Abandon(Guid turn)
    {
        lock (gate) if (stage != Stage.Idle && panel.Turn == turn) Reset("CHECK HOST", turn);
    }
}
