namespace SmokeOS;

// Exercise the real 52×16 renderer without a window, audio device or Windows runtime.
internal static class PanelTests
{
    private const int Off = 0x1c1b1e;

    private static void Check(bool ok, string name)
    {
        if (!ok) throw new InvalidOperationException("Panel failure: " + name);
    }

    private static int[] Frame(Panel panel, long time)
    {
        panel.Render(time);
        return (int[])panel.Pixels.Clone();
    }

    private static int At(int[] frame, int x, int y) => frame[52*y+x];

    internal static void Run()
    {
        var panel = new Panel();
        Check(Panel.Width == 52 && Panel.Height == 16 && panel.Pixels.Length == 832, "panel dimensions");
        Check(Art.Cloud.Length == 14 && Art.Cloud.All(row => row.Length == 18), "Smoke dimensions");
        Check(Art.Font.Values.All(rows => rows.Length == 5 && rows.All(r => r.Length == rows[0].Length)), "font");
        // Every Draw call checks its coordinates. Repeat to detect leftover state.
        for (int t = 0; t < 32000; t += 25)
        {
            var first = Frame(panel, t);
            panel.Render(t);
            Check(first.SequenceEqual(panel.Pixels), "stable idle frame");
            Check(first.Count(c => c == 0xd95e46) == 12, "both headphones remain visible");
        }

        var idle = Frame(panel, 0);
        Check(At(idle, 23, 7) == 0xffffff && At(idle, 28, 7) == 0xffffff, "both eye highlights");
        Check(At(Frame(panel, 3950), 23, 9) == 0x12121b, "eyes close during blink");
        Check(At(Frame(panel, 4000), 40, 8) == 0xff9171, "music note");
        Check(At(Frame(panel, 12000), 13, 10) == 0xbbc7e7, "puff");
        Check(At(Frame(panel, 20000), 38, 6) == 0xfff19f, "sparkle");
        Check(At(Frame(panel, 27000), 9, 7) == 0x92bcff, "dozing");
        Check(idle.SequenceEqual(Frame(panel, 32000)), "cycle returns to idle");

        panel.Listening = true;
        panel.Level = 1;
        Check(Frame(panel, 0).TakeLast(52).All(c => c == 0x48d6ff), "meter clips at full width");
        panel.Level = 0;
        Check(Frame(panel, 0).TakeLast(52).Count(c => c != Off) == 4, "quiet meter");
        panel.Listening = false;
        panel.Thinking = true;
        Check(!Frame(panel, 0).SequenceEqual(Frame(panel, 240)), "thinking moves");
        panel.ReduceMotion = true;
        Check(Frame(panel, 0).SequenceEqual(Frame(panel, 4100)), "still thinking");
        panel.Thinking = false;
        Check(idle.SequenceEqual(Frame(panel, 27000)), "still idle");

        panel.ReduceMotion = false;
        foreach (int count in new[] { 1, 2, 9, 10, 99 })
        {
            long start = count * 2000L;
            panel.UpdateCount(count, start);
            for (int t = 0; t < 1300; t += 25)
            {
                var frame = Frame(panel, start+t);
                Check(frame.Contains(0xffad59), "arrival envelope");
                Check(frame.Contains(0xfff19f) == (t >= 620), "envelope opens");
            }
            var settled = Frame(panel, start+1300);
            CheckCount(settled, count);
            panel.UpdateCount(count, start+1350);
            CheckCount(Frame(panel, start+1350), count);
        }
        panel.ReduceMotion = true;
        panel.UpdateCount(0, 200000);
        panel.UpdateCount(1, 200001);
        var unread = Frame(panel, 200001);
        CheckCount(unread, 1);
        Check(unread.SequenceEqual(Frame(panel, 204001)), "no notice animation in reduced motion");

        const string text = "AAAAAAAAAAAAA BBBBBBBBBBBBB CCCCCCCCCCCCC DDDDDDDDDDDDD";
        Check(Panel.Wrap(text).SequenceEqual(text.Split(' ')), "two full pages");
        panel.Reply(text, 205000);
        var firstPage = Frame(panel, 205000);
        var lastPage = Frame(panel, 206500);
        Check(firstPage.SequenceEqual(Frame(panel, 206499)) && !firstPage.SequenceEqual(lastPage), "1500 ms first page");
        Check(lastPage.SequenceEqual(Frame(panel, 207999)), "1500 ms final page");
        Check(unread.SequenceEqual(Frame(panel, 208000)), "return to unread");
        panel.UpdateCount(0, 208000);
        Check(idle.SequenceEqual(Frame(panel, 208000)), "return to idle");
        panel.Reply(new string('A', 11) + "N?", 209000);
        Check(At(Frame(panel, 209000), 51, 6) == 0xeef1ff, "full-width question mark");
        var longReply = new string('M', 340);
        var rows = Panel.Wrap(longReply);
        Check(rows.Length <= 20 && rows.Last() == "SEE PC", "long answer pointer");
        panel.Reply(longReply, 210000);
        for (int t = 0; t <= 15000; t += 1500) panel.Render(210000+t);
        Check(Panel.Wrap(" 🕐 ").Length == 0, "unsupported glyphs");
        Console.WriteLine("Windows smokeOS panel checks passed (1,280 idle frames, 260 arrivals, motion, counts and paging).");
    }

    private static void CheckCount(int[] frame, int count)
    {
        int[] word = [0x117d1, 0x19411, 0x15411, 0x15795, 0x13415, 0x11415, 0x117ca];
        int left = count > 9 ? 20 : 23;
        int[] digit = Art.Digits[Math.Min(9, count)-1];
        for (int row = 0; row < 7; row++)
        {
            for (int x = 0; x < 5; x++)
                Check(At(frame, left+x, 4+row) == ((digit[row] & (16 >> x)) != 0 ? 0xfff3c8 : Off), "digit");
            for (int x = 0; x < 17; x++)
                Check(At(frame, (count > 9 ? 34 : 31)+x, 4+row) == ((word[row] & (65536 >> x)) != 0 ? 0xffb54f : Off), "NEW");
        }
        if (count > 9) Check(At(frame, 28, 7) == 0xfff3c8, "9+");
    }
}
