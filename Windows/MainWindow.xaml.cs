using System.Windows;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Win32;
using Forms = System.Windows.Forms;
using Windows.Devices.Bluetooth;

namespace SmokeOS;

public partial class MainWindow : Window
{
    [STAThread]
    public static void Main(string[] args)
    {
        using var mutex = new Mutex(true, @"Local\smokeOS.Tray", out bool first);
        if (!first) { MessageBox.Show("Open smokeOS from the system tray.", "smokeOS"); return; }
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        var window = new MainWindow();
        if (!args.Contains("--tray")) window.Open();
        app.Run();
    }

    private readonly SmokeSlack slack = new();
    private readonly Panel panel = new();
    private readonly Forms.NotifyIcon tray = new();
    private readonly DispatcherTimer poll = new() { Interval = TimeSpan.FromSeconds(10) };
    private readonly DispatcherTimer animation = new() { Interval = TimeSpan.FromMilliseconds(100) };
    private readonly WriteableBitmap leds = new(520, 160, 96, 96, PixelFormats.Bgr32, null);
    private readonly int[] pixels = new int[520*160];
    private readonly List<string> messages = new();
    private readonly System.Diagnostics.Stopwatch time = System.Diagnostics.Stopwatch.StartNew();
    private const string Startup = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string Options = @"Software\smokeOS";
    private bool live, polling, quitting;
    private CancellationTokenSource? operation;
    private Microphone? microphone;

    public MainWindow()
    {
        InitializeComponent();
        using var stream = typeof(MainWindow).Assembly.GetManifestResourceStream("Smoke.png")!;
        var art = BitmapFrame.Create(stream, BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
        Portrait.Source = Icon = art;
        Screen.Source = leds;
        tray.Icon = System.Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!) ?? System.Drawing.SystemIcons.Application;
        tray.ContextMenuStrip = new Forms.ContextMenuStrip();
        tray.ContextMenuStrip.Items.Add("Open smokeOS", null, (_, _) => Open());
        tray.ContextMenuStrip.Items.Add("Quit", null, (_, _) => {
            quitting = true;
            operation?.Cancel();
            microphone?.Stop();
            Application.Current.Shutdown();
        });
        tray.MouseClick += (_, e) => { if (e.Button == Forms.MouseButtons.Left) Open(); };
        tray.BalloonTipClicked += (_, _) => { Open(); Inbox.Visibility = Visibility.Visible; };
        tray.Visible = true;
        Application.Current.Exit += (_, _) => { tray.Visible = false; tray.Dispose(); };
        Closing += (_, e) => {
            if (quitting) return;
            e.Cancel = true;
            if (microphone != null) operation?.Cancel();
            Hide();
        };
        try
        {
            using var options = Registry.CurrentUser.OpenSubKey(Options);
            Sound.IsChecked = options?.GetValue("Sound") is not 0;
            Still.IsChecked = options?.GetValue("Still") is int value ? value == 1 : !SystemParameters.ClientAreaAnimation;
            using var start = Registry.CurrentUser.OpenSubKey(Startup);
            Start.IsChecked = start?.GetValue("smokeOS") as string == Launch;
        }
        catch { Status.Text = "Windows settings are unavailable."; }
        animation.Tick += (_, _) => Draw();
        IsVisibleChanged += (_, _) => { if (IsVisible) animation.Start(); else animation.Stop(); };
        poll.Tick += async (_, _) => await Poll();
        poll.Start();
        RefreshControls();
        Draw();
    }

    private void Open()
    {
        Show();
        WindowState = WindowState.Normal;
        Activate();
        Question.Focus();
    }

    private void Draw()
    {
        panel.ReduceMotion = Still.IsChecked == true;
        panel.Listening = microphone != null;
        panel.Level = microphone?.Level ?? 0;
        panel.Thinking = operation != null && !panel.Listening;
        panel.Render(time.ElapsedMilliseconds);
        for (int k = 0; k < panel.Pixels.Length; k++)
        {
            int start = k / 52 * 5200 + k % 52 * 10;
            for (int row = 0; row < 8; row++)
                Array.Fill(pixels, panel.Pixels[k], start + row*520, 8);
        }
        leds.WritePixels(new Int32Rect(0, 0, 520, 160), pixels, 520*4, 0);
    }

