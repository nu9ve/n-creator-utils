using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Nu9ve.Theme;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace Nu9ve.WinUI.Controls;

// nu9ve-icon-v1 §6 y nu9ve-theme-v1 §8 «La marca en toda barra». BitmapIcon reduce sin suavizar y rompe las líneas finas
// a 14 px, y el SVG de la marca lleva máscara, que el SVG de WinUI no dibuja: por eso se reduce aquí (MarkRaster).

/// <summary>
/// The app's mark: the silhouette of a PNG (the generator's <c>mark-20@3x.png</c>) in <see cref="IconElement.Foreground"/>,
/// drawn again at the window's exact pixels whenever its size, ink or scale changes. Made for the title bar
/// (<see cref="PeriodWindowBar.Mark"/>, which gives it its size and ink); past the PNG's own 60 px it turns coarse.
/// </summary>
public sealed partial class NuMark : ImageIcon
{
    readonly MarkRaster raster;
    XamlRoot? root;
    SolidColorBrush? ink;
    long inkToken;
    (int Width, int Height, Windows.UI.Color Ink) drawn;

    NuMark(MarkRaster raster)
    {
        this.raster = raster;
        RegisterPropertyChangedCallback(ForegroundProperty, (_, _) => { Follow(); Draw(); });
        RegisterPropertyChangedCallback(WidthProperty, (_, _) => Draw());
        RegisterPropertyChangedCallback(HeightProperty, (_, _) => Draw());
        Loaded += (_, _) =>
        {
            if (root is not null) root.Changed -= OnRoot;
            root = XamlRoot;
            if (root is not null) root.Changed += OnRoot;
            Follow();
            Draw();
        };
        Unloaded += (_, _) =>
        {
            if (root is not null) root.Changed -= OnRoot;
            root = null;
            Unfollow();
        };
    }

    /// <summary>Width over height: the width that goes with a height.</summary>
    public double Aspect => raster.Aspect;

    /// <summary>The mark in <paramref name="path"/>; null when the file is missing or is not an image, and the bar shows the name alone.</summary>
    public static NuMark? FromFile(string path)
    {
        if (!File.Exists(path)) return null;
        try
        {
            // Off the UI thread, or waiting for it would block; the file is a few hundred bytes.
            return new NuMark(Task.Run(() => ReadAsync(File.ReadAllBytes(path))).GetAwaiter().GetResult());
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException or ArgumentException)
        {
            return null;
        }
    }

    static async Task<MarkRaster> ReadAsync(byte[] file)
    {
        using var stream = new InMemoryRandomAccessStream();
        await stream.WriteAsync(file.AsBuffer());
        stream.Seek(0);
        var decoder = await BitmapDecoder.CreateAsync(stream);
        var pixels = await decoder.GetPixelDataAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Straight, new BitmapTransform(),
            ExifOrientationMode.IgnoreExifOrientation, ColorManagementMode.DoNotColorManage);
        return MarkRaster.FromPixels(pixels.DetachPixelData(), (int)decoder.PixelWidth, (int)decoder.PixelHeight);
    }

    void OnRoot(XamlRoot sender, XamlRootChangedEventArgs args) => Draw();

    /// <summary>The theme's brushes are shared and change colour in place: the brush is watched, not only the property.</summary>
    void Follow()
    {
        Unfollow();
        ink = Foreground as SolidColorBrush;
        if (ink is not null) inkToken = ink.RegisterPropertyChangedCallback(SolidColorBrush.ColorProperty, (_, _) => Draw());
    }

    void Unfollow()
    {
        ink?.UnregisterPropertyChangedCallback(SolidColorBrush.ColorProperty, inkToken);
        ink = null;
    }

    void Draw()
    {
        if (root is null || ink is null || double.IsNaN(Width) || double.IsNaN(Height)) return;
        var scale = root.RasterizationScale;
        var next = (Width: Math.Max(1, (int)Math.Round(Width * scale)), Height: Math.Max(1, (int)Math.Round(Height * scale)), Ink: ink.Color);
        if (next == drawn) return;
        drawn = next;
        var pixels = raster.Render(next.Width, next.Height, next.Ink.R, next.Ink.G, next.Ink.B, next.Ink.A);
        var bitmap = new WriteableBitmap(next.Width, next.Height);
        using (var stream = bitmap.PixelBuffer.AsStream()) stream.Write(pixels);
        bitmap.Invalidate();
        Source = bitmap;
    }
}
