namespace Nu9ve.Drawing;

// nu9ve-draw-list-v1 · origen: DrawList.swift de swift/Sources/Nu9veDrawList. El que la pinta en Windows es
// DrawListCanvas (Nu9ve.Drawing, con Win2D); esto sólo la lee y la comprueba, en cualquier sistema.

/// <summary>Why a list is rejected (§7).</summary>
public enum DrawListProblem { UnknownCode, Truncated, BadValue, UnknownPath, UnknownGradient, Unbalanced, TooDeep, Trailing }

/// <summary>A list that is not nu9ve-draw-list-v1: its first problem, and where the code of that order is.</summary>
public sealed class DrawListException(DrawListProblem problem, int position) : FormatException($"{Name(problem)} at {position}")
{
    public DrawListProblem Problem { get; } = problem;
    public int Position { get; } = position;

    /// <summary>The problem as the contract names it: <c>bad_value</c>.</summary>
    public string Code => Name(Problem);

    static string Name(DrawListProblem problem) => problem switch
    {
        DrawListProblem.UnknownCode => "unknown_code",
        DrawListProblem.Truncated => "truncated",
        DrawListProblem.BadValue => "bad_value",
        DrawListProblem.UnknownPath => "unknown_path",
        DrawListProblem.UnknownGradient => "unknown_gradient",
        DrawListProblem.Unbalanced => "unbalanced",
        DrawListProblem.TooDeep => "too_deep",
        _ => "trailing",
    };
}

/// <summary>The codes of the list (§2).</summary>
public enum DrawOrder
{
    End, Save, Restore, Clip, Transform, Path, Linear, Radial, Fill, FillGradient, Stroke, StrokeGradient, Line, Dash, Alpha,
}

/// <summary>The codes of a path (§3).</summary>
public enum DrawSegment { Move, Line, Quad, Cubic, Close }

/// <summary>
/// A drawing of nu9ve-draw-list-v1, already checked: whoever paints it meets no surprises halfway.
/// </summary>
public sealed class DrawList
{
    /// <summary>Clips a list may have at once (§2).</summary>
    public const int MaxClips = 7;

    readonly float[] values;

    /// <summary>Checks the whole list and keeps a copy, so the memory it came from (an engine's) can be used again.</summary>
    /// <exception cref="DrawListException">It is not a list; nothing of it may be painted.</exception>
    public DrawList(ReadOnlySpan<float> values)
    {
        (PathCount, GradientCount) = Check(values);
        this.values = values.ToArray();
    }

    /// <summary>The numbers of the list, its end included.</summary>
    public ReadOnlySpan<float> Values => values;

    /// <summary>How many paths and gradients it numbers.</summary>
    public int PathCount { get; }
    public int GradientCount { get; }

    /// <summary>How many values the order at <paramref name="at"/> takes, its code included. Only for a checked list.</summary>
    public static int SizeOf(ReadOnlySpan<float> values, int at)
    {
        var order = (DrawOrder)(int)values[at];
        return CountOf(order) is { } count ? count.Head + count.Each * (int)values[at + count.At] : FixedSize(order);
    }

    /// <summary>How many values a segment of a path takes, its code included.</summary>
    public static int SizeOf(DrawSegment segment) => segment switch
    {
        DrawSegment.Move or DrawSegment.Line => 3,
        DrawSegment.Quad => 5,
        DrawSegment.Cubic => 7,
        _ => 1,
    };

    static int FixedSize(DrawOrder order) => order switch
    {
        DrawOrder.End or DrawOrder.Save or DrawOrder.Restore => 1,
        DrawOrder.Alpha => 2,
        DrawOrder.Clip or DrawOrder.StrokeGradient => 3,
        DrawOrder.FillGradient or DrawOrder.Stroke => 4,
        DrawOrder.Fill or DrawOrder.Line => 5,
        _ => 7,
    };

    /// <summary>Where the count of an order is, how many values each counted thing takes and how many come before them.</summary>
    static (int At, int Each, int Head)? CountOf(DrawOrder order) => order switch
    {
        DrawOrder.Path => (1, 1, 2),
        DrawOrder.Linear => (5, 3, 6),
        DrawOrder.Radial => (7, 3, 8),
        DrawOrder.Dash => (2, 1, 3),
        _ => null,
    };