    private void RefreshControls()
    {
        bool free = operation == null;
        if (!slack.IsConnected) live = false;
        Mode.Text = live ? "Live  ·  #smokeos-test" : "Offline demo";
        Mode.Foreground = live ? Brushes.Aquamarine : (Brush)FindResource("Accent");
        tray.Text = "smokeOS  ·  " + Mode.Text;
        Connect.Content = slack.IsConnected ? "Forget sign-in" : "Sign in to Slack";
        ConnectionInfo.Text = slack.IsConnected
            ? "Slack is linked on this PC. Forgetting removes this PC’s saved sign-in."
            : "Use your original Slack account. Signing in sends no message.";
        UseLive.Content = live ? "Return to demo" : "Use live Slack";
        UseLive.IsEnabled = slack.IsConnected && free;
        Test.Visibility = live ? Visibility.Collapsed : Visibility.Visible;
        Test.IsEnabled = Question.IsEnabled = Connect.IsEnabled = free;
        Mic.Content = microphone == null ? "Dictate" : "Stop recording";
        Mic.IsEnabled = free || microphone != null;
        Send.Content = live ? "Send to Smoke" : "Try demo";
        Send.IsEnabled = free && !string.IsNullOrWhiteSpace(Question.Text);
        Cancel.Visibility = free ? Visibility.Collapsed : Visibility.Visible;
        Again.Visibility = live && slack.HasPending && free ? Visibility.Visible : Visibility.Collapsed;
        InboxButton.Content = messages.Count == 0 ? "Inbox" : $"{messages.Count} new";
        Clear.IsEnabled = messages.Count > 0;
    }

    private async Task Run(string progress, Func<CancellationToken,Task> action)
    {
        if (operation != null) return;
        using var stop = new CancellationTokenSource();
        operation = stop;
        Status.Text = progress;
        RefreshControls();
        try { await action(stop.Token); }
        catch (OperationCanceledException) { Status.Text = slack.HasPending ? "Stopped waiting. Check for reply before sending again." : "Cancelled."; }
        catch (InvalidOperationException e) { Status.Text = e.Message; }
        catch { Status.Text = "Couldn’t complete that action. Check your connection and try again."; }
        finally { operation = null; RefreshControls(); }
    }

