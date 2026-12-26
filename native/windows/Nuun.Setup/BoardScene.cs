using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Brushes;
using Microsoft.Graphics.Canvas.Geometry;
using Nu9ve.Stage;
using Windows.Foundation;
using Windows.Graphics.DirectX;
using Windows.UI;

namespace Nuun.Setup;

/// <summary>
/// The platform board, of letters that flip. nüün's three sections go from «En andén» to «Listo» with the real percentage;
/// at the end the whole board flips at once and the sun comes out. In <paramref name="poster"/> the sun rolls down the rails as
/// the install advances. The art is Arte/tablero.html, saved by layers in Assets/&lt;style&gt;; here it only moves.
/// </summary>
sealed class BoardScene(string style, bool poster) : StageScene
{
    /// <summary>The order of the cards in paletas.png: a row of big ones and, for each color, 17 × 25 and 19 × 30.</summary>
    const string Letters = " ABCDEÉFGHIJKLMNOPQRSTUVWXYZ0123456789%", BigLetters = "nü9* ";
    /// <summary>The 9 with the sun behind it.</summary>
    const char Sunny = '*';
    const double Art = 2;
    static readonly string[] states = ["EN ANDÉN", "EN CAMINO", "LISTO"];

    sealed class Flap(double x, double y, double w, double h, char letter, bool accent)
    {
        public readonly double X = x, Y = y, W = w, H = h;
        public char Now = ' ', Goal = letter;
        public char? Next;
        public bool Accent = accent;
        public double Turn, Wait;
        public int Left;
        public bool Big => W > 60;
    }

    /// <summary>The cards of one size and color, already at the size they have on screen.</summary>
    sealed record Deck(CanvasRenderTarget Image, string Order, int Wide, int High);

    sealed class Row(Flap[] number, Flap[] name, Flap[] state, double lamp)
    {
        public readonly Flap[] Number = number, Name = name, State = state;
        public readonly double Lamp = lamp;
        public int Stage;
    }

    readonly Random random = new(9);
    readonly Dictionary<(double, bool), Deck> decks = [];
    readonly List<Flap> flaps = [];
    Flap[] percent = [];
    Row[] rows = [];
    Flap platform = null!;
    StageLayer? beam, board, seams;
    CanvasRadialGradientBrush? glow, edge;
    CanvasLinearGradientBrush? sun;
    CanvasStrokeStyle? round;
    StageStep step;
    double scale = 1, since = 9, idle;
    int shown;

    // ---------- The board's text ----------

    Flap[] Strip(string text, int count, double x, double y, double w, double h, double gap, bool accent)
    {
        var strip = Enumerable.Range(0, count).Select(i => new Flap(x + i * (w + gap), y, w, h, i < text.Length ? text[i] : ' ', accent)).ToArray();
        flaps.AddRange(strip);
        return strip;
    }

    /// <summary>The same places as Arte/tablero.html, where the frame of each card is drawn.</summary>
    void Compose()
    {
        Strip("nüün", 4, 72, 128, 84, 100, 7, false);
        platform = Strip("9", 1, 604, 128, 84, 100, 0, true)[0];
        Strip("ESTE ARCHIVO", 12, 74, 246, 17, 25, 2.4, false);
        Strip("TU PC", 5, 350, 246, 17, 25, 2.4, false);
        percent = Strip("  0%", 4, 612.8, 246, 17, 25, 2.4, true);
        rows = [.. new[] { "INGRESO", "FLUJOS", "BIBLIOTECA" }.Select((name, i) =>
        {
            var y = 608 + i * 39.0;
            return new Row(Strip($"{i + 1}", 1, 74, y, 19, 30, 2.6, true), Strip(name, 10, 110, y, 19, 30, 2.6, false), Strip(states[0], 9, 494.2, y, 19, 30, 2.6, false), y + 15);
        })];
        // It opens empty and the letters arrive with the music.
        foreach (var flap in flaps) (flap.Left, flap.Wait) = (3 + random.Next(4), (flap.X - 40) / 680 * 1.1 + random.NextDouble() * 0.4);
    }

