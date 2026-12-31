using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web;

namespace SmokeOS;

internal sealed record SlackNotice(string Id, string Text);

// Only the Windows user who signed in can decrypt this PC's separate Slack grant.
// No token import, export, synchronization, or bearer tokens on the command line.
internal sealed class SlackVault
{
#if WINDOWS
    private readonly string PathName;
    internal SlackVault(string file = "slack.dpapi") => PathName = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "smokeOS", file);

    internal byte[]? Read() => !File.Exists(PathName) ? null :
        ProtectedData.Unprotect(File.ReadAllBytes(PathName), null, DataProtectionScope.CurrentUser);

    internal void Save(byte[]? data)
    {
        if (data == null) { File.Delete(PathName); return; }
        byte[] encrypted = ProtectedData.Protect(data, null, DataProtectionScope.CurrentUser);
        Directory.CreateDirectory(Path.GetDirectoryName(PathName)!);
        string temporary = PathName + "." + Guid.NewGuid().ToString("N");
        try
        {
            File.WriteAllBytes(temporary, encrypted);
            File.Move(temporary, PathName, overwrite: true);
        }
        finally { File.Delete(temporary); }
    }
#else
    // The portable tests inject an in-memory vault and never touch a real user profile.
    internal byte[]? Read() => throw new PlatformNotSupportedException();
    internal void Save(byte[]? _) => throw new PlatformNotSupportedException();
#endif
}

