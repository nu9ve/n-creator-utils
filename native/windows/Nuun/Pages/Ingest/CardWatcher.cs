using Microsoft.UI.Dispatching;
using Windows.Devices.Enumeration;

namespace Nuun.Pages.Ingest;

/// <summary>
/// Follows cards and disks being connected or removed (the Mac's `NSWorkspace` mount notices). A volume interface
/// arriving or leaving reads `source_cards` again through <see cref="AppState.MountChangedAsync"/>, which decides
/// whether to open the compact importer (Ajustes → Ingreso «Mostrar el importador rápido al conectar una tarjeta» and
/// a registered destination online). Nothing is read from the card here: the engine reads it.
/// </summary>
public static class CardWatcher
{
    /// <summary>The volume device interface class (GUID_DEVINTERFACE_VOLUME): one per mounted volume.</summary>
    const string VolumeInterfaces = "System.Devices.InterfaceClassGuid:=\"{53f5630d-b6bf-11d0-94f2-00a0c91efb8b}\"";

    static DeviceWatcher? watcher;
    static bool enumerated;
    static CancellationTokenSource? pending;
    static HashSet<string> drives = new(StringComparer.OrdinalIgnoreCase);

    /// <summary>
    /// The window the importer opens in. The shell calls <see cref="Attach"/> when it is created; the ingest view
    /// attaches it too, so the watcher works once Ingreso was opened even without that call.
    /// </summary>
    public static MainWindow? Shell { get; private set; }

    public static void Attach(MainWindow shell) => Shell = shell;

    /// <summary>Starts watching once (from <see cref="AppState.StartAsync"/>); later calls do nothing.</summary>
    public static void Start(AppState state, DispatcherQueue dispatcher)
    {
        if (watcher is not null) return;
        drives = ReadyDrives();
        try
        {
            var created = DeviceInformation.CreateWatcher(VolumeInterfaces, null, DeviceInformationKind.DeviceInterface);
            // The first enumeration lists what was already connected: only what changes afterwards counts.
            created.EnumerationCompleted += (_, _) => enumerated = true;
            created.Added += (_, _) => Changed(state, dispatcher);
            created.Removed += (_, _) => Changed(state, dispatcher);
            created.Updated += (_, _) => Changed(state, dispatcher);
            created.Start();
            watcher = created;
        }
        catch (Exception error) when (error is UnauthorizedAccessException or InvalidOperationException or System.Runtime.InteropServices.COMException)
        {
            // Without the watcher the window still reads cards on «Actualizar» and when it comes to the front.
            watcher = null;
        }
    }

    public static void Stop()
    {
        if (watcher is null) return;
        try { watcher.Stop(); }
        catch (InvalidOperationException) { }
        watcher = null;
    }

    /// <summary>A mount sends several notices (interface, then its letter); one read a moment after the last one.</summary>
    static void Changed(AppState state, DispatcherQueue dispatcher)
    {
        if (!enumerated) return;
        pending?.Cancel();
        var cancellation = new CancellationTokenSource();
        pending = cancellation;
        _ = Later();

        async Task Later()
        {
            try { await Task.Delay(900, cancellation.Token); }
            catch (OperationCanceledException) { return; }
            var now = ReadyDrives();
            var arrival = now.FirstOrDefault(d => !drives.Contains(d));
            drives = now;
            dispatcher.TryEnqueue(() => _ = state.MountChangedAsync(arrival));
        }
    }

    /// <summary>The drive roots ready now (a reader without a card is not ready).</summary>
    static HashSet<string> ReadyDrives()
    {
        var ready = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var drive in DriveInfo.GetDrives())
        {
            try
            {
                if (drive.IsReady && drive.DriveType is DriveType.Removable or DriveType.Fixed) ready.Add(drive.RootDirectory.FullName);
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
        return ready;
    }
}