    private void CancelAction(object sender, RoutedEventArgs e) => operation?.Cancel();
    private void ToggleSettings(object sender, RoutedEventArgs e)
    {
        Inbox.Visibility = Visibility.Collapsed;
        Settings.Visibility = Settings.IsVisible ? Visibility.Collapsed : Visibility.Visible;
    }
    private void ToggleInbox(object sender, RoutedEventArgs e)
    {
        Settings.Visibility = Visibility.Collapsed;
        Inbox.Visibility = Inbox.IsVisible ? Visibility.Collapsed : Visibility.Visible;
    }
    private void DraftChanged(object sender, RoutedEventArgs e)
    {
        Hint.Visibility = Question.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        if (Send != null) Send.IsEnabled = operation == null && !string.IsNullOrWhiteSpace(Question.Text);
    }
    private void ComposerKey(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter && Send.IsEnabled) { e.Handled = true; Ask(sender, e); }
    }
    private async void Ask(object sender, RoutedEventArgs e)
    {
        string text = Question.Text.Trim();
        if (live && MessageBox.Show((slack.HasPending ? "This replaces the previous reply check.\n\n" : "") +
            $"Send this to Smoke in #smokeos-test?\n\n{text}", "smokeOS", MessageBoxButton.YesNo,
            MessageBoxImage.Question, MessageBoxResult.No) != MessageBoxResult.Yes) return;
        await Run(live ? "Waiting for Smoke…" : "Trying a sample reply…", async ct =>
        {
            string response;
            if (live) response = await slack.AskAsync(text, ct);
            else
            {
                await Task.Delay(650, ct);
                response = "Your question stayed on this PC. I’m ready for a sound check. Try a notification next!";
            }
            ShowReply(response);
            Question.Clear();
        });
    }
    private async void CheckAgain(object sender, RoutedEventArgs e) =>
        await Run("Checking the existing message…", async ct => ShowReply(await slack.CheckAgainAsync(ct)));

    private void ShowReply(string text)
    {
        ReplyHeading.Text = live ? "Smoke" : "Sample reply";
        Answer.Text = text;
        AnswerArea.Visibility = Visibility.Visible;
        Answer.ScrollToHome();
        panel.Reply(text, time.ElapsedMilliseconds);
        Status.Text = live ? "Reply received." : "Offline demo. Nothing sent.";
    }

    private async void Record(object sender, RoutedEventArgs e)
    {
        if (microphone != null) { microphone.Stop(); return; }
        await Run("Listening on this PC. Click Stop recording when you’re done.", async ct =>
        {
            try
            {
                using var device = new Microphone();
                microphone = device;
                RefreshControls();
                var capture = device.Begin();
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
                timeout.CancelAfter(TimeSpan.FromSeconds(60));
                using var registered = timeout.Token.Register(device.Stop);
                byte[] audio = await capture;
                ct.ThrowIfCancellationRequested();
                microphone = null;
                RefreshControls();
                Status.Text = "Transcribing on this PC…";
                string text;
                try { text = await Task.Run(() => Dictation.Transcribe(audio, ct), ct); }
                finally { Array.Clear(audio); }
                if (text.Length == 0) { Status.Text = "No speech detected. Check your input and try again."; return; }
                string draft = (Question.Text + " " + text).Trim();
                Question.Text = draft[..Math.Min(500, draft.Length)];
                Status.Text = draft.Length > 500 ? "Draft shortened to 500 characters. Review before sending." : "Review your words before sending.";
            }
            catch (OperationCanceledException) { throw; }
            catch (InvalidDataException error) { Status.Text = error.Message; }
            catch { Status.Text = microphone != null ? "Allow desktop microphone access and check the Windows input device." :
                "Check that you extracted the whole ZIP and installed the Microsoft Visual C++ x64 runtime."; }
            finally { microphone = null; }
        });
    }

    private async void SignIn(object sender, RoutedEventArgs e)
    {
        if (slack.IsConnected)
        {
            if (MessageBox.Show("Remove this PC’s Slack sign-in?", "smokeOS", MessageBoxButton.YesNo) != MessageBoxResult.Yes) return;
            await Run("Removing sign-in…", async _ => { await slack.SignOutAsync(); SetMode(false); });
        }
        else await Run("Finish signing in with your browser…", async ct => {
            await slack.SignInAsync(ct);
            Status.Text = "Signed in. Choose Use live Slack when ready.";
        });
    }
    private void SwitchMode(object sender, RoutedEventArgs e) => SetMode(!live);
    private void SetMode(bool enabled)
    {
        live = enabled;
        AnswerArea.Visibility = Visibility.Collapsed;
        Answer.Clear();
        panel.Reply("", time.ElapsedMilliseconds);
        ClearInbox(this, new RoutedEventArgs());
        Status.Text = live ? "Live Slack. Each new question needs your confirmation." : "Offline demo. Questions stay on this PC.";
        if (live) _ = Poll();
    }
    private async Task Poll()
    {
        if (!live || polling || operation != null) return;
        polling = true;
        try
        {
            await slack.MaintainAsync();
            if (!live) return;
            var notices = await slack.PollAsync();
            if (live && !quitting && notices.Count > 0) Notify(notices.Select(item => item.Text));
        }
        catch { if (live) Status.Text = slack.IsConnected ? "Slack updates paused. Retrying automatically." : "Sign in to Slack again in Settings."; }
        finally { polling = false; RefreshControls(); }
    }

    private void TestNotice(object sender, RoutedEventArgs e) =>
        Notify([$"Sample {messages.Count + 1}  ·  Time for a stretch."]);
    private void Notify(IEnumerable<string> items)
    {
        foreach (var text in items) messages.Insert(0, text);
        if (messages.Count > 100) messages.RemoveRange(100, messages.Count - 100);
        Updates.Text = string.Join("\n\n", messages);
        panel.UpdateCount(messages.Count, time.ElapsedMilliseconds);
        if (Sound.IsChecked == true && microphone == null) Chirp.Play();
        if (!IsVisible)
        {
            tray.BalloonTipIcon = Forms.ToolTipIcon.None;
            tray.BalloonTipTitle = "smokeOS";
            tray.BalloonTipText = $"{messages.Count} new from Smoke";
            tray.ShowBalloonTip(3500);
        }
        RefreshControls();
    }
    private void ClearInbox(object sender, RoutedEventArgs e)
    {
        messages.Clear();
        panel.UpdateCount(0, time.ElapsedMilliseconds);
        Updates.Text = "You're all caught up.";
        RefreshControls();
    }
    private async void CheckBluetooth(object sender, RoutedEventArgs e)
    {
        try
        {
            var adapter = await BluetoothAdapter.GetDefaultAsync();
            Bluetooth.Text = adapter is { IsCentralRoleSupported: true, IsLowEnergySupported: true }
                ? "BLE central mode supported. Clock pairing is still in development."
                : "No compatible Bluetooth adapter detected. Check Windows Bluetooth settings.";
        }
        catch { Bluetooth.Text = "Couldn’t check Bluetooth. Check adapter permissions in Windows."; }
    }
    private static string Launch => $"\"{Environment.ProcessPath}\" --tray";
    private void StartupChanged(object sender, RoutedEventArgs e)
    {
        try
        {
            using var key = Registry.CurrentUser.CreateSubKey(Startup);
            if (Start.IsChecked == true) key.SetValue("smokeOS", Launch);
            else key.DeleteValue("smokeOS", false);
        }
        catch { Start.IsChecked = Start.IsChecked != true; Status.Text = "Windows blocked the startup change."; }
    }
    private void PreferenceChanged(object sender, RoutedEventArgs e)
    {
        try
        {
            using var key = Registry.CurrentUser.CreateSubKey(Options);
            key.SetValue("Sound", Sound.IsChecked == true ? 1 : 0);
            key.SetValue("Still", Still.IsChecked == true ? 1 : 0);
        }
        catch { Status.Text = "These preferences will reset at next launch."; }
    }
}