internal sealed class SmokeSlack
{
    internal const string Channel = "C0D0BLGA8QH", Smoke = "U0D09EK1C4S", Owner = "U0D09CHBGF4";
    private const string ClientId = "13037978297728.13038075374016";
    private const string Redirect = "http://localhost:8765/oauth/callback";
    private const string Reconnect = "Sign in to Slack again on this PC.";
    private static readonly HttpClient Client = new(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false })
        { Timeout = TimeSpan.FromSeconds(15), MaxResponseContentBufferSize = 4 * 1024 * 1024 };

    private sealed class Grant
    {
        public required string Access { get; init; }
        public required string Refresh { get; init; }
        public required string Team { get; init; }
        public required DateTimeOffset RenewAt { get; init; }
    }

    private sealed class UncertainPost() : InvalidOperationException("Delivery uncertain. Check again without resending.");
    private sealed record InboxState(string Team, decimal Baseline, decimal Cursor, string[] Seen,
        string[] Questions, SlackNotice[] Unread, Turn? Pending);
    private readonly Action<byte[]?>? saveInbox;
    private readonly List<SlackNotice> unread = new();
    internal IReadOnlyList<SlackNotice> Unread => unread.ToArray();
    internal bool InboxSaved { get; private set; } = true;
    private sealed record Turn(string Marker, string? Timestamp, decimal Started);
    private static readonly Regex CredentialText = new(@"(?:xox[abepors]-|xoxe\.xox[abep]-)[A-Za-z0-9._-]+", RegexOptions.CultureInvariant);
    private static readonly Regex Completion = new(@"\bDONE\s+[0-9a-fA-F]{8}\b", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    private readonly HttpClient http;
    private readonly Action<byte[]?> save;
    private readonly SemaphoreSlim gate = new(1, 1);
    private readonly SemaphoreSlim asking = new(1, 1);
    private readonly Dictionary<string, DateTimeOffset> limitedUntil = new();
    private readonly HashSet<string> seen = new();
    private readonly Queue<string> questions = new();
    private volatile Grant? grant;
    private volatile Turn? pending, clockPending;
    private decimal baseline = Now(), cursor;
    private DateTimeOffset retryRenewal;

    public bool IsConnected => grant != null;
    public bool HasPending => pending != null;

#if WINDOWS
    public SmokeSlack() : this(Client, new SlackVault().Read, new SlackVault().Save,
        new SlackVault("inbox.dpapi").Read, new SlackVault("inbox.dpapi").Save) { }
#endif

    internal SmokeSlack(HttpClient http, Func<byte[]?> read, Action<byte[]?> save,
        Func<byte[]?>? readInbox = null, Action<byte[]?>? saveInbox = null)
    {
        this.http = http;
        this.save = save;
        try
        {
            if (read() is { } bytes)
            {
                try { grant = JsonSerializer.Deserialize<Grant>(bytes); }
                finally { CryptographicOperations.ZeroMemory(bytes); }
            }
        }
        catch (Exception e) when (e is CryptographicException or JsonException or IOException or UnauthorizedAccessException)
        { grant = null; }
        this.saveInbox=saveInbox;
        if (grant == null) return;
        try
        {
            if (readInbox?.Invoke() is not { } data) return;
            try
            {
                var snapshot = JsonSerializer.Deserialize<InboxState>(data);
                if (snapshot == null || snapshot.Team!=grant.Team || snapshot.Baseline<=0 ||
                    snapshot.Seen==null || snapshot.Questions==null || snapshot.Unread==null) return;
                baseline=snapshot.Baseline;
                cursor=snapshot.Cursor;
                seen.UnionWith(snapshot.Seen);
                foreach (var id in snapshot.Questions.TakeLast(80)) questions.Enqueue(id);
                unread.AddRange(snapshot.Unread.TakeLast(100));
                pending=snapshot.Pending;
            }
            finally { CryptographicOperations.ZeroMemory(data); }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or CryptographicException or JsonException)
        { InboxSaved=false; }
    }

    private void PersistInbox()
    {
        if (saveInbox==null) return;
        byte[]? data=null;
        try
        {
            if (grant!=null) data=JsonSerializer.SerializeToUtf8Bytes(new InboxState(
                grant.Team,baseline,cursor,seen.ToArray(),questions.ToArray(),unread.ToArray(),pending));
            saveInbox(data);
            InboxSaved=true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or CryptographicException)
        { InboxSaved=false; }
        finally { if (data!=null) CryptographicOperations.ZeroMemory(data); }
    }

    internal async Task MarkReadAsync()
    {
        await gate.WaitAsync();
        try { unread.Clear(); PersistInbox(); }
        finally { gate.Release(); }
    }

    private static decimal Now() => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000m;
    private static string Stamp(decimal value) => value.ToString("F6", CultureInfo.InvariantCulture);
    internal static decimal Timestamp(string? value) =>
        decimal.TryParse(value, NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out var n) ? n : 0;
    internal static string? Field(JsonElement json, string key) =>
        json.ValueKind == JsonValueKind.Object && json.TryGetProperty(key, out var child) &&
        child.ValueKind != JsonValueKind.Null ? child.ToString() : null;
    private static JsonElement Child(JsonElement json, string key) =>
        json.ValueKind == JsonValueKind.Object && json.TryGetProperty(key, out var child) ? child : default;
    private static bool Ok(JsonElement json) => Child(json, "ok").ValueKind == JsonValueKind.True;
    private static string Url64(byte[] value) => Convert.ToBase64String(value).TrimEnd('=').Replace('+', '-').Replace('/', '_');

    public async Task SignInAsync(CancellationToken ct = default)
    {
        string verifier = Url64(RandomNumberGenerator.GetBytes(32));
        string challenge = Url64(SHA256.HashData(Encoding.ASCII.GetBytes(verifier)));
        string state = Url64(RandomNumberGenerator.GetBytes(32));
        string url = "https://slack.com/oauth/v2/authorize?client_id=" + ClientId +
            "&user_scope=chat%3Awrite%2Cgroups%3Ahistory&redirect_uri=" + Uri.EscapeDataString(Redirect) +
            "&code_challenge_method=S256&code_challenge=" + challenge + "&state=" + state;
        string code;
        try
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeout.CancelAfter(TimeSpan.FromMinutes(5));
            using var server = new TcpListener(IPAddress.Loopback, 8765);
            server.Start(4);
            Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
            code = await ListenAsync(server, state, timeout.Token);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        { throw new InvalidOperationException("Slack sign-in timed out. Try again."); }
        catch (Exception e) when (e is SocketException or IOException or System.ComponentModel.Win32Exception)
        { throw new InvalidOperationException("Check the default browser and local callback port 8765."); }
        await ExchangeAsync(code, verifier, ct);
    }

    private static async Task<string> ListenAsync(TcpListener server, string state, CancellationToken ct)
    {
        while (true)
        {
            using var connection = await server.AcceptTcpClientAsync(ct);
            using var stream = connection.GetStream();
            using var limit = CancellationTokenSource.CreateLinkedTokenSource(ct);
            limit.CancelAfter(TimeSpan.FromSeconds(5));
            var buffer = new byte[8192];
            int count = 0;
            try
            {
                while (count < buffer.Length)
                {
                    int read = await stream.ReadAsync(buffer.AsMemory(count), limit.Token);
                    if (read == 0) break;
                    count += read;
                    if (buffer.AsSpan(0, count).IndexOf("\r\n\r\n"u8) >= 0) break;
                }
            }
            catch (OperationCanceledException) when (!ct.IsCancellationRequested) { continue; }
            string? code = ParseCallback(Encoding.ASCII.GetString(buffer, 0, count), state);
            var status = code == null ? "400 Bad Request" : "200 OK";
            var body = code == null ? "Invalid sign-in request." : "Return to smokeOS to finish Slack sign-in.";
            string reply = $"HTTP/1.1 {status}\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\n" +
                $"Content-Length: {body.Length}\r\nConnection: close\r\n\r\n{body}";
            await stream.WriteAsync(Encoding.ASCII.GetBytes(reply), ct);
            if (code == "") throw new InvalidOperationException("Slack sign-in was cancelled.");
            if (code != null) return code;
        }
    }

    internal static string? ParseCallback(string request, string state)
    {
        int end = request.IndexOf("\r\n\r\n", StringComparison.Ordinal);
        if (end < 0) return null;
        var lines = request[..end].Split("\r\n");
        var parts = lines[0].Split(' ');
        if (parts.Length != 3 || parts[0] != "GET" || !parts[1].StartsWith("/oauth/callback?", StringComparison.Ordinal)
            || !lines.Contains("Host: localhost:8765", StringComparer.OrdinalIgnoreCase)) return null;
        var args = HttpUtility.ParseQueryString(parts[1].Split('?', 2)[1]);
        return args["state"] != state ? null : args["error"] != null ? "" : args["code"];
    }

    internal async Task ExchangeAsync(string code, string verifier, CancellationToken ct)
    {
        await gate.WaitAsync(ct);
        try
        {
            var json = await Request("oauth.v2.access", new() { ["client_id"] = ClientId, ["redirect_uri"] = Redirect,
                ["code"] = code, ["code_verifier"] = verifier }, null, ct);
            var next = ParseGrant(json, null);
            var identity = await Request("auth.test", new(), next.Access, ct);
            if (!Ok(identity) || Field(identity, "user_id") != Owner || Field(identity, "team_id") != next.Team)
                throw new InvalidOperationException("Use the original smokeOS account and workspace.");
            var history = await Request("conversations.history", new() { ["channel"] = Channel, ["limit"] = "1" }, next.Access, ct);
            if (!Ok(history)) throw new InvalidOperationException("Check access to #smokeos-test before signing in again.");
            Store(next);
            ResetInbox();
        }
        finally { gate.Release(); }
    }

    public async Task SignOutAsync()
    {
        await gate.WaitAsync();
        try { Store(null); }
        finally { gate.Release(); }
    }

    private void ResetInbox()
    {
        pending = clockPending = null;
        seen.Clear();
        questions.Clear();
        baseline = Now();
        cursor = 0;
        unread.Clear();
        PersistInbox();
    }

    private void Store(Grant? next)
    {
        byte[]? bytes = next == null ? null : JsonSerializer.SerializeToUtf8Bytes(next);
        try { save(bytes); }
        catch (Exception e) when (e is IOException or CryptographicException or UnauthorizedAccessException)
        { throw new InvalidOperationException("Could not update the protected Slack sign-in on this PC."); }
        finally { if (bytes != null) CryptographicOperations.ZeroMemory(bytes); }
        grant = next;
        if (next==null) ResetInbox();
        retryRenewal = default;
    }

    private static Grant ParseGrant(JsonElement json, Grant? previous)
    {
        var user = Child(json, "authed_user");
        string? Pick(string key) => Field(user, key) ?? Field(json, key);
        var access = Pick("access_token");
        var refresh = Pick("refresh_token");
        var team = Field(Child(json, "team"), "id") ?? previous?.Team;
        var scope = Pick("scope")?.Split([',', ' '], StringSplitOptions.RemoveEmptyEntries);
        if (!Ok(json) || string.IsNullOrEmpty(access) || string.IsNullOrEmpty(refresh) ||
            string.IsNullOrEmpty(team) || (previous != null && team != previous.Team) ||
            !(access.StartsWith("xoxp-", StringComparison.Ordinal) || access.StartsWith("xoxe.xoxp-", StringComparison.Ordinal)) ||
            (Field(user, "id") ?? Field(json, "user_id") ?? Owner) != Owner ||
            (scope == null ? previous == null : !scope.Contains("chat:write") || !scope.Contains("groups:history")))
            throw new InvalidOperationException("Check the Slack account, channel permissions and token rotation settings.");
        int seconds = int.TryParse(Pick("expires_in"), out int duration) && duration > 0 ? duration : 43200;
        return new Grant { Access = access, Refresh = refresh, Team = team,
            RenewAt = DateTimeOffset.UtcNow.AddSeconds(Math.Clamp(seconds - 300, 0, 7 * 86400)) };
    }

    // The same gate serializes credentials, refresh, posts and read checkpoints.
    // No lock is held while waiting for a human or between reply polls.
    // No write operation here. Repeat these checks independently after normal renewal.
    public async Task<string> CheckAccessAsync(CancellationToken ct = default)
    {
        await gate.WaitAsync(ct);
        try
        {
            var identity = await Authorized("auth.test", new(), ct);
            if (Field(identity, "user_id") != Owner || Field(identity, "team_id") != grant!.Team)
                throw new InvalidOperationException("Check your Slack account and workspace.");
            await Authorized("conversations.history", new() { ["channel"] = Channel, ["limit"] = "1" }, ct);
            return grant.Team;
        }
        finally { gate.Release(); }
    }

    public async Task MaintainAsync(CancellationToken ct = default)
    {
        await gate.WaitAsync(ct);
        try { if (grant != null) await RenewIfNeeded(false, ct); }
        finally { gate.Release(); }
    }

    private async Task RenewIfNeeded(bool force, CancellationToken ct)
    {
        var current = grant ?? throw new InvalidOperationException(Reconnect);
        if (!force && current.RenewAt > DateTimeOffset.UtcNow) return;
        if (DateTimeOffset.UtcNow < retryRenewal)
            throw new InvalidOperationException("Waiting to retry Slack renewal.");
        retryRenewal = DateTimeOffset.UtcNow.AddSeconds(30);
        ct.ThrowIfCancellationRequested();
        // Once started, finish saving the new credential even if the user stops waiting.
        var json = await Request("oauth.v2.access", new() { ["client_id"] = ClientId,
            ["grant_type"] = "refresh_token", ["refresh_token"] = current.Refresh }, null, CancellationToken.None);
        if (Field(json, "error") is "invalid_grant" or "token_expired" or "invalid_refresh_token" or "invalid_auth" or "token_revoked")
        {
            Store(null);
            throw new InvalidOperationException(Reconnect);
        }
        Store(ParseGrant(json, current));
    }

    private async Task<JsonElement> Authorized(string method, Dictionary<string,string> fields, CancellationToken ct)
    {
        await RenewIfNeeded(false, ct);
        var result = await Request(method, fields, grant!.Access, ct);
        // Retry only after an explicit rejection of the expired token, never on an ambiguous send.
        if (!Ok(result) && Field(result, "error") == "token_expired")
        {
            await RenewIfNeeded(true, ct);
            result = await Request(method, fields, grant!.Access, ct);
        }
        if (Ok(result)) return result;
        if (method == "chat.postMessage" && (Child(result, "ok").ValueKind != JsonValueKind.False ||
            string.IsNullOrEmpty(Field(result, "error")))) throw new UncertainPost();
        if (Field(result, "error") is "invalid_auth" or "token_revoked" or "account_inactive")
        {
            Store(null);
            throw new InvalidOperationException(Reconnect);
        }
        if (method == "conversations.replies" && Field(result, "error") == "thread_not_found") return result;
        throw new InvalidOperationException("Slack rejected the request. Check access to #smokeos-test.");
    }

    private async Task<JsonElement> Request(string method, Dictionary<string,string> fields, string? token, CancellationToken ct)
    {
        if (limitedUntil.TryGetValue(method, out var until) && until > DateTimeOffset.UtcNow)
            throw new InvalidOperationException("Slack requested a pause. Try again later.");
        bool read = method.StartsWith("conversations.", StringComparison.Ordinal);
        string url = "https://slack.com/api/" + method;
        using var form = new FormUrlEncodedContent(fields);
        if (read) url += "?" + await form.ReadAsStringAsync(ct);
        using var req = new HttpRequestMessage(read ? HttpMethod.Get : HttpMethod.Post, url);
        if (!read) req.Content = form;
        if (token != null) req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        try
        {
            using var response = await http.SendAsync(req, ct);
            if (response.StatusCode == HttpStatusCode.TooManyRequests)
            {
                limitedUntil[method] = DateTimeOffset.UtcNow + (response.Headers.RetryAfter?.Delta ?? TimeSpan.FromMinutes(1));
                throw new InvalidOperationException("Slack requested a pause. Try again later.");
            }
            response.EnsureSuccessStatusCode();
            return JsonSerializer.Deserialize<JsonElement>(await response.Content.ReadAsByteArrayAsync(ct));
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { throw; }
        catch (Exception e) when (e is OperationCanceledException or HttpRequestException or IOException or JsonException)
        {
            if (method == "chat.postMessage") throw new UncertainPost();
            throw new InvalidOperationException("Slack is temporarily unavailable. Check your internet connection.");
        }
    }

    public Task<string> AskAsync(string question, CancellationToken ct = default)
    {
        question = question.Trim();
        if (question.Length is 0 or > 500)
            throw new InvalidOperationException("Enter a question of 1–500 characters.");
        if (CredentialText.IsMatch(question))
            throw new InvalidOperationException("Remove credentials before sending a question.");
        return WaitForAnswer(question, ct);
    }

    public Task<string> CheckAgainAsync(CancellationToken ct = default) => WaitForAnswer(null, ct);

    // Only a BLE grant or an accepted, authenticated home WAV may supply a transcript.
    // A Q from the clock is a lookup and cannot take the chat.postMessage branch.
    internal Task<string> ClockAsync(string id, string? transcript, string? root, Action<string> accepted, CancellationToken ct)
    {
        if (!Regex.IsMatch(id, @"\A[a-f0-9]{16}\z") ||
            (root != null && !Regex.IsMatch(root, @"\A[0-9]{1,15}\.[0-9]{1,8}\z")))
            throw new InvalidOperationException("Invalid clock turn.");
        if (transcript != null && (transcript.Trim().Length is 0 or > 500 || CredentialText.IsMatch(transcript)))
            throw new InvalidOperationException("Check the transcript on the PC.");
        return WaitForAnswer(transcript?.Trim(), ct, "DONE " + id[..8], root, accepted);
    }

    private async Task<string> WaitForAnswer(string? question, CancellationToken ct,
        string? clockMarker = null, string? rootTimestamp = null, Action<string>? accepted = null)
    {
        if (!await asking.WaitAsync(0, ct)) throw new InvalidOperationException("A question is already in progress.");
        try
        {
            bool clock = clockMarker != null;
            Turn? Current() => clock ? clockPending : pending;
            void Set(Turn? t)
            {
                if (clock) clockPending = t; else pending = t;
                PersistInbox();
            }
            Turn Remember(Turn t, string timestamp)
            {
                questions.Enqueue(timestamp);
                if (questions.Count > 80) questions.Dequeue();
                var result = t with { Timestamp = timestamp };
                Set(result);
                return result;
            }
            Turn turn;
            await gate.WaitAsync(ct);
            try
            {
                if (question != null)
                {
                    await RenewIfNeeded(false, ct);
                    string marker = clockMarker ?? "DONE " + Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(4));
                    turn = new Turn(marker, null, Now() - 180);
                    // If the process exits while the receipt is in flight, next launch may
                    // only search for this marker. Never store or resubmit the question.
                    if (!clock) Set(turn);
                    try
                    {
                        var post = await Authorized("chat.postMessage", new() { ["channel"] = Channel,
                            ["text"] = $"<@{Smoke}> {question} End your reply with {marker}" }, ct);
                        var ts = Field(post, "ts");
                        if (Timestamp(ts) <= 0 || Field(post, "channel") != Channel) throw new UncertainPost();
                        turn = Remember(turn, ts!);
                        accepted?.Invoke(ts!);
                    }
                    catch (Exception e) when (e is UncertainPost or OperationCanceledException)
                    {
                        if (grant != null) Set(turn);
                        if (!clock || e is OperationCanceledException) throw;
                        // A lost receipt on a clock turn goes directly to read-only lookup.
                    }
                    catch { Set(null); throw; }
                }
                else if (clockMarker != null)
                {
                    turn = new Turn(clockMarker, null, Now() - 600);
                    Set(turn);
                    if (rootTimestamp != null) turn = Remember(turn, rootTimestamp);
                }
                else turn = pending ?? throw new InvalidOperationException("No question to check.");
            }
            finally { gate.Release(); }

            var elapsed = Stopwatch.StartNew();
            while (elapsed.Elapsed < TimeSpan.FromSeconds(90))
            {
                await gate.WaitAsync(ct);
                try
                {
                    if (Current() != turn) throw new InvalidOperationException("Slack connection changed.");
                    if (turn.Timestamp == null)
                    {
                        // The PC may have lost the receipt after Slack accepted the message.
                        var roots = await Messages(null, Stamp(turn.Started), ct);
                        foreach (var root in roots)
                        {
                            var ts = Field(root, "ts");
                            if (Timestamp(ts) > turn.Started && IsRoot(root, turn.Marker))
                            {
                                turn = Remember(turn, ts!);
                                break;
                            }
                        }
                    }
                    if (turn.Timestamp is string sent)
                    {
                        string? answer = Match(await Messages(sent, sent, ct), sent, turn.Marker)
                            ?? Match(await Messages(null, sent, ct), sent, turn.Marker);
                        if (answer != null) { Set(null); return answer; }
                    }
                }
                finally { gate.Release(); }
                await Task.Delay(TimeSpan.FromSeconds(3), ct);
            }
            throw new InvalidOperationException("No reply yet. Check again without resending.");
        }
        finally { asking.Release(); }
    }

    internal static bool IsRoot(JsonElement root, string marker)
    {
        string text = Field(root, "text") ?? "";
        string? ts = Field(root, "ts");
        return Field(root, "user") == Owner && Timestamp(ts) > 0 &&
               (Field(root, "thread_ts") ?? ts) == ts &&
               text.StartsWith($"<@{Smoke}> ", StringComparison.Ordinal) &&
               text.EndsWith(" End your reply with " + marker, StringComparison.Ordinal);
    }

    internal static SlackNotice? UpdateMessage(JsonElement message, Queue<string> questions)
    {
        var ts = Field(message, "ts") ?? "";
        var text = Field(message, "text")?.Trim() ?? "";
        var thread = Field(message, "thread_ts");
        if (Timestamp(ts) <= 0 || Field(message, "user") != Smoke || text.Length == 0 ||
            Completion.IsMatch(text) || (thread != null && thread != ts && questions.Contains(thread))) return null;
        return new SlackNotice(ts, CredentialText.Replace(text, "[redacted]"));
    }

    internal static string? Match(IEnumerable<JsonElement> messages, string sent, string marker)
    {
        foreach (var msg in messages.OrderBy(m => Timestamp(Field(m, "ts"))))
        {
            var text = Field(msg, "text") ?? "";
            var id = Field(msg, "ts");
            var thread = Field(msg, "thread_ts");
            if (Field(msg, "user") != Smoke || Timestamp(id) <= Timestamp(sent) ||
                (thread != null && thread != sent && thread != id) ||
                !Regex.IsMatch(text, @"\b" + Regex.Escape(marker) + @"\b")) continue;
            string answer = text.Replace(marker, "").Replace($"<@{Smoke}>", "").Trim();
            if (answer.Length > 0) return CredentialText.Replace(answer, "[redacted]");
        }
        return null;
    }

    private async Task<List<JsonElement>> Messages(string? thread, string oldest, CancellationToken ct)
    {
        var fields = new Dictionary<string,string> { ["channel"] = Channel, ["oldest"] = oldest, ["limit"] = "100" };
        if (thread != null) fields["ts"] = thread;
        var result = new List<JsonElement>();
        for (int page = 0; page < 10; page++)
        {
            var response = await Authorized(thread == null ? "conversations.history" : "conversations.replies", fields, ct);
            var messages = Child(response, "messages");
            if (messages.ValueKind == JsonValueKind.Array) result.AddRange(messages.EnumerateArray());
            var next = Field(Child(response, "response_metadata"), "next_cursor");
            if (string.IsNullOrEmpty(next)) return result;
            fields["cursor"] = next;
        }
        throw new InvalidOperationException("Slack returned too many messages in one check.");
    }

    public async Task<IReadOnlyList<SlackNotice>> PollAsync(CancellationToken ct = default)
    {
        await gate.WaitAsync(ct);
        try
        {
            var updates = new List<SlackNotice>();
            var messages = await Messages(null, Stamp(Math.Max(baseline, cursor - 180)), ct);
            decimal previousCursor = cursor;
            bool changed = false;
            // Learn question roots from the other computer before classifying replies.
            foreach (var root in messages)
            {
                var text = Field(root,"text") ?? "";
                if (text.Length<13 || !Completion.IsMatch(text[^13..]) ||
                    !IsRoot(root,text[^13..]) || Field(root,"ts") is not string id || questions.Contains(id)) continue;
                questions.Enqueue(id);
                if (questions.Count>80) questions.Dequeue();
                changed = true;
            }
            foreach (var message in messages.OrderBy(m => Timestamp(Field(m, "ts"))))
            {
                var ts = Field(message, "ts") ?? "";
                decimal stamp = Timestamp(ts);
                if (stamp <= baseline || stamp < cursor - 180) continue;
                cursor = Math.Max(stamp, cursor);
                var notice = UpdateMessage(message, questions);
                if (notice != null && seen.Add(ts)) updates.Add(notice);
            }
            seen.RemoveWhere(ts => Timestamp(ts) < cursor - 180);
            unread.AddRange(updates);
            if (unread.Count>100) unread.RemoveRange(0,unread.Count-100);
            if (changed || previousCursor!=cursor || updates.Count>0 || !InboxSaved) PersistInbox();
            return updates;
        }
        finally { gate.Release(); }
    }
}
