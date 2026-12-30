namespace SmokeOS;

// A small local preview. Inputs are elapsed milliseconds and display data, never commands.
internal sealed class Panel
{
    internal const int Width = 52, Height = 16, PageMs = 1500;
    internal readonly int[] Pixels = new int[Width * Height];
    internal int Unread { get; private set; }
    internal bool Listening, Thinking, ReduceMotion;
    internal float Level;
    private long arrival = -2000, replyStart;
    private string[] lines = [];
    private const int Coral = 0xff9171, Cloud = 0xeef1ff, Shade = 0xbbc7e7;
    private static readonly int[] New = [0x117d1, 0x19411, 0x15411, 0x15795, 0x13415, 0x11415, 0x117ca];

    internal void UpdateCount(int count, long now)
    {
        if (count > Unread) { arrival = now; lines = []; }
        Unread = count;
    }

    internal void Reply(string text, long now)
    {
        lines = Wrap(text);
        replyStart = now;
    }

    private static int Measure(string line) => line.Sum(c => Art.Font[c][0].Length + 1) - 1;
    internal static string[] Wrap(string text)
    {
        var rows = new List<string>();
        string line = "";
        var clean = new string(text.ToUpperInvariant().Select(c => Art.Font.ContainsKey(c) ? c : ' ').ToArray());
        foreach (var word in clean.Split(' ', StringSplitOptions.RemoveEmptyEntries))
        {
            if (line.Length > 0 && Measure(line + " " + word) > Width) { rows.Add(line); line = ""; }
            if (line.Length > 0) line += " ";
            foreach (char c in word)
            {
                if (Measure(line + c) > Width) { rows.Add(line); line = ""; }
                line += c;
            }
            if (rows.Count >= 20) break;
        }
        if (line.Length > 0) rows.Add(line);
        return rows.Count <= 20 ? rows.ToArray() : [.. rows.Take(18), "SEE PC"];
    }

    internal void Render(long now)
    {
        Array.Fill(Pixels, 0x1c1b1e);
        int t = ReduceMotion ? 0 : (int)(now % 32000);
        int y = ((t / 1000) % 4) switch { 1 => 0, 3 => 2, _ => 1 };
        bool blink = !ReduceMotion && now % 4100 >= 3950;
        if (Listening)
        {
            Face(17, 0, 0, false);
            int size = 2 + (int)(Math.Clamp(Level * 4, 0, 1) * 24);
            Rect(26 - size, 15, size * 2, 1, 0x48d6ff);
        }
        else if (Thinking)
        {
            Face(17, 1, 1, blink);
            for (int i = 0; i < 3; i++)
                Rect(38 + 4*i, 6, 2, 2, ReduceMotion || i == (t / 240) % 3 ? Coral : 0x743e38);
        }
        else if (lines.Length > 0 && (now - replyStart) / PageMs < (lines.Length + 1) / 2)
        {
            int index = (int)((now - replyStart) / PageMs) * 2;
            bool two = index + 1 < lines.Length;
            Text(lines[index], two ? 2 : 5);
            if (two) Text(lines[index + 1], 9);
        }
        else if (Unread > 0)
        {
            if (!ReduceMotion && now - arrival < 1300)
            {
                int age = (int)(now - arrival);
                Face(0, age % 500 < 200 ? 0 : 2, 1, false);
                int x = Math.Max(29, 42 - age / 32), top = age < 620 ? 5 : 7;
                Rect(x, top, 10, 6, 0xffad59);
                if (age >= 620)
                {
                    Rect(x + 1, top - 2, 8, 4, Cloud);
                    Rect(x + 2, top - 1, 5, 1, Shade);
                    Spark(44, 5);
                }
                for (int i = 1; i <= 4; i++)
                {
                    Dot(x+i, top+1+i/2, 0x96452b);
                    Dot(x+9-i, top+1+i/2, 0x96452b);
                }
                return;
            }
            Face(0, y, 0, blink);
            int left = Unread > 9 ? 20 : 23;
            Label(left, 5, Art.Digits[Math.Min(Unread, 9)-1], 0xfff3c8);
            if (Unread > 9)
            {
                Rect(left+6, 7, 5, 1, 0xfff3c8);
                Rect(left+8, 5, 1, 5, 0xfff3c8);
                left += 6;
            }
            Label(left+8, 17, New, 0xffb54f);
        }
        else
        {
            int look = 0;
            if (t is >= 4000 and < 7000)
            {
                int beat = (t-4000) % 1500, x = 38 + beat/340, top = 8 - beat/210;
                y = beat % 500 < 200 ? 0 : 2;
                Rect(x+2, top, 2, 1, Coral);
                Dot(x+4, top+1, Coral);
                Rect(x+2, top, 1, 5, Coral);
                Rect(x, top+4, 3, 2, Coral);
                look = 1;
            }
            if (t is >= 12000 and < 15000)
            {
                int drift = (t-12000)/300;
                Rect(13-drift, 10-drift/2, 3, 2, Shade);
                Dot(14-drift, 9-drift/2, Cloud);
                Dot(11-drift, 12-drift/2, Shade);
                look = -1;
            }
            if (t is >= 20000 and < 23000) { Spark(38 + (t-20000)/375, 6); look = 1; }
            if (t is >= 27000 and < 30000)
            {
                blink = true;
                y = 2;
                int top = 7 - ((t-27000)/300) % 5;
                Rect(9, top, 4, 1, 0x92bcff);
                Rect(9, top+3, 4, 1, 0x92bcff);
                for (int i = 1; i <= 2; i++) Dot(12-i, top+i, 0x92bcff);
            }
            Face(17, y, look, blink);
        }
    }

