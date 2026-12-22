using System.Text.Json;
using System.Text.Json.Serialization;

namespace Nu9ve.Shell;

/// <summary>One capture of the plan (nu9ve-screens-v1 §3). The size is applied by the script that captures.</summary>
public sealed record ScreenShot(
    [property: JsonPropertyName("screen")] string Screen,
    [property: JsonPropertyName("theme")] string Theme,
    [property: JsonPropertyName("mode")] string Mode)
{
    [JsonIgnore] public bool Dark => Mode == "dark";
}

/// <summary>
/// The app's side of a catalog capture, the pair of ScreenRun in NuMacShell. The app opens once with
/// <c>--qa-screens &lt;folder&gt;</c>; this walks <c>plan.json</c>, asks the app to show each screen and says in
/// <c>&lt;n&gt;.ready</c> which window has it. <c>scripts/windows/qa-skins.ps1</c> captures that window from outside, with
/// PrintWindow, and answers <c>&lt;n&gt;.done</c>. No Windows API here: the window is the number the app gives (its HWND).
/// </summary>
/// <remarks>
/// The app shows its windows without activating them (<c>AppWindow.Show(false)</c>) while <see cref="Folder"/> is not null,
/// and applies the theme in memory. When <see cref="WalkAsync"/> returns, it closes.
/// </remarks>
public sealed class ScreenRun(string folder, IReadOnlyDictionary<string, Func<Task<long>>> screens)
{
    /// <summary>The argument that asks for a run, the same as on the Mac.</summary>
    public const string Argument = "--qa-screens";
    const string PlanContract = "nu9ve-screens-plan/1";

    sealed record Plan(
        [property: JsonPropertyName("contract")] string Contract,
        [property: JsonPropertyName("shots")] ScreenShot[] Shots);

    /// <summary>The wait between showing a screen and saying it is ready.</summary>
    public TimeSpan Settle { get; init; } = TimeSpan.FromMilliseconds(400);
    /// <summary>How long to wait for each capture before giving up on the run.</summary>
    public TimeSpan Patience { get; init; } = TimeSpan.FromSeconds(60);

    /// <summary>The folder of the run, or null when nobody asked for one.</summary>
    public static string? Folder(IReadOnlyList<string> args)
    {
        for (var i = 0; i + 1 < args.Count; i++) if (args[i] == Argument) return args[i + 1];
        return null;
    }

    /// <summary>
    /// Walks the plan. <paramref name="apply"/> shows a theme in memory; each screen takes the app there and returns its
    /// window. A screen that fails, or that the app does not register, is said as such and the walk goes on. True when all
    /// were shown and captured. Call it on the UI thread: it continues there.
    /// </summary>
    public async Task<bool> WalkAsync(Func<ScreenShot, Task> apply)
    {
        var plan = JsonSerializer.Deserialize<Plan>(await File.ReadAllTextAsync(Path.Combine(folder, "plan.json")));
        if (plan?.Contract != PlanContract) throw new InvalidDataException($"plan.json is {plan?.Contract}");
        Write("registered.json", screens.Keys.ToArray());
        var complete = true;
        (string, string)? current = null;
        for (var n = 0; n < plan.Shots.Length; n++)
        {
            var shot = plan.Shots[n];
            object answer;
            try
            {
                if (current != (shot.Theme, shot.Mode)) await apply(shot);
                current = (shot.Theme, shot.Mode);
                if (!screens.TryGetValue(shot.Screen, out var show)) throw new InvalidOperationException("the app does not register this screen");
                var window = await show();
                if (window == 0) throw new InvalidOperationException("the screen gave no window");
                await Task.Delay(Settle);
                answer = new { window };
            }
            catch (Exception error)
            {
                complete = false;
                answer = new { error = error.Message };
            }
            Write($"{n}.ready", answer);
            var deadline = DateTime.UtcNow + Patience;
            while (!File.Exists(Path.Combine(folder, $"{n}.done")))
            {
                if (DateTime.UtcNow > deadline) return false;
                await Task.Delay(30);
            }
        }
        return complete;
    }

    /// <summary>Whole or absent: the script reads the file as soon as it exists.</summary>
    void Write(string name, object value)
    {
        var path = Path.Combine(folder, name);
        File.WriteAllText(path + ".tmp", JsonSerializer.Serialize(value));
        File.Move(path + ".tmp", path, overwrite: true);
    }
}
