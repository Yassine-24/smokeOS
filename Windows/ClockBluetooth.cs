using System.Runtime.InteropServices.WindowsRuntime;
using System.Security.Cryptography;
using System.Threading.Channels;
using System.Windows.Threading;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.Advertisement;
using Windows.Devices.Bluetooth.GenericAttributeProfile;

namespace SmokeOS;

internal sealed class ClockBluetooth(Dispatcher dispatcher, SmokeSlack slack,
    Action<string> status, Action<string> reply, Func<bool> ready) : IDisposable
{
    private static readonly Guid Service = new("bfa00100-88e4-46cb-bac1-2e122a734bc9");
    private static readonly Guid Wire = new("bfa00101-88e4-46cb-bac1-2e122a734bc9");
    private static readonly string FileName = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"smokeOS","clock.dpapi");
    internal static bool Paired => File.Exists(FileName);
    internal static void Forget() => File.Delete(FileName);
    internal static void Import(string path)
    {
        if (new FileInfo(path).Length != 33) throw new InvalidDataException();
        var data = File.ReadAllBytes(path);
        try
        {
            if (data.Length != 33 || data[0] != 'W') throw new InvalidDataException();
            Directory.CreateDirectory(Path.GetDirectoryName(FileName)!);
            var encrypted = ProtectedData.Protect(data[1..],null,DataProtectionScope.CurrentUser);
            File.WriteAllBytes(FileName+".new",encrypted);
            File.Move(FileName+".new",FileName,true);
        }
        finally { Array.Clear(data); }
    }

    private readonly CancellationTokenSource lifetime = new();
    private ClockSession? session;
    private readonly Queue<SlackNotice> notices = new();
    public void Notice(SlackNotice item)
    {
        if (notices.Count >= 32) notices.Dequeue();
        notices.Enqueue(item);
    }
    public void Clear() { notices.Clear(); session?.Clear(); }
    public void Dispose() { lifetime.Cancel(); session = null; }

    public async Task Run(bool live)
    {
        var ct = lifetime.Token;
        byte[] key;
        try { key = ProtectedData.Unprotect(File.ReadAllBytes(FileName), null, DataProtectionScope.CurrentUser); }
        catch { status("Import the Windows pairing file again."); return; }
        try
        {
            bool probed = false;
            while (!ct.IsCancellationRequested)
            {
                try
                {
                    status("Checking local speech…");
                    if (!probed) { await Task.Run(() => Dictation.Probe(ct),ct); probed = true; }
                    ct.ThrowIfCancellationRequested();
                    status("Looking for the paired smokeOS clock…");
                    var adapter = await BluetoothAdapter.GetDefaultAsync().AsTask(ct);
                    if (adapter is not {IsCentralRoleSupported:true,IsLowEnergySupported:true})
                        throw new InvalidOperationException("Enable Bluetooth and check BLE central support.");
                    var address = await Find(ct);
                    if (live)
                    {
                        status("Checking Slack access…");
                        await slack.CheckAccessAsync(ct);
                        if (!ready()) throw new InvalidOperationException("Waiting for Slack updates to reconnect.");
                    }
                    await Connect(address, key, live, ct);
                }
                catch (Exception e) when (!ct.IsCancellationRequested)
                {
                    status(e is InvalidDataException or InvalidOperationException ? e.Message :
                        "Clock unavailable. Check pairing, radio and live mode. Retrying…");
                }
                await Task.Delay(5000,ct);
            }
        }
        catch (Exception) when (ct.IsCancellationRequested) { }
        finally { Array.Clear(key); }
    }

    private static async Task<ulong> Find(CancellationToken ct)
    {
        var found = new TaskCompletionSource<ulong>(TaskCreationOptions.RunContinuationsAsynchronously);
        var watcher = new BluetoothLEAdvertisementWatcher { ScanningMode = BluetoothLEScanningMode.Active };
        watcher.AdvertisementFilter.Advertisement.ServiceUuids.Add(Service);
        watcher.Received += (_,item) => found.TrySetResult(item.BluetoothAddress);
        watcher.Stopped += (_,_) => found.TrySetException(new IOException());
        try { watcher.Start(); return await found.Task.WaitAsync(TimeSpan.FromSeconds(20),ct); }
        finally { watcher.Stop(); }
    }

    private async Task Connect(ulong address, byte[] key, bool live, CancellationToken lifetimeToken)
    {
        using var link = CancellationTokenSource.CreateLinkedTokenSource(lifetimeToken);
        link.CancelAfter(TimeSpan.FromSeconds(30));
        var ct = link.Token;
        using var device = await BluetoothLEDevice.FromBluetoothAddressAsync(address).AsTask(ct)
            ?? throw new IOException();
        var result = await device.GetGattServicesForUuidAsync(Service,BluetoothCacheMode.Uncached).AsTask(ct);
        if (result.Status != GattCommunicationStatus.Success || result.Services.Count != 1) throw new IOException();
        using var service = result.Services[0];
        var list = await service.GetCharacteristicsForUuidAsync(Wire,BluetoothCacheMode.Uncached).AsTask(ct);
        if (list.Status != GattCommunicationStatus.Success || list.Characteristics.Count != 1) throw new IOException();
        var wire = list.Characteristics[0];
        wire.ProtectionLevel = GattProtectionLevel.EncryptionRequired;
        var queue = Channel.CreateBounded<byte[]>(64);
        void Write(byte[] bytes) { if (!queue.Writer.TryWrite(bytes)) link.Cancel(); }
        using var connection = new ClockSession(key,live,Write,Dictation.FromWave,slack,status,reply,ct);
        void Receive(GattCharacteristic _, GattValueChangedEventArgs args)
        {
            var packet = args.CharacteristicValue.ToArray();
            dispatcher.InvokeAsync(() => { if (!ct.IsCancellationRequested) connection.Packet(packet); });
        }
        wire.ValueChanged += Receive;
        try
        {
            var subscribed = await wire.WriteClientCharacteristicConfigurationDescriptorAsync(
                GattClientCharacteristicConfigurationDescriptorValue.Notify).AsTask(ct);
            if (subscribed != GattCommunicationStatus.Success)
                throw new InvalidOperationException("Allow encrypted pairing with the TC002 in Windows.");
            if (service.Session.MaxPduSize < 177) throw new InvalidOperationException("Bluetooth packet size is too small.");
            link.CancelAfter(Timeout.Infinite);
            session = connection;
            connection.Begin();
            async Task Writer()
            {
                try
                {
                    await foreach (var packet in queue.Reader.ReadAllAsync(ct))
                        if (await wire.WriteValueAsync(packet.AsBuffer(),GattWriteOption.WriteWithResponse).AsTask(ct)
                            != GattCommunicationStatus.Success) throw new IOException();
                }
                catch { link.Cancel(); }
            }
            var writer = Writer();
            try
            {
                while (!ct.IsCancellationRequested)
                {
                    await Task.Delay(2000,ct);
                    if (!ready() || Environment.TickCount64-connection.LastContact > 8000) break;
                    connection.Heartbeat();
                    if (connection.Active && notices.TryDequeue(out var item)) connection.Notice(item);
                }
            }
            finally { link.Cancel(); await writer; }
        }
        finally
        {
            link.Cancel();
            wire.ValueChanged -= Receive;
            session = null;
        }
    }
}