    void Write(Flap[] strip, string text)
    {
        for (var i = 0; i < strip.Length; i++)
        {
            var letter = i < text.Length ? text[i] : ' ';
            if (strip[i].Goal == letter) continue;
            (strip[i].Goal, strip[i].Wait, strip[i].Left) = (letter, i * 0.035, strip == percent ? 0 : 2 + random.Next(4));
        }
    }

    /// <summary>What the board has to say now: the percentage and where each section is.</summary>
    void Tell(StageFrame frame)
    {
        var part = frame.Step switch { StageStep.Done => 1, StageStep.Installing => Math.Clamp(frame.Progress, 0, 1), _ => 0 };
        var now = (int)Math.Round(part * 100);
        // By fives, so there is time to read it, and straight to the number: one in between would be a false percentage.
        if (now != shown && (now is 0 or 100 || Math.Abs(now - shown) >= 5)) Write(percent, $"{shown = now,3}%");
        for (var i = 0; i < rows.Length; i++)
        {
            var stage = frame.Step == StageStep.Welcome ? 0 : part >= (i + 1) / 3.0 - 1e-6 ? 2 : part >= i / 3.0 ? 1 : 0;
            if (stage == rows[i].Stage) continue;
            rows[i].Stage = stage;
            foreach (var flap in rows[i].State) flap.Accent = stage == 2;
            Write(rows[i].State, states[stage]);
        }
    }

    void Flip(StageFrame frame)
    {
        if (frame.Step != step)
        {
            (step, since) = (frame.Step, 0);
            if (step == StageStep.Done)
                foreach (var flap in flaps) (flap.Left, flap.Wait) = (7 + random.Next(3), (flap.X - 40) / 680 * 0.45);
            platform.Goal = step == StageStep.Done ? Sunny : '9';
        }
        since += frame.Delta;
        Tell(frame);
        if (frame.Delta <= 0)
        {
            since = 9;
            foreach (var flap in flaps) (flap.Now, flap.Next, flap.Left, flap.Wait) = (flap.Goal, null, 0, 0);
            return;
        }
        // At rest a letter turns now and then; the more it advances, the more they do.
        idle -= frame.Delta * (0.25 + 5 * frame.Drive);
        if (idle <= 0 && step != StageStep.Done)
        {
            idle = 1 + random.NextDouble();
            var flap = flaps[random.Next(flaps.Count)];
            if (flap is { Big: false, Next: null, Left: <= 0 } && flap.Now != ' ' && !percent.Contains(flap)) flap.Left = 3;
        }
        foreach (var flap in flaps) Turn(flap, frame.Delta);
    }

    void Turn(Flap flap, double seconds)
    {
        if (flap.Wait > 0) { flap.Wait -= seconds; return; }
        if (flap.Next is null)
        {
            if (flap.Now == flap.Goal && flap.Left <= 0) return;
            var order = flap.Big ? BigLetters : Letters;
            flap.Next = flap.Left-- > 1 ? order[random.Next(order.Length)] : flap.Goal;
            flap.Turn = 0;
        }
        flap.Turn += seconds / (flap.Big ? 0.105 : 0.075);
        if (flap.Turn < 1) return;
        (flap.Now, flap.Next) = (flap.Next.Value, null);
    }

    // ---------- The art ----------