    static (int Paths, int Gradients) Check(ReadOnlySpan<float> values)
    {
        int paths = 0, gradients = 0, clips = 0, i = 0;
        var saved = new Stack<int>();
        while (true)
        {
            if (i >= values.Length) throw new DrawListException(DrawListProblem.Truncated, i);
            if (!Whole(values[i], 0, (int)DrawOrder.Alpha)) throw new DrawListException(DrawListProblem.UnknownCode, i);
            var order = (DrawOrder)(int)values[i];
            var size = FixedSize(order);
            if (CountOf(order) is { } count)
            {
                if (i + count.At >= values.Length) throw new DrawListException(DrawListProblem.Truncated, i);
                var least = order is DrawOrder.Linear or DrawOrder.Radial ? 1 : 0;
                var many = values[i + count.At];
                if (!Whole(many, least, 1 << 24) || order == DrawOrder.Dash && (int)many % 2 != 0)
                    throw new DrawListException(DrawListProblem.BadValue, i);
                size = count.Head + count.Each * (int)many;
            }
            if (size > values.Length - i) throw new DrawListException(DrawListProblem.Truncated, i);
            var all = values.Slice(i, size);
            foreach (var value in all)
                if (!float.IsFinite(value)) throw new DrawListException(DrawListProblem.BadValue, i);

            var good = true;
            switch (order)
            {
                case DrawOrder.End:
                    if (saved.Count > 0) throw new DrawListException(DrawListProblem.Unbalanced, i);
                    if (i + 1 != values.Length) throw new DrawListException(DrawListProblem.Trailing, i + 1);
                    return (paths, gradients);
                case DrawOrder.Save:
                    saved.Push(clips);
                    break;
                case DrawOrder.Restore:
                    if (!saved.TryPop(out clips)) throw new DrawListException(DrawListProblem.Unbalanced, i);
                    break;
                case DrawOrder.Transform:
                    good = (double)all[1] * all[4] - (double)all[2] * all[3] != 0;
                    break;
                case DrawOrder.Path:
                    good = IsPath(all[2..]);
                    paths++;
                    break;
                case DrawOrder.Linear:
                    good = AreStops(all[6..]);
                    gradients++;
                    break;
                case DrawOrder.Radial:
                    good = AreStops(all[8..]) && all[3] >= 0 && all[6] >= 0;
                    gradients++;
                    break;
                case DrawOrder.Line:
                    good = all[1] > 0 && Whole(all[2], 0, 2) && Whole(all[3], 0, 2) && all[4] > 0;
                    break;
                case DrawOrder.Dash:
                    var longest = 0f;
                    foreach (var length in all[3..])
                    {
                        good &= length >= 0;
                        longest = Math.Max(longest, length);
                    }
                    good &= size == 3 || longest > 0;
                    break;
                case DrawOrder.Alpha:
                    good = all[1] is >= 0 and <= 1;
                    break;
                default:
                    if (!Whole(all[1], 0, paths - 1)) throw new DrawListException(DrawListProblem.UnknownPath, i);
                    if (order is DrawOrder.FillGradient or DrawOrder.StrokeGradient && !Whole(all[2], 0, gradients - 1))
                        throw new DrawListException(DrawListProblem.UnknownGradient, i);
                    if (order is DrawOrder.Fill or DrawOrder.Stroke) good = IsColor(all[2], all[3]);
                    if (order is DrawOrder.Clip or DrawOrder.Fill or DrawOrder.FillGradient) good &= Whole(all[^1], 0, 1);
                    if (good && order == DrawOrder.Clip && ++clips > MaxClips) throw new DrawListException(DrawListProblem.TooDeep, i);
                    break;
            }
            if (!good) throw new DrawListException(DrawListProblem.BadValue, i);
            i += size;
        }
    }

    // A NaN fails every comparison, so it is never whole nor a color.
    static bool Whole(float value, int from, int to) => value >= from && value <= to && value == MathF.Truncate(value);

    static bool IsColor(float rgb, float alpha) => Whole(rgb, 0, 0xFFFFFF) && alpha is >= 0 and <= 1;

    static bool IsPath(ReadOnlySpan<float> values)
    {
        var k = 0;
        while (k < values.Length)
        {
            if (!Whole(values[k], 0, (int)DrawSegment.Close)) return false;
            var segment = (DrawSegment)(int)values[k];
            if (k == 0 && segment != DrawSegment.Move) return false;
            k += SizeOf(segment);
        }
        return k == values.Length;
    }

    static bool AreStops(ReadOnlySpan<float> values)
    {
        var last = 0f;
        for (var k = 0; k < values.Length; k += 3)
        {
            if (values[k] < last || values[k] > 1 || !IsColor(values[k + 1], values[k + 2])) return false;
            last = values[k];
        }
        return true;
    }
}
