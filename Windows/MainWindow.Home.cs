using System.Net;
using System.Net.NetworkInformation;
using System.Security.Cryptography;
using System.Windows;
using Microsoft.Win32;
using WinClip = Windows.ApplicationModel.DataTransfer;

namespace SmokeOS;

public partial class MainWindow
{
    private HomeClock? home;
    private readonly SlackVault homeVault = new("home.dpapi");
    private readonly Queue<byte[]> homeHistory = new();

    private void StopHome()
    {
        if (home == null) return;
        NetworkChange.NetworkAddressChanged -= AddressChanged;
        SystemEvents.PowerModeChanged -= PowerChanged;
        home.Dispose();
        home = null;
        RefreshControls();
        ClockIP.IsEnabled = true;
        SaveBerry.IsEnabled = HomeKey.IsEnabled = false;
        HomeToggle.Content = "Enable home link";
        HomeAddress.Text = "Off. Enable again on your trusted home network.";
        HomeInfo.Text = "";
    }

    private void AddressChanged(object? sender, EventArgs args) => Dispatcher.InvokeAsync(StopHome);
    private void PowerChanged(object sender, PowerModeChangedEventArgs args)
    {
        if (args.Mode == PowerModes.Suspend) Dispatcher.InvokeAsync(StopHome);
    }

    private async void ToggleHome(object sender, RoutedEventArgs args)
    {
        if (home != null) { StopHome(); return; }
        HomeToggle.IsEnabled = false;
        try
        {
            if (!IPAddress.TryParse(ClockIP.Text.Trim(),out var peer) || peer.ToString()!=ClockIP.Text.Trim()
                || HomeClock.LocalFor(peer) is not { } local)
            {
                HomeInfo.Text = "Enter the clock’s private IPv4 address on this PC’s home subnet.";
                return;
            }
            HomeInfo.Text = "Checking speech…";
            await Task.Run(()=>Dictation.Probe(default));
            if (quitting || !local.Equals(HomeClock.LocalFor(peer))) { HomeInfo.Text="Network changed. Try again."; return; }
            using var registry = Registry.CurrentUser.CreateSubKey(Options);
            registry.SetValue("HomeClock",peer.ToString());
            var bytes = homeVault.Read() ?? RandomNumberGenerator.GetBytes(32);
            try
            {
                if (bytes.Length!=32) throw new InvalidDataException();
                homeVault.Save(bytes);
                LinkEnabled.IsChecked = false;
                SaveLink();
                ConfigureLink();
                home = new HomeClock(local,peer,Convert.ToBase64String(bytes),()=>live,
                    ()=>!live || (slack.IsConnected && slackHealthy),()=>operation!=null,Dictation.FromWave,slack,
                    answer=>{ ShowReply(answer, true); RefreshControls(); },
                    message=>{ HomeInfo.Text=message; RefreshControls(); },homeHistory);
                home.Notices(messages.Count,messages.FirstOrDefault() ?? "");
            }
            finally { CryptographicOperations.ZeroMemory(bytes); }
            NetworkChange.NetworkAddressChanged += AddressChanged;
            SystemEvents.PowerModeChanged += PowerChanged;
            HomeToggle.Content = "Disable home link";
            ClockIP.IsEnabled = false;
            SaveBerry.IsEnabled = HomeKey.IsEnabled = true;
            HomeAddress.Text = $"PC {local} · port 8767 · only clock {peer}";
            HomeInfo.Text = "Copy the clock key into AWTRIX. This link stops on sleep, network change, mode change or exit.";
        }
        catch { StopHome(); HomeInfo.Text = "Check your speech files, home network and port 8767."; }
        finally { HomeToggle.IsEnabled = true; }
    }

    private void SaveClockScript(object sender,RoutedEventArgs args)
    {
        var picker = new SaveFileDialog { FileName="smokeOS.be", Filter="Berry script|*.be" };
        if (home == null || picker.ShowDialog(this)!=true || home==null) return;
        try
        {
            using var stream = typeof(MainWindow).Assembly.GetManifestResourceStream("smokeOS.be")!;
            using var reader = new StreamReader(stream);
            File.WriteAllText(picker.FileName, home.Script(reader.ReadToEnd()));
            HomeInfo.Text="Upload smokeOS.be under Scripts. This version uses only this PC. Add its key in Apps.";
        }
        catch { HomeInfo.Text="Could not save the clock script."; }
    }

    private async void CopyHomeKey(object sender,RoutedEventArgs args)
    {
        if (home==null) return;
        try
        {
            var bytes = homeVault.Read() ?? throw new InvalidDataException();
            var payload = new WinClip.DataPackage();
            try { payload.SetText(Convert.ToBase64String(bytes)); }
            finally { CryptographicOperations.ZeroMemory(bytes); }
            string stamp=Guid.NewGuid().ToString("N");
            payload.Properties.Title=stamp;
            if (!WinClip.Clipboard.SetContentWithOptions(payload,new WinClip.ClipboardContentOptions {
                    IsAllowedInHistory=false, IsRoamable=false })) throw new InvalidOperationException();
            HomeInfo.Text="Clock key copied for 60 seconds. Paste in AWTRIX → smokeOS → API keys.";
            await Task.Delay(TimeSpan.FromSeconds(60));
            if (WinClip.Clipboard.GetContent().Properties.Title==stamp) WinClip.Clipboard.Clear();
        }
        catch { HomeInfo.Text="Check the clipboard and home pairing. Clear the clipboard after pairing."; }
    }

    private void ForgetHomeKey(object sender,RoutedEventArgs args)
    {
        StopHome();
        try { homeVault.Save(null); HomeInfo.Text="Home key removed. Pair again before using Wi-Fi."; }
        catch { HomeInfo.Text="Could not remove the protected home key."; }
    }
}