    private void Face(int left, int top, int look, bool blink)
    {
        for (int y = 0; y < Art.Cloud.Length; y++)
            for (int x = 0; x < Art.Cloud[y].Length; x++)
            {
                var symbol = Art.Cloud[y][x];
                if (symbol != '.') Dot(left + x, top + y, symbol switch {
                    'F' => 0xd95e46, 'B' => 0xf98463, 'O' => Coral, 'H' => 0xffffff,
                    'S' => Shade, _ => Cloud });
            }
        for (int x = left + 5 + look; x <= left + 10 + look; x += 5)
        {
            if (blink) { Rect(x, top+7, 3, 1, 0x12121b); continue; }
            Rect(x, top+5, 3, 4, 0x565568);
            Rect(x+1, top+5, 1, 4, 0x12121b);
            Rect(x, top+6, 3, 2, 0x12121b);
            Dot(x+1, top+6, 0xffffff);
        }
    }

    private void Text(string line, int top)
    {
        int left = (Width - Measure(line)) / 2;
        foreach (char c in line)
        {
            var glyph = Art.Font[c];
            for (int y = 0; y < glyph.Length; y++)
                for (int x = 0; x < glyph[y].Length; x++)
                    if (glyph[y][x] == '#') Dot(left+x, top+y, Cloud);
            left += glyph[0].Length + 1;
        }
    }

    private void Label(int left, int width, int[] rows, int color)
    {
        for (int y = 0; y < rows.Length; y++)
            for (int x = 0; x < width; x++)
                if ((rows[y] & (1 << (width-1-x))) != 0) Dot(left+x, 4+y, color);
    }

    private void Spark(int x, int y)
    {
        Rect(x-1, y, 3, 1, 0xfff19f);
        Rect(x, y-2, 1, 5, 0xfff19f);
    }

    private void Rect(int x, int y, int w, int h, int color)
    {
        for (int j = y; j < y+h; j++)
            for (int i = x; i < x+w; i++) Dot(i, j, color);
    }

    private void Dot(int x, int y, int color)
    {
        if ((uint)x >= Width || (uint)y >= Height) throw new ArgumentOutOfRangeException();
        Pixels[y*Width+x] = color;
    }
}
