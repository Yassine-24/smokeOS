using System.Net;
using System.Text.Json;
using System.Security.Cryptography;
namespace SmokeOS;

internal static partial class SlackTests
{
    private static async Task HomeTests()
    {
        using var backend = new FakeSlack();
        using var http = new HttpClient(backend);
        var slack = new SmokeSlack(http,()=>null,_=>{});
        await slack.ExchangeAsync("code","challenge",default);
        bool live=false,ready=true,busy=false;
        int decoded=0;
        var key=Convert.ToBase64String(RandomNumberGenerator.GetBytes(32));
        using var clock=new HomeClock(IPAddress.Loopback,IPAddress.Loopback,key,()=>live,()=>ready,()=>busy,
            (_,_)=>{ decoded++;return Task.FromResult("Name one planet"); },slack,_=>{},_=>{},new(),0);
        using var client=new HttpClient(new HttpClientHandler{UseProxy=false})
            { BaseAddress=new Uri($"http://127.0.0.1:{clock.Port}/smokeos/"),Timeout=TimeSpan.FromSeconds(3) };
        async Task<string> Call(int expected, byte[]? wav=null,string? mode="demo",string? secret=null,
                                string? route=null,bool origin=false)
        {
            using var req=new HttpRequestMessage(wav==null?HttpMethod.Get:HttpMethod.Post,route??(wav==null?"state":"audio"));
            req.Headers.Add("Authorization","Bearer "+(secret??key));
            if (mode!=null) req.Headers.Add("X-SmokeOS-Mode",mode);
            if (origin) req.Headers.Add("Origin","http://localhost");
            if (wav!=null) { req.Content=new ByteArrayContent(wav); req.Content.Headers.ContentType=new("audio/wav"); }
            using var response=await client.SendAsync(req);
            Check((int)response.StatusCode==expected,$"home expected {expected}, got {(int)response.StatusCode}");
            return await response.Content.ReadAsStringAsync();
        }
        using var sample=JsonDocument.Parse(typeof(SlackTests).Assembly.GetManifestResourceStream("HandoffCases.json")!);
        var clip=sample.RootElement.GetProperty("wavBase64").GetBytesFromBase64();
        Check(!HomeClock.Private(IPAddress.Parse("8.8.8.8")) && HomeClock.Private(IPAddress.Parse("192.168.2.5")),"home IP");
        await Call(401,secret:"wrong"); await Call(400,origin:true); await Call(404,route:"command");
        await Call(412,mode:null); await Call(412,clip,"live"); await Call(400,new byte[90]);
        using (var oversized = new System.Net.Sockets.TcpClient())
        {
            await oversized.ConnectAsync(IPAddress.Loopback,clock.Port);
            using var stream = oversized.GetStream();
            var header=$"POST /smokeos/audio HTTP/1.1\r\nAuthorization: Bearer {key}\r\nX-SmokeOS-Mode: demo\r\n"+
                $"Content-Length: {ClockHandoff.MaxBytes+1}\r\nContent-Type: audio/wav\r\n\r\n";
            await stream.WriteAsync(System.Text.Encoding.ASCII.GetBytes(header));
            using var response = new StreamReader(stream);
            Check((await response.ReadLineAsync())?.StartsWith("HTTP/1.1 413 ")==true,"reject excess before reading WAV");
        }
        busy=true; await Call(409,clip); busy=false;
        ready=false; await Call(503,clip); ready=true;
        Check(decoded==0 && backend.Posts==0,"blocked requests have no side effects");
        clock.Notices(2,"Update");
        string id=await Call(202,clip);
        var panel=JsonDocument.Parse(await Call(200)).RootElement;
        Check(panel.GetProperty("turn").GetString()==id && panel.GetProperty("text").GetString()!.Contains("planet")
              && panel.GetProperty("unread").GetInt32()==2 && decoded==1 && backend.Posts==0,"offline response");
        await Call(409,clip);
        live=true; clip[^1]^=1;
        await Call(412,clip);
        backend.LoseReceipt=true;
        string sent=await Call(202,clip,"live");
        for (int i=0;i<100 && clock.Working;i++) await Task.Delay(10);
        var result=JsonDocument.Parse(await Call(200,mode:"live")).RootElement;
        Check(result.GetProperty("turn").GetString()==sent && result.GetProperty("text").GetString()=="Neptune."
            && backend.Posts==1 && decoded==2,"one mock post after lost receipt");
        await Call(409,clip,"live");
        Check(backend.Posts==1,"no repeat");
        using var reader=new StreamReader(typeof(SlackTests).Assembly.GetManifestResourceStream("smokeOS.be")!);
        var script=clock.Script(reader.ReadToEnd());
        Check(script.Contains("self.mac_url = \"\"") && script.Contains("self.pc_url = \"http://127.0.0.1:8767/smokeos\"")
               && script.Contains("@secret  pc ") && !script.Contains(key),"standalone script");
        Console.WriteLine("Windows home clock passed over loopback with mock speech and Slack.");
    }
}
