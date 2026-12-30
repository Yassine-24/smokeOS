using System.Text.Json;
using static SmokeOS.ClockHandoff;
using static SmokeOS.ClockHandoff.Readiness;

namespace SmokeOS;

internal static class HandoffTests
{
    private static int assertions;
    private static void Check(bool ok, string message)
    {
        if (!ok) throw new InvalidOperationException("Handoff failure: " + message);
        assertions++;
    }

    private static string Str(this JsonElement row, string key) => row.GetProperty(key).GetString()!;
    private static JsonElement Message(string ts, string text, string? thread = null, string user = SmokeSlack.Smoke) =>
        JsonSerializer.SerializeToElement(new { ts, text, user, thread_ts = thread });
    private static Link Connect(ClockHandoff clock, Host host) =>
        (host == Host.Mac ? clock.Update(Local, Unavailable) : clock.Update(Unavailable, Local))!;

    internal static void Run()
    {
        using var input = typeof(HandoffTests).Assembly.GetManifestResourceStream("HandoffCases.json")!;
        using var document = JsonDocument.Parse(input);
        var data = document.RootElement;
        var wav = data.GetProperty("wavBase64").GetBytesFromBase64();
        string marker = data.Str("marker");
        var live = new ClockHandoff(requireLive: true);
        Link? previous = null;
        foreach (var row in data.GetProperty("readiness").EnumerateArray())
        {
            var owner = live.Update(Enum.Parse<Readiness>(row.Str("mac"), true), Enum.Parse<Readiness>(row.Str("windows"), true));
            Check(owner?.Host.ToString().ToLowerInvariant() == row.Str("owner"), "readiness");
            if (previous?.Host == owner?.Host) Check(previous == owner, "retain session");
            if (owner == null) Check(live.Begin(wav.Length) == null && live.Display.Text == "NO HOST", "offline");
            previous = owner;
        }

        int scenarios = 0;
        foreach (var host in Enum.GetValues<Host>())
        {
            var clock = new ClockHandoff();
            var former = Connect(clock, host);
            foreach (int n in new[] { -1, 44, 47, MaxBytes + 2, int.MaxValue }) Check(clock.Begin(n) == null, "invalid size");
            Guid invalid = clock.Begin(wav.Length)!.Value;
            Check(clock.Receive(new byte[wav.Length], 0, invalid, former) == default && clock.Display.Text == "BAD AUDIO", "WAV header");
            Guid old = clock.Begin(wav.Length)!.Value;
            Check(clock.Receive(wav.AsSpan(0, 8), 0, old, former).NextOffset == 8, "partial audio");
            Check(clock.Receive(new byte[8], 0, old, former) == default, "conflicting repeat");
            clock.Update(Unavailable, Unavailable);
            var current = Connect(clock, host);
            Guid turn = clock.Begin(wav.Length)!.Value;
            Check(former != current && old != turn, "stale ID");
            Check(!clock.Authorize(marker, turn, current), "no permission before audio");
            foreach (var row in data.GetProperty("chunks").EnumerateArray())
            {
                int start = row.GetProperty("offset").GetInt32(), n = row.GetProperty("length").GetInt32();
                var chunk = clock.Receive(wav.AsSpan(start, n), start, turn, current);
                string result = chunk.Audio != null ? "transcribe" : chunk.NextOffset != null ? $"next:{chunk.NextOffset}" : "rejected";
                Check(result == row.Str("result"), "chunk " + start);
                if (chunk.Audio != null) Check(chunk.Audio.SequenceEqual(wav), "unaltered bytes");
            }
            foreach (var row in data.GetProperty("permissions").EnumerateArray())
            {
                Guid id = row.Str("turn") == "former" ? old : turn;
                var link = row.Str("link") == "former" ? former : current;
                Check(clock.Authorize(marker, id, link) == row.GetProperty("allowed").GetBoolean(), "permissions");
            }
            clock.Abandon(turn);
            Guid next = clock.Begin(wav.Length)!.Value;
            clock.Abandon(turn);
            Check(clock.Receive(wav, 0, next, current).Audio != null, "stale timeout");
            Check(!clock.Authorize("DONE invalid", next, current), "invalid marker");
            int grants = 0;
            Parallel.For(0, 20, i =>
            {
                if (clock.Authorize(marker, next, i % 2 == 0 ? former : current)) Interlocked.Increment(ref grants);
            });
            Check(grants == 1, "parallel grant");
            foreach (var cut in data.GetProperty("disconnects").EnumerateArray())
            {
                Simulate(data, cut, host, wav);
                scenarios++;
            }
        }
        Console.WriteLine($"Windows smokeOS handoff checks passed ({assertions} assertions, {scenarios} simulated disconnects).");
    }

