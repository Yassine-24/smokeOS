using System.Diagnostics;
using System.Text;

namespace SmokeOS;
internal static partial class SlackTests
{
    private sealed class Pipe(string name, string args = "") : IDisposable
    {
        readonly Process app = Process.Start(new ProcessStartInfo(name, args)
            { RedirectStandardInput = true, RedirectStandardOutput = true, UseShellExecute = false })!;
        internal string Step(string line)
        {
            app.StandardInput.WriteLine(line);
            return app.StandardOutput.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(3)).GetAwaiter().GetResult()!.Trim();
        }
        public void Dispose()
        {
            app.StandardInput.Close();
            if (!app.WaitForExit(2000)) app.Kill();
            app.Dispose();
        }
    }

    private static async Task LinkTests()
    {
        using var server = new FakeSlack { IssueExpiringCredential = true };
        using var otherServer = new FakeSlack { IssueExpiringCredential = true };
        using var http = new HttpClient(server);
        using var otherHttp = new HttpClient(otherServer);
        byte[]? one = null, two = null;
        var pc = new SmokeSlack(http, () => one, b => one = b?.ToArray());
        var other = new SmokeSlack(otherHttp, () => two, b => two = b?.ToArray());
        await pc.ExchangeAsync("code","challenge",default);
        await other.ExchangeAsync("code","challenge",default);
        server.IssueExpiringCredential = otherServer.IssueExpiringCredential = false;
        await pc.CheckAccessAsync();
        await other.CheckAccessAsync();
        Check(server.Renewals == 1 && otherServer.Renewals == 1 && !one!.SequenceEqual(two!), "separate renewals");
        otherServer.RejectExpiredOnce = otherServer.RejectRenewal = true;
        await Fails(() => other.AskAsync("Name one planet"),"sign in");
        await pc.CheckAccessAsync();
        Check(pc.IsConnected && !other.IsConnected && server.Posts + otherServer.Posts == 0, "isolated revocation");
        Console.WriteLine("Independent mock sign-ins and no-post diagnostics passed.");
        if (Environment.GetEnvironmentVariable("SMOKEOS_CLOCK_TEST") is not string path) return;
        using var clock = new Pipe(path+"-peripheral");
        using var mac = new Pipe(path+"-mac");
        Check(clock.Step("start") == "blocked","no host");
        var writes = new Queue<byte[]>();
        int decoded = 0;
        using var session = new ClockSession(Enumerable.Repeat((byte)2,32).ToArray(), true, writes.Enqueue,
            (clip,_) => { decoded++; Check(clip.Length == 3116 && clip[44..].All(b=>b=='x'),"full WAV");
                return Task.FromResult("Name one planet"); }, pc, _=>{}, _=>{}, default);
        void Drive(string messages = "")
        {
            for (int step = 0; step < 100; step++)
            {
                foreach (string entry in messages.Split(' ',StringSplitOptions.RemoveEmptyEntries))
                    session.Packet(Convert.FromHexString(entry));
                if (!writes.TryDequeue(out var next)) return;
                messages = clock.Step(Convert.ToHexString(next));
            }
            throw new Exception("clock loop");
        }
        session.Begin();
        Drive();
        Check(!session.Active,"PC waits for simultaneous Mac");
        var macProof = mac.Step(clock.Step(mac.Step("hello")));
        Check(clock.Step(macProof[..^2]+(macProof.EndsWith("00")?"ff":"00"))=="","invalid proof ignored");
        Check(mac.Step(clock.Step(macProof))=="active","Mac preferred");
        Check(clock.Step(macProof)=="","stale heartbeat ignored");
        var frames = new Queue<string>(clock.Step("start").Split(' ').Skip(1));
        string grant = "";
        while (frames.TryDequeue(out var frame))
        {
            string output = mac.Step(frame);
            if (output.StartsWith("grant ")) { grant = output[6..]; break; }
            foreach (string packet in output.Split(' ',StringSplitOptions.RemoveEmptyEntries))
                foreach (var response in clock.Step(packet).Split(' ',StringSplitOptions.RemoveEmptyEntries))
                    frames.Enqueue(response);
        }
        Check(grant.Length == 16,"Mac granted one send");
        server.Seed(grant);
        Drive(clock.Step("+5000"));
        session.Heartbeat(); Drive();
        Drive(clock.Step("+4000"));
        Check(clock.Step("event") == "FNeptune." && server.Posts == 0 && decoded==0,"lookup only after lost Mac receipt");
        session.Heartbeat(); Drive();
        Check(session.Active && clock.Step("ready")=="W","PC takeover");
        Check(clock.Step(macProof)=="","expired Mac rejected");
        session.Notice(new("1.1","Hello")); session.Notice(new("1.1","Hello")); Drive();
        Check(clock.Step("event")=="NHello" && clock.Step("event")=="","one banner");
        server.LoseReceipt = true;
        var batch = clock.Step("start").Split(' ');
        Drive(string.Join(' ', batch.Skip(2))); // drop first chunk
        Check(decoded==0 && server.Posts==0,"incomplete audio never sent");
        Drive(clock.Step("+901"));
        Check(clock.Step("event")=="FNeptune." && server.Posts == 1 && decoded==1 && !pc.HasPending,
              "recover transfer and receipt exactly once");
        using var demo = new Pipe(path+"-peripheral","demo");
        void TryDemo(byte secret, bool live, bool paired)
        {
            var packets = new Queue<byte[]>();
            using var local = new ClockSession(Enumerable.Repeat(secret,32).ToArray(),live,packets.Enqueue,
                (_,_)=>Task.FromResult("demo voice"),pc,_=>{},_=>{},default);
            void SendAll(string input = "")
            {
                for (int i=0;i<30;i++)
                {
                    foreach (var entry in input.Split(' ',StringSplitOptions.RemoveEmptyEntries))
                        local.Packet(Convert.FromHexString(entry));
                    if (!packets.TryDequeue(out var p)) return;
                    input = demo.Step(Convert.ToHexString(p));
                }
                throw new Exception("demo loop");
            }
            local.Begin();
            SendAll();
            SendAll(demo.Step("+2000"));
            local.Heartbeat(); SendAll();
            Check(local.Active==paired,"demo rejects wrong key and mismatched live mode");
            if (!paired) { Check(demo.Step("start")=="blocked","unpaired host cannot ask"); return; }
            var before = server.Calls;
            SendAll(demo.Step("start")[3..]);
            Check(demo.Step("event")=="FDemo. I heard demo voice" && server.Calls==before,"demo stays local");
        }
        TryDemo(3,false,false);
        TryDemo(2,true,false);
        TryDemo(2,false,true);
        Console.WriteLine("Swift, C++ and Windows clock exchange passed with mock Slack.");
    }
}
