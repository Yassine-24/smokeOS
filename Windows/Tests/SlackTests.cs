using System.Globalization;
using System.Net;
using System.Text.Json;
using System.Web;

namespace SmokeOS;

// No browser, network, file system credentials, Slack workspace, or Windows runtime required.
internal static partial class SlackTests
{
    private static int assertions;
    private static void Check(bool result, string name)
    {
        if (!result) throw new Exception("Failed: " + name);
        assertions++;
    }

    private static async Task Fails(Func<Task> action, string reason)
    {
        try { await action(); }
        catch (InvalidOperationException e)
        {
            Check(e.Message.Contains(reason, StringComparison.OrdinalIgnoreCase), "safe error " + reason);
            Check(!e.Message.Contains("xox") && !e.Message.Contains("secret"), "error contains no credential");
            return;
        }
        throw new Exception("Expected rejection: " + reason);
    }

    public static async Task Main()
    {
        await RunAsync();
        await LinkTests();
        await HomeTests();
        await RestartTests();
        HandoffTests.Run();
        PanelTests.Run();
    }

    private static async Task RestartTests()
    {
        using var backend = new FakeSlack();
        using var http = new HttpClient(backend);
        byte[]? grant = null, snapshot = null;
        SmokeSlack Open() => new(http,()=>grant?.ToArray(),data=>grant=data?.ToArray(),
            ()=>snapshot?.ToArray(),data=>snapshot=data?.ToArray());
        var first = Open();
        await first.ExchangeAsync("code","challenge",default);
        backend.Seed("1234abcd55667788");
        backend.WithUpdates = true;
        var updates = await first.PollAsync();
        Check(updates.Count==1 && updates[0].Text=="One new","other host thread excluded");
        var pc = Open();
        Check(pc.Unread.Count==1 && (await pc.PollAsync()).Count==0,"reload without duplicate alerts");
        await pc.MarkReadAsync();
        Check(Open().Unread.Count==0 && (await Open().PollAsync()).Count==0,"read state survives restart");
        backend.LoseReceipt=true;
        await Fails(()=>pc.AskAsync("Name one planet"),"uncertain");
        var resumed=Open();
        Check(resumed.HasPending && await resumed.CheckAgainAsync()=="Neptune." && backend.Posts==1,
              "restart recovery is read-only");
        Check(!Open().HasPending,"answered question retired");
        await resumed.SignOutAsync();
        Check(grant==null && snapshot==null,"forget removes both protected files");
        Console.WriteLine("Restart, cross-host thread filtering, read state and lost receipt recovery passed.");
    }