    private static void Simulate(JsonElement data, JsonElement cut, Host host, byte[] wav)
    {
        var clock = new ClockHandoff();
        var sender = Connect(clock, host);
        var turn = clock.Begin(wav.Length)!.Value;
        string marker = data.Str("marker");
        string[] steps = ["begin", "partial", "transcribe", "grant", "post", "receipt", "reply"];
        int step = Array.IndexOf(steps, cut.Str("after"));
        Check(step >= 0, "disconnect stage");
        var note = data.GetProperty("notification");
        var update = Message(note.Str("ts"), note.Str("text"));
        Check(clock.Banner(update, sender)?.Id == note.Str("ts"), "notification");

        string text = $"<@{SmokeSlack.Smoke}> {data.Str("question")} End your reply with {marker}";
        const string sent = "2000.000001";
        var root = Message(sent, text, user: SmokeSlack.Owner);
        var reply = Message("2001.000001", data.Str("answer") + " " + marker, sent);
        var posted = new List<JsonElement>();
        if (step >= 1) Check(clock.Receive(wav.AsSpan(0, 16), 0, turn, sender).NextOffset == 16, "first chunk");
        if (step >= 2) Check(clock.Receive(wav.AsSpan(16), 16, turn, sender).Audio != null, "second chunk");
        if (step >= 3) Check(clock.Authorize(marker, turn, sender), "grant");
        if (step >= 4) posted.Add(root);
        if (step >= 5) Check(clock.RecordRoot(root, turn, sender), "sent timestamp");
        if (step >= 6) Check(clock.AcceptReply([reply], turn, sender), "reply");

        var takeover = Connect(clock, host == Host.Mac ? Host.Windows : Host.Mac);
        Check(takeover.Host != sender.Host && clock.Lookup(sender) == null, "new owner");
        Check(clock.Receive(wav, 0, turn, sender) == default, "stale transfer");
        foreach (var contender in new[] { sender, takeover })
        {
            Check(!clock.Authorize(marker, turn, contender), "no second send");
            Check(clock.Banner(update, contender) == null, "no duplicate notification");
        }
        if (clock.Lookup(takeover) is { } item)
        {
            Check(item.Turn == turn && item.Marker == marker && clock.Begin(wav.Length) == null, "read-only handoff");
            if (item.SentTs == null)
            {
                Check(!clock.RecordRoot(Message(sent, text), turn, takeover), "wrong root author");
                foreach (var post in posted) Check(clock.RecordRoot(post, turn, takeover), "recover missing receipt");
            }
            if (clock.Lookup(takeover)?.SentTs == sent)
            {
                Check(!clock.AcceptReply([
                    Message("1999.1", marker), Message("2001.1", marker + "e"),
                    Message("2001.1", "Wrong " + marker, "1999.1"),
                    Message("2001.1", "Wrong " + marker, user: SmokeSlack.Owner)
                ], turn, takeover), "old or unrelated answer");
                Check(!clock.AcceptReply([reply], turn, sender), "stale host");
                Check(clock.AcceptReply([reply], turn, takeover), "reply after switch");
                Check(!clock.AcceptReply([reply], turn, takeover), "one answer");
            }
        }
        Check(clock.Banner(reply, takeover) == null, "marked reply cannot be an update");
        Check(clock.Display.Unread == 1, "single banner");
        Check(posted.Count == cut.GetProperty("posts").GetInt32(), "post count");
        Check((clock.Lookup(takeover) == null ? clock.Display.Text : "LOOKUP") == cut.Str("result"), "result after " + steps[step]);
    }
}
