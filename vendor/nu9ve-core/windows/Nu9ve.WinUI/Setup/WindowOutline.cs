namespace Nu9ve.WinUI.Setup;

// La silueta de un Setup con forma (windows-app-v1 §9): un polígono en DIPs que la app arma con su identidad (su
// ícono) y ShapedWindow recorta con SetWindowRgn. Puro: lo prueba Nu9ve.Setup.Tests en cualquier sistema. La forma
// es de cada app; aquí sólo la geometría que todas repiten.

/// <summary>A point of an outline in device-independent pixels.</summary>
public readonly record struct OutlinePoint(double X, double Y);

/// <summary>Geometry every shaped Setup repeats: to pixels, the check that the region fills as drawn, a wave, an arc.</summary>
public static class WindowOutline
{
    /// <summary>The outline in device pixels for <c>CreatePolygonRgn</c>, rounded, in the order given.</summary>
    public static (int X, int Y)[] Pixels(IReadOnlyList<OutlinePoint> outline, double scale) =>
        [.. outline.Select(p => ((int)Math.Round(p.X * scale), (int)Math.Round(p.Y * scale)))];

    /// <summary>The bounding box of an outline: the window's size in DIPs when the outline starts at the origin.</summary>
    public static (double Width, double Height) Bounds(IReadOnlyList<OutlinePoint> outline) =>
        outline.Count == 0 ? (0, 0) : (outline.Max(p => p.X), outline.Max(p => p.Y));

    /// <summary>True when no two non-adjacent edges cross: a region Windows fills as drawn.</summary>
    public static bool IsSimple(IReadOnlyList<OutlinePoint> polygon)
    {
        static double Cross(OutlinePoint o, OutlinePoint a, OutlinePoint b) => (a.X - o.X) * (b.Y - o.Y) - (a.Y - o.Y) * (b.X - o.X);
        static bool Intersects(OutlinePoint a, OutlinePoint b, OutlinePoint c, OutlinePoint d)
        {
            double d1 = Cross(c, d, a), d2 = Cross(c, d, b), d3 = Cross(a, b, c), d4 = Cross(a, b, d);
            return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0));
        }
        var n = polygon.Count;
        if (n < 3) return false;
        for (var i = 0; i < n; i++)
            for (var j = i + 2; j < n; j++)
            {
                if (i == 0 && j == n - 1) continue;
                if (Intersects(polygon[i], polygon[(i + 1) % n], polygon[j], polygon[(j + 1) % n])) return false;
            }
        return true;
    }

    /// <summary>
    /// A sine along x from <paramref name="x0"/> to <paramref name="x1"/> around <paramref name="y"/>: <paramref name="periods"/>
    /// periods, sampled every <paramref name="step"/> DIPs, with an optional <paramref name="envelope"/> over 0…1. A Setup
    /// draws it as an animation (twice as wide and slid one period: no seam) or uses it as an edge of its outline.
    /// </summary>
    public static OutlinePoint[] Wave(double x0, double x1, double y, double amplitude, double periods, double step = 4,
        Func<double, double>? envelope = null)
    {
        var points = new List<OutlinePoint>();
        var width = x1 - x0;
        if (width <= 0 || step <= 0) return [];
        for (var x = x0; x <= x1 + 1e-9; x += step)
        {
            var t = (x - x0) / width;
            var gain = envelope?.Invoke(t) ?? 1;
            points.Add(new(x, y + amplitude * gain * Math.Sin(2 * Math.PI * periods * t)));
        }
        if (points[^1].X < x1)
        {
            var gain = envelope?.Invoke(1) ?? 1;
            points.Add(new(x1, y + amplitude * gain * Math.Sin(2 * Math.PI * periods)));
        }
        return [.. points];
    }

    /// <summary>
    /// A circular arc around (<paramref name="cx"/>, <paramref name="cy"/>) from <paramref name="from"/> to <paramref name="to"/>
    /// degrees (0 is +x, 90 is +y: down on screen), in <paramref name="segments"/> straight pieces: a polygon region has no
    /// antialiasing, so a rounded corner of the outline is a few short segments.
    /// </summary>
    public static OutlinePoint[] Arc(double cx, double cy, double radius, double from, double to, int segments = 12)
    {
        segments = Math.Max(1, segments);
        var points = new OutlinePoint[segments + 1];
        for (var i = 0; i <= segments; i++)
        {
            var a = (from + (to - from) * i / segments) * Math.PI / 180;
            points[i] = new(cx + radius * Math.Cos(a), cy + radius * Math.Sin(a));
        }
        return points;
    }
}
