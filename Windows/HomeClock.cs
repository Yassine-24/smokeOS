using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace SmokeOS;

// Stock AWTRIX at home only. One interface, one peer and one request per connection.
// All state transitions run on the UI synchronization context.
internal sealed class HomeClock : IDisposable
{
    private readonly TcpListener listener;
    private readonly IPAddress peer;
    private readonly byte[] auth;
    private readonly CancellationTokenSource lifetime = new();
    private readonly Func<bool> live, ready, busy;
    private readonly Func<byte[], CancellationToken, Task<string>> decode;
    private readonly SmokeSlack slack;
    private readonly Action<string> display, status;
    private readonly Queue<byte[]> recent;
    private int connections;
    private string state = "idle", text = "", turn = "", notice = "";
    private int unread, seq = RandomNumberGenerator.GetInt32(1,1_000_000_000);
    internal int Port => ((IPEndPoint)listener.LocalEndpoint).Port;
    internal string Script(string source)
    {
        var address = ((IPEndPoint)listener.LocalEndpoint).Address;
        return source.Replace("self.mac_url = self.base","self.mac_url = \"\"")
            .Replace("self.pc_url = \"\"",$"self.pc_url = \"http://{address}:8767/smokeos\"")
            .Replace("# @secret  clock label=\"smokeOS clock key\" hosts=127.0.0.1",
                "# @config  home_live bool \"Send home dial questions to Smoke\" default=false\n"+
                $"# @secret  pc label=\"Windows clock key\" hosts={address}");
    }

    internal bool Working => state == "thinking";

    internal static bool Private(IPAddress address) => address.GetAddressBytes() is
        [10,_,_,_] or [172,>=16 and <=31,_,_] or [192,168,_,_];

    internal static IPAddress? LocalFor(IPAddress clock)
    {
        if (!Private(clock)) return null;
        foreach (var network in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (network.OperationalStatus != OperationalStatus.Up ||
                network.NetworkInterfaceType is not (NetworkInterfaceType.Ethernet or NetworkInterfaceType.Wireless80211)) continue;
            foreach (var local in network.GetIPProperties().UnicastAddresses)
            {
                if (!Private(local.Address) || local.Address.Equals(clock) || local.PrefixLength is < 8 or > 30) continue;
                var bytes = local.Address.GetAddressBytes();
                var mask = local.IPv4Mask.GetAddressBytes();
                for (int i=0; i<4; i++) bytes[i] &= mask[i];
                var subnet = new System.Net.IPNetwork(new IPAddress(bytes),local.PrefixLength);
                if (subnet.Contains(clock)) return local.Address;
            }
        }
        return null;
    }

    internal HomeClock(IPAddress address, IPAddress peer, string key, Func<bool> live, Func<bool> ready,
        Func<bool> busy, Func<byte[], CancellationToken, Task<string>> decode, SmokeSlack slack,
        Action<string> display, Action<string> status, Queue<byte[]> recent, int port = 8767)
    {
        if (key.Length < 32 || !(Private(address) && Private(peer) ||
            IPAddress.IsLoopback(address) && IPAddress.IsLoopback(peer))) throw new ArgumentException();
        this.peer = peer;
        this.auth = Encoding.ASCII.GetBytes("Bearer " + key);
        this.live = live;
        this.ready = ready;
        this.busy = busy;
        this.decode = decode;
        this.slack = slack;
        this.display = display;
        this.status = status;
        this.recent = recent;
        listener = new TcpListener(address,port) { ExclusiveAddressUse = true };
        listener.Start(4);
        _ = Accept(lifetime.Token);
    }

    public void Dispose()
    {
        if (lifetime.IsCancellationRequested) return;
        lifetime.Cancel();
        listener.Stop();
        CryptographicOperations.ZeroMemory(auth);
    }

    private async Task Accept(CancellationToken ct)
    {
        try
        {
            while (!ct.IsCancellationRequested)
            {
                var socket = await listener.AcceptTcpClientAsync(ct);
                if (connections >= 4 || socket.Client.RemoteEndPoint is not IPEndPoint ep || !peer.Equals(ep.Address))
                { socket.Dispose(); continue; }
                connections++;
                _ = Respond(socket,ct);
            }
        }
        catch (Exception e) when (e is OperationCanceledException or SocketException or ObjectDisposedException)
        {
            if (!ct.IsCancellationRequested) { Dispose(); status("Wi-Fi stopped. Enable the home link again."); }
        }
    }