    public static async Task RunAsync()
    {
        string state = Guid.NewGuid().ToString("N");
        string callback = $"GET /oauth/callback?code=accepted&state={state} HTTP/1.1\r\nHost: localhost:8765\r\n\r\n";
        Check(SmokeSlack.ParseCallback(callback, state) == "accepted", "local callback");
        Check(SmokeSlack.ParseCallback(callback, "different") == null, "state mismatch");
        Check(SmokeSlack.ParseCallback(callback.Replace("localhost", "remote"), state) == null, "host mismatch");
        Check(SmokeSlack.ParseCallback(callback.Replace("callback", "wrong"), state) == null, "path mismatch");

        using var backend = new FakeSlack();
        using var http = new HttpClient(backend);
        byte[]? saved = null;
        SmokeSlack Client() => new(http, () => saved?.ToArray(), bytes => saved = bytes?.ToArray());
        var pc = Client();
        Check(!pc.IsConnected, "starts signed out");
        await Fails(() => pc.AskAsync("test"), "sign in");
        Check(backend.Calls == 0, "offline by default");
        backend.WrongWorkspace = true;
        await Fails(() => pc.ExchangeAsync("code", "challenge", default), "workspace");
        Check(saved == null, "rejected account never saved");
        backend.WrongWorkspace = false;
        backend.WrongOwner = true;
        await Fails(() => pc.ExchangeAsync("code", "challenge", default), "account");
        backend.WrongOwner = false;
        backend.MissingScope = true;
        await Fails(() => pc.ExchangeAsync("code", "challenge", default), "permissions");
        backend.MissingScope = false;

        backend.IssueExpiringCredential = true;
        await pc.ExchangeAsync("code", "challenge", default);
        Check(pc.IsConnected && saved != null, "account verified and saved");
        Check(backend.Posts == 0, "sign-in cannot post");
        backend.IssueExpiringCredential = false;
        await Task.WhenAll(Enumerable.Range(0, 10).Select(_ => pc.MaintainAsync()));
        Check(backend.Renewals == 1, "concurrent refreshes coalesced");

        pc = Client();
        Check(pc.IsConnected, "reload saved credential");
        Check(await pc.AskAsync("Name one planet") == "Neptune.", "thread match");
        Check(backend.Posts == 1 && !pc.HasPending, "one post");
        backend.HistoryOnly = true;
        Check(await pc.AskAsync("Name one planet") == "Neptune.", "channel fallback");
        backend.HistoryOnly = false;
        backend.RejectExpiredOnce = true;
        Check(await pc.AskAsync("Name one planet") == "Neptune.", "explicit expiry recovery");
        Check(backend.Posts == 3 && backend.Renewals == 2, "renew once without duplicate");
        backend.LoseReceipt = true;
        await Fails(() => pc.AskAsync("Name one planet"), "uncertain");
        Check(pc.HasPending && backend.Posts == 4, "uncertain delivery still recoverable");
        Check(await pc.CheckAgainAsync() == "Neptune." && backend.Posts == 4, "read-only lost receipt recovery");
        await Fails(() => pc.CheckAgainAsync(), "No question");
        await Fails(() => pc.AskAsync("xoxp-" + Guid.NewGuid().ToString("N")), "credentials");
        await Fails(() => pc.AskAsync("  "), "Enter");
        await Fails(() => pc.AskAsync(new string('a', 501)), "Enter");

        backend.WithUpdates = true;
        var notices = await pc.PollAsync();
        Check(notices.Count == 1 && notices[0].Text == "One new", "unmarked Smoke updates only");
        Check((await pc.PollAsync()).Count == 0, "duplicate update suppressed");
        backend.WithUpdates = false;
        backend.DelaySend = true;
        var first = pc.AskAsync("Name one planet");
        await backend.Sending.Task.WaitAsync(TimeSpan.FromSeconds(5));
        await Fails(() => pc.AskAsync("Name one planet"), "in progress");
        backend.Release.SetResult();
        Check(await first == "Neptune." && backend.Posts == 5, "one concurrent sender");

        backend.RejectExpiredOnce = true;
        backend.RejectRenewal = true;
        await Fails(() => pc.AskAsync("Name one planet"), "sign in");
        Check(!pc.IsConnected && !pc.HasPending && saved == null && backend.Posts == 5, "reconnect after permanent rejection");
        backend.RejectRenewal = false;
        await pc.ExchangeAsync("code", "challenge", default);
        backend.NoStatus = true;
        await Fails(() => pc.AskAsync("Name one planet"), "uncertain");
        Check(pc.HasPending && backend.Posts == 6, "unrecognized receipt stays recoverable");
        Check(await pc.CheckAgainAsync() == "Neptune." && backend.Posts == 6, "recover without repost");
        backend.RateLimit = true;
        await Fails(() => pc.AskAsync("Name one planet"), "pause");
        int callsAfterLimit = backend.Calls;
        await Fails(() => pc.AskAsync("Name one planet"), "pause");
        Check(backend.Calls == callsAfterLimit && !pc.HasPending, "rate limit blocks duplicate traffic");
        await pc.SignOutAsync();
        Check(!Client().IsConnected && !pc.HasPending, "clear local authorization");
        Console.WriteLine($"Windows smokeOS Slack checks passed ({assertions} assertions, mock HTTP only).");
    }

