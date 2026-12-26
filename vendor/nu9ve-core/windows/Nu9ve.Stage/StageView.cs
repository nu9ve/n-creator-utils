using System.Diagnostics;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.UI.Xaml;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.Graphics.DirectX;
using Windows.UI;

namespace Nu9ve.Stage;

/// <summary>
/// Paints a <see cref="StageScene"/> on a transparent swap chain, once per frame of the screen while it is seen; four
/// times a second and without movement when the person turned Windows' animations off.
/// </summary>
public sealed partial class StageView : IDisposable
{
    readonly Stopwatch clock = Stopwatch.StartNew();
    readonly StageSound sound;
    readonly double width, height;
    CanvasSwapChain? chain;
    // Each frame is painted here and handed over whole: with the swap chain alone, one frame in a thousand was seen half painted.
    CanvasRenderTarget? canvas;
    StageScene? scene;
    double scale, last, drawn, flash, progress, idle;
    bool running;

    public StageView(double width, double height, StageSound sound)
    {
        (this.width, this.height, this.sound) = (width, height, sound);
        Panel.IsHitTestVisible = false;
    }

    public CanvasSwapChainPanel Panel { get; } = new();

    public StageFrame Frame { get; } = new();

    /// <summary>The install's fraction as Windows reports it; the drawing goes there smoothly.</summary>
    public double Progress { get; set; }

    public bool Moves { get; set; } = true;

    /// <summary>Frames painted since it started: for a test that the drawing lives.</summary>
    public long Painted { get; private set; }

    /// <summary>What the last frame took to paint, in milliseconds.</summary>
    public double Cost { get; private set; }

    /// <summary>A burst of light over the drawing that fades: the blow of a change.</summary>
    public void Flash(double amount) => flash = Moves ? amount : 0;

    /// <summary>One unit of the drawing is <paramref name="unit"/> DIPs, and a DIP is <paramref name="dip"/> pixels.</summary>
    public void Resize(double unit, double dip)
    {
        Panel.Width = width * unit;
        Panel.Height = height * unit;
        scale = unit * dip;
        var dpi = (float)(96 * dip);
        chain?.Dispose();
        chain = new CanvasSwapChain(CanvasDevice.GetSharedDevice(), (float)(width * unit), (float)(height * unit), dpi, DirectXPixelFormat.B8G8R8A8UIntNormalized, 3, CanvasAlphaMode.Premultiplied);
        canvas?.Dispose();
        canvas = new CanvasRenderTarget(chain.Device, (float)(width * unit), (float)(height * unit), dpi);
        Panel.SwapChain = chain;
        drawn = 0;
    }

    public void Show(StageScene next)
    {
        scene = next;
        drawn = 0;
    }

    public void Run(bool on)
    {
        if (on == running) return;
        running = on;
        if (on) { last = clock.Elapsed.TotalSeconds; CompositionTarget.Rendering += OnFrame; }
        else CompositionTarget.Rendering -= OnFrame;
    }

    void OnFrame(object? sender, object args)
    {
        var now = clock.Elapsed.TotalSeconds;
        if (now - drawn < (Moves ? 0.0125 : 0.25)) return;
        Paint(now);
    }

    /// <summary>One frame now: also what a capture without a screen asks for.</summary>
    public void Paint(double now)
    {
        if (chain is null || canvas is null || scene is null) return;
        drawn = now;
        var delta = Math.Clamp(now - last, 0, 0.1);
        last = now;
        Frame.Delta = Moves ? delta : 0;
        Frame.Time = Moves ? now : 2;
        progress = Moves && Progress > progress ? StagePace.Ease(progress, Progress, delta, 0.18) : Progress;
        Frame.Progress = progress;
        Frame.Drive = StagePace.Ease(Frame.Drive, StagePace.Drive(Frame.Step, progress), Moves ? delta : 10, Frame.Step == StageStep.Done ? 0.35 : 1.2);
        Frame.Beat *= Math.Exp(-delta * 7);
        if (!Moves || !sound.Read(Frame, delta))
        {
            idle += Frame.Delta;
            for (var i = 0; i < Frame.Bands.Length; i++) Frame.Bands[i] = StagePace.Ease(Frame.Bands[i], 0.1 + 0.05 * Math.Sin(idle * 1.4 + i), Moves ? delta : 10, 0.3);
            Frame.Level = 0.1;
        }
        flash = StagePace.Ease(flash, 0, delta, 0.13);
        var watch = Stopwatch.GetTimestamp();
        try
        {
            using (var session = canvas.CreateDrawingSession())
            {
                session.Clear(Color.FromArgb(0, 0, 0, 0));
                var unit = (float)(Panel.Width / width);
                session.Transform = System.Numerics.Matrix3x2.CreateScale(unit);
                scene.Draw(session, Frame);
                if (flash > 0.01)
                {
                    using var light = new Microsoft.Graphics.Canvas.Effects.ColorSourceEffect { Color = Color.FromArgb(255, 255, 255, 255) };
                    var all = new Rect(0, 0, width, height);
                    session.DrawImage(light, all, all, (float)Math.Min(1, flash), CanvasImageInterpolation.NearestNeighbor, CanvasComposite.SourceAtop);
                }
            }
            using (var session = chain.CreateDrawingSession(Color.FromArgb(0, 0, 0, 0)))
                session.DrawImage(canvas, 0, 0, canvas.Bounds, 1, CanvasImageInterpolation.NearestNeighbor, CanvasComposite.Copy);
            chain.Present();
            Painted++;
        }
        catch (Exception error) when (CanvasDevice.GetSharedDevice().IsDeviceLost(error.HResult))
        {
            CanvasDevice.GetSharedDevice().RaiseDeviceLost();
            Lost?.Invoke();
        }
        Cost = Stopwatch.GetElapsedTime(watch).TotalMilliseconds;
    }

    /// <summary>The graphics device went away (a driver update): the window loads the art again.</summary>
    public event Action? Lost;

    public void Dispose()
    {
        Run(false);
        Panel.RemoveFromVisualTree();
        chain?.Dispose();
        canvas?.Dispose();
    }
}