    public override async Task LoadAsync(CanvasDevice device, double scale)
    {
        Dispose();
        this.scale = scale;
        if (flaps.Count == 0) Compose();
        var folder = Path.Combine(AppContext.BaseDirectory, "Assets", style);
        var whole = new Rect(0, 0, 760, 770);
        if (!poster) beam = await StageArt.LoadAsync(device, folder, "viga", whole, scale);
        seams = new(await CanvasBitmap.LoadAsync(device, Path.Combine(folder, "junta.png"), 96), whole);
        using (var strip = await CanvasBitmap.LoadAsync(device, Path.Combine(folder, "paletas.png"), 96))
        {
            Cut(device, strip, BigLetters, 84, 100, 85, 0, false);
            foreach (var accent in new[] { false, true })
            {
                Cut(device, strip, Letters, 17, 25, 20, accent ? 157 : 100, accent);
                Cut(device, strip, Letters, 19, 30, 20, accent ? 183 : 126, accent);
            }
        }
        sun = new(device, [new() { Position = 0, Color = Rgb(poster ? 0xF2A93Bu : 0xFFCF70u) }, new() { Position = 1, Color = Rgb(poster ? 0xF2A93Bu : 0xEE8D1Au) }]);
        glow = new(device, [new() { Position = 0.55f, Color = Rgb(0xFFAA32, 0.5) }, new() { Position = 1, Color = Rgb(0xFF961E, 0) }]) { RadiusX = 128, RadiusY = 128 };
        edge = new(device, [new() { Position = 0, Color = Rgb(0xFFB446, 0.55) }, new() { Position = 1, Color = Rgb(0xFF961E, 0) }]) { Center = new(380, 108), RadiusX = 300, RadiusY = 300 };
        round = new() { StartCap = CanvasCapStyle.Round, EndCap = CanvasCapStyle.Round, LineJoin = CanvasLineJoin.Round };
        // The last one: with it the scene paints.
        board = await StageArt.LoadAsync(device, folder, "tablero", whole, scale);
    }

    /// <summary>One row of the strip, each card brought once to the pixels it has on screen.</summary>
    void Cut(CanvasDevice device, CanvasBitmap strip, string order, double w, double h, double step, double top, bool accent)
    {
        int wide = Math.Max(1, (int)Math.Round(w * scale)), high = Math.Max(2, (int)Math.Round(h * scale / 2) * 2);
        var image = new CanvasRenderTarget(device, order.Length * (wide + 2), high, 96, DirectXPixelFormat.B8G8R8A8UIntNormalized, CanvasAlphaMode.Premultiplied);
        using (var session = image.CreateDrawingSession())
        {
            session.Clear(Color.FromArgb(0, 0, 0, 0));
            for (var i = 0; i < order.Length; i++)
                session.DrawImage(strip, new Rect(i * (wide + 2), 0, wide, high), new Rect(i * step * Art, top * Art, w * Art, h * Art), 1, CanvasImageInterpolation.HighQualityCubic);
        }
        decks[(w, accent)] = new(image, order, wide, high);
        // The big ones already have their color.
        if (w > 60) decks[(w, true)] = decks[(w, accent)];
    }

    // ---------- Each frame ----------

    public override void Draw(CanvasDrawingSession session, StageFrame frame)
    {
        if (board is null || seams is null) return;
        Flip(frame);
        // The sun comes out when the letters have landed.
        var up = step == StageStep.Done ? 1 - Math.Pow(1 - Math.Clamp((since - 1.1) / 1.3, 0, 1), 3) : 0;
        if (poster)
        {
            Paint(session, board);
            var down = step == StageStep.Done ? 0.86 + 0.14 * up : step == StageStep.Installing ? 0.86 * frame.Progress : 0;
            Sun(session, 372 + down * 130, 36 + down * 120, 30 + 25 * up + 1.2 * frame.Beat * frame.Drive);
            for (var i = 0; i < 3; i++) session.DrawLine(306 + i * 30, -2, 512 + i * 30, 204, Rgb(0x141414), 11);
        }
        else
        {
            if (up > 0)
            {
                var y = 232 - up * 102;
                glow!.Center = new(380, (float)y);
                glow.Opacity = (float)(up * (0.85 + 0.15 * frame.Beat));
                session.FillCircle(380, (float)y, 128, glow);
                Sun(session, 380, y, 98);
            }
            Paint(session, beam!);
            Paint(session, board);
            if (up > 0) { edge!.Opacity = (float)up; session.FillRectangle(80, 109, 600, 13, edge); }
        }
        var ink = Rgb(poster ? 0x141414u : 0xFFB23Eu);
        session.DrawLine(317, 258.5f, 339, 258.5f, ink, 2.4f, round);
        session.DrawLine(332, 252.5f, 339, 258.5f, ink, 2.4f, round);
        session.DrawLine(332, 264.5f, 339, 258.5f, ink, 2.4f, round);
        foreach (var flap in flaps) Card(session, flap);
        Paint(session, seams);
        foreach (var row in rows) Lamp(session, row, frame);
    }

