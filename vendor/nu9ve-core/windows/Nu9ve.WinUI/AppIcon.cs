using Microsoft.UI.Xaml;
using Nu9ve.Shell;
using Nu9ve.Theme;

namespace Nu9ve.WinUI;

/// <summary>nu9ve-icon-v1 §6 · puts the chosen icon (Bender or Original) on a window and on its taskbar button.</summary>
public static class AppIcon
{
    /// <summary>
    /// Call it for every window of the app before it is shown, and again when the preference changes. The Bender is the
    /// package's own icon; the Original gives the window its own taskbar identity (<see cref="TaskbarIdentity"/>), with
    /// a copy of its <c>.ico</c> in <paramref name="pinFolder"/> so that a pin survives updates. Without a package the
    /// window's icon is enough. A missing <c>.ico</c> leaves everything as it was and returns false.
    /// </summary>
    /// <param name="iconsFolder">Where the app carries <c>&lt;variant&gt;\app.ico</c>, usually <c>Assets\icons</c>.</param>
    /// <param name="pinFolder">A folder of the app's own data, such as <c>%LOCALAPPDATA%\App\icons</c>.</param>
    public static bool Apply(Window window, AppIconStyle style, string iconsFolder, string displayName, string pinFolder)
    {
        var icon = style.IcoPath(iconsFolder);
        if (!File.Exists(icon)) return false;
        window.AppWindow.SetIcon(icon);
        if (TaskbarIdentity.PackageId() is not { } package) return true;
        var handle = WindowChrome.Handle(window);
        if (style == AppIconStyle.Bender) return TaskbarIdentity.Read(handle) is null || TaskbarIdentity.Clear(handle);
        return TaskbarIdentity.Set(handle, TaskbarIdentity.ForPackage(package, style.Id(), displayName, Keep(icon, style, pinFolder)));
    }

    /// <summary>The copy a pin points at. If it cannot be written, the package's own: right until the next update.</summary>
    static string Keep(string icon, AppIconStyle style, string folder)
    {
        var copy = Path.Combine(folder, $"{style.Id()}.ico");
        try
        {
            var bytes = File.ReadAllBytes(icon);
            if (File.Exists(copy) && File.ReadAllBytes(copy).AsSpan().SequenceEqual(bytes)) return copy;
            Directory.CreateDirectory(folder);
            File.WriteAllBytes(copy, bytes);
            return copy;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return File.Exists(copy) ? copy : icon; }
    }
}