    private sealed class FakeSlack : HttpMessageHandler
    {
        internal bool WrongOwner, WrongWorkspace, MissingScope, IssueExpiringCredential;
        internal bool NoStatus, RateLimit, HistoryOnly, RejectExpiredOnce, LoseReceipt, WithUpdates, DelaySend, RejectRenewal;
        internal readonly TaskCompletionSource Sending = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly TaskCompletionSource Release = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal int Calls, Posts, Renewals;
        internal bool Matches(string turn,string ts) => marker=="DONE "+turn[..8] && ts==Ts(0);
        internal void Seed(string turn) { marker = "DONE " + turn[..8]; text = $"<@{SmokeSlack.Smoke}> Name one planet End your reply with {marker}"; }
        private string access = "", refresh = "", marker = "", text = "";
        private readonly decimal stamp = DateTimeOffset.UtcNow.ToUnixTimeSeconds() + 15;
        private string Ts(int offset) => (stamp + offset).ToString("F6", CultureInfo.InvariantCulture);
        private static HttpResponseMessage Ok(object value) => new(HttpStatusCode.OK)
            { Content = new StringContent(JsonSerializer.Serialize(value)) };

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage req, CancellationToken ct)
        {
            Calls++;
            var uri = req.RequestUri!;
            Check(uri.Host == "slack.com" && uri.Scheme == "https" && !uri.Query.Contains("token"), "URL restricted");
            var method = uri.Segments.Last();
            var form = HttpUtility.ParseQueryString(req.Content == null ? uri.Query : await req.Content.ReadAsStringAsync(ct));
            if (method == "oauth.v2.access")
            {
                Check(req.Method == HttpMethod.Post && form["client_secret"] == null, "public PKCE");
                if (form["grant_type"] == "refresh_token")
                {
                    Renewals++;
                    Check(form["refresh_token"] == refresh, "current refresh credential");
                    if (RejectRenewal) return Ok(new { ok = false, error = "invalid_refresh_token" });
                }
                else Check(form["code_verifier"] == "challenge" && form["code"] == "code", "PKCE exchange");
                access = "xoxe.xoxp-" + Guid.NewGuid().ToString("N");
                refresh = Guid.NewGuid().ToString("N");
                var user = new { access_token = access, refresh_token = refresh,
                    scope = MissingScope ? "chat:write" : "groups:history,chat:write",
                    expires_in = IssueExpiringCredential ? 5 : 43200 };
                if (form["grant_type"] != null)
                {
                    await Task.Yield();
                    return Ok(new { ok = true, user.access_token, user.refresh_token, user.expires_in });
                }
                return Ok(new { ok = true, team = new { id = "team" }, authed_user = user });
            }
            Check(req.Headers.Authorization?.Parameter == access, "latest credential");
            if (method == "auth.test") return Ok(new { ok = true, user_id = WrongOwner ? "other" : SmokeSlack.Owner,
                team_id = WrongWorkspace ? "other" : "team" });
            Check(form["channel"] == SmokeSlack.Channel, "only smokeOS channel");
            if (method == "chat.postMessage")
            {
                if (RateLimit) return new HttpResponseMessage(HttpStatusCode.TooManyRequests);
                if (RejectExpiredOnce) { RejectExpiredOnce = false; return Ok(new { ok = false, error = "token_expired" }); }
                if (DelaySend) { DelaySend = false; Sending.SetResult(); await Release.Task.WaitAsync(ct); }
                Posts++;
                text = form["text"]!;
                var previous = marker;
                marker = text[^13..];
                Check(marker != previous && System.Text.RegularExpressions.Regex.IsMatch(marker, "^DONE [a-f0-9]{8}$"), "fresh marker");
                Check(text == $"<@{SmokeSlack.Smoke}> Name one planet End your reply with {marker}", "question format");
                if (NoStatus) { NoStatus = false; return Ok(new { }); }
                if (LoseReceipt) { LoseReceipt = false; throw new HttpRequestException("secret " + access); }
                return Ok(new { ok = true, channel = SmokeSlack.Channel, ts = Ts(0) });
            }
            Check(req.Method == HttpMethod.Get && method is "conversations.history" or "conversations.replies", "read methods only");
            if (marker == "") return Ok(new { ok = true, messages = Array.Empty<string>() });
            var messages = new List<object>
            {
                new { user = SmokeSlack.Owner, text, ts = Ts(0) },
                new { user = SmokeSlack.Smoke, text = "Old " + marker, ts = Ts(-1) },
                new { user = SmokeSlack.Smoke, text = "Wrong thread " + marker, ts = Ts(1), thread_ts = Ts(-2) },
                new { user = "other", text = "Wrong user " + marker, ts = Ts(1) },
                new { user = SmokeSlack.Smoke, text = "Other bridge DONE deCAFBad", ts = Ts(1) },
            };
            if (method == "conversations.history" || !HistoryOnly)
                messages.Add(new { user = SmokeSlack.Smoke, text = "Neptune. " + marker, bot_id = "mock", ts = Ts(2) });
            if (WithUpdates)
            {
                messages.Add(new { user = SmokeSlack.Smoke, text = "Non-answer", thread_ts = Ts(0), ts = Ts(3) });
                messages.Add(new { user = SmokeSlack.Smoke, text = "One new", ts = Ts(4) });
            }
            return Ok(new { ok = true, messages });
        }
    }
}