    void Sun(CanvasDrawingSession session, double x, double y, double radius)
    {
        (sun!.StartPoint, sun.EndPoint) = (new((float)x, (float)(y - radius)), new((float)x, (float)(y + radius)));
        session.FillCircle((float)x, (float)y, (float)radius, sun);
    }

    void Card(CanvasDrawingSession session, Flap flap)
    {
        var deck = decks[(flap.W, flap.Accent)];
        // On whole pixels: a letter that is still is a copy.
        double x = Math.Round(flap.X * scale) / scale, y = Math.Round(flap.Y * scale) / scale, w = deck.Wide / scale, half = deck.High / scale / 2;
        Rect Source(char letter, double top, double high) => new(Math.Max(0, deck.Order.IndexOf(letter)) * (deck.Wide + 2), top, deck.Wide, high);
        if (flap.Next is not { } next)
        {
            session.DrawImage(deck.Image, new Rect(x, y, w, half * 2), Source(flap.Now, 0, deck.High), 1, CanvasImageInterpolation.Linear);
            return;
        }
        void Half(char letter, bool top, double open, double shade)
        {
            var place = top ? new Rect(x, y + half * (1 - open), w, half * open) : new Rect(x, y + half, w, half * open);
            if (place.Height < 0.05) return;
            session.DrawImage(deck.Image, place, Source(letter, top ? 0 : deck.High / 2, deck.High / 2), 1, CanvasImageInterpolation.Linear);
            if (shade > 0.01) session.FillRectangle(place, Rgb(0, shade));
        }
        // Behind, the next letter's top and the last one's bottom; in front, the leaf that falls.
        double p = Math.Clamp(flap.Turn, 0, 1), dark = poster ? 0.5 : 1;
        Half(next, true, 1, 0.35 * (1 - p) * dark);
        Half(flap.Now, false, 1, p > 0.5 ? 0.6 * (p - 0.5) * dark : 0);
        if (p < 0.5) Half(flap.Now, true, Math.Cos(p * Math.PI), p * dark);
        else Half(next, false, -Math.Cos(p * Math.PI), (1 - p) * 0.9 * dark);
    }

    void Lamp(CanvasDrawingSession session, Row row, StageFrame frame)
    {
        float x = 479.6f, y = (float)row.Lamp;
        session.FillCircle(x, y, 4.6f, poster ? Rgb(0x141414, 0.2) : Rgb(0x2B2417));
        var on = row.Stage switch { 2 => 1, 1 => frame.Delta <= 0 ? 0.7 : 0.35 + 0.65 * frame.Beat, _ => 0 };
        if (on <= 0) return;
        if (!poster) for (var i = 3; i > 0; i--) session.FillCircle(x, y, 4.6f + i * 1.8f, Rgb(0xFFA21F, 0.11 * on));
        session.FillCircle(x, y, 4.6f, Rgb(poster ? 0xE58F1Cu : 0xFFC05Au, on));
    }

    public override void Dispose()
    {
        foreach (var layer in new[] { beam, board, seams }) layer?.Dispose();
        foreach (var deck in decks.Values.Distinct()) deck.Image.Dispose();
        decks.Clear();
        glow?.Dispose();
        edge?.Dispose();
        sun?.Dispose();
        round?.Dispose();
        board = null;
    }
}