    private async Task Respond(TcpClient socket, CancellationToken ct)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(12));
        using (socket)
        try
        {
            var stream = socket.GetStream();
            var (code, body) = await Handle(stream,timeout.Token);
            var header = Encoding.ASCII.GetBytes($"HTTP/1.1 {code} {(code<300?"OK":"Error")}\r\nContent-Length: {body.Length}\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n");
            await stream.WriteAsync(header, timeout.Token);
            await stream.WriteAsync(body, timeout.Token);
        }
        catch (Exception e) when (e is OperationCanceledException or IOException or SocketException or ObjectDisposedException) { }
        finally { connections--; }
    }

    private async Task<(int,byte[])> Handle(NetworkStream stream, CancellationToken ct)
    {
        byte[] buffer = new byte[4100];
        int n=0,end;
        while ((end=buffer.AsSpan(0,n).IndexOf("\r\n\r\n"u8))<0)
        {
            if (n==buffer.Length) return (400,[]);
            int read=await stream.ReadAsync(buffer.AsMemory(n),ct);
            if (read==0) return (400,[]);
            n+=read;
        }
        var lines = Encoding.ASCII.GetString(buffer,0,end).Split("\r\n");
        var headers = new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        foreach (string line in lines.Skip(1))
        {
            int colon=line.IndexOf(':');
            if (colon<1 || line[..colon].Any(char.IsWhiteSpace) ||
                !headers.TryAdd(line[..colon],line[(colon+1)..].Trim())) return (400,[]);
        }
        if (headers.ContainsKey("Origin") || headers.ContainsKey("Transfer-Encoding") || headers.ContainsKey("Expect"))
            return (400,[]);
        if (!headers.TryGetValue("Authorization",out var token) ||
            !CryptographicOperations.FixedTimeEquals(auth,Encoding.ASCII.GetBytes(token))) return (401,[]);
        bool send = live();
        if (headers.GetValueOrDefault("X-SmokeOS-Mode") != (send ? "live" : "demo")) return (412,[]);
        int received = n-end-4;
        if (lines[0]=="GET /smokeos/state HTTP/1.1")
        {
            if (received!=0 || headers.GetValueOrDefault("Content-Length","0")!="0") return (400,[]);
            return (200,JsonSerializer.SerializeToUtf8Bytes(new {host="pc",state,text,turn,seq,unread,notice,
                ready=Working || ready(),live=send}));
        }
        if (lines[0]!="POST /smokeos/audio HTTP/1.1") return (404,[]);
        if (headers.GetValueOrDefault("Content-Type")!="audio/wav") return (415,[]);
        if (!int.TryParse(headers.GetValueOrDefault("Content-Length"),System.Globalization.NumberStyles.None,
            System.Globalization.CultureInfo.InvariantCulture,out int size) || size is <46 or >ClockHandoff.MaxBytes) return (413,[]);
        if (received>size) return (400,[]);
        byte[] clip = new byte[size];
        bool accepted = false;
        try
        {
            buffer.AsSpan(end+4,received).CopyTo(clip);
            await stream.ReadExactlyAsync(clip.AsMemory(received),ct);
            ct.ThrowIfCancellationRequested();
            if (!ClockHandoff.WaveValid(clip)) return (400,[]);
            if (send!=live() || !ready()) return (503,[]);
            var digest=SHA256.HashData(clip);
            if (busy() || Working || recent.Any(x=>x.SequenceEqual(digest))) return (409,[]);
            recent.Enqueue(digest);
            if (recent.Count>16) recent.Dequeue();
            turn=Guid.NewGuid().ToString();
            state="thinking"; text=""; seq++;
            accepted=true;
            _ = Answer(clip,send,lifetime.Token);
            return (202,Encoding.ASCII.GetBytes(turn));
        }
        finally { if (!accepted) Array.Clear(clip); }
    }

    private async Task Answer(byte[] clip, bool send, CancellationToken ct)
    {
        try
        {
            status("Transcribing the dial question on this PC…");
            string draft = (await decode(clip,ct)).Trim();
            ct.ThrowIfCancellationRequested();
            if (draft.Length is 0 or >500 || live()!=send || !ready()) throw new InvalidOperationException();
            string answer = send ? await slack.ClockAsync(turn.Replace("-","")[..16],draft,null,_=>{},ct)
                : "Demo. I heard " + draft;
            ct.ThrowIfCancellationRequested();
            state="reply"; text=Compact(answer,1000); seq++;
            display(answer);
            status("Home clock connected.");
        }
        catch
        {
            if (!ct.IsCancellationRequested)
            {
                state="error"; text="CHECK PC"; seq++;
                status("Check speech and Slack on this PC before repeating the question.");
            }
        }
        finally { Array.Clear(clip); }
    }

    private static string Compact(string value,int limit)
    {
        if (Encoding.UTF8.GetByteCount(value)<=limit) return value;
        return Encoding.UTF8.GetString(Encoding.UTF8.GetBytes(value),0,limit-14)+"... SEE PC";
    }

    internal void Notices(int count, string latest) { unread=count; notice=Compact(latest,160); }
    internal void DesktopReply(string answer)
    {
        if (Working) return;
        turn=""; text=Compact(answer,1000); state="reply"; seq++;
    }
}
