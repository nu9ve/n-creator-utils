using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Storage;
using Windows.Storage.FileProperties;

namespace Nuun.Pages.Ingest;

/// <summary>
/// Thumbnails for Contenido, from the system's own thumbnail handlers (`StorageFile.GetThumbnailAsync`, the same
/// ones Explorer uses; RAW and video need their codecs installed). Few requests at a time and a bounded cache, so a
/// card with thousands of clips does not read every file at once. Call it from the UI thread: the images are
/// created there.
/// </summary>
public static class ThumbnailCache
{
    const int Capacity = 240;
    static readonly SemaphoreSlim Requests = new(4);
    static readonly Dictionary<string, LinkedListNode<(string Key, BitmapImage? Image)>> Entries = [];
    static readonly LinkedList<(string Key, BitmapImage? Image)> Recent = new();
    static readonly Dictionary<string, Task<BitmapImage?>> Loading = [];

    /// <summary>The thumbnail of <paramref name="path"/>, or null when the system has none (missing codec, no access).</summary>
    public static Task<BitmapImage?> LoadAsync(string path, uint size = 320)
    {
        var key = $"{size}|{path}";
        if (Entries.TryGetValue(key, out var hit))
        {
            Recent.Remove(hit);
            Recent.AddFirst(hit);
            return Task.FromResult(hit.Value.Image);
        }
        if (Loading.TryGetValue(key, out var running)) return running;
        var task = Read(path, size, key);
        Loading[key] = task;
        return task;
    }

    static async Task<BitmapImage?> Read(string path, uint size, string key)
    {
        BitmapImage? image = null;
        await Requests.WaitAsync();
        try
        {
            var file = await StorageFile.GetFileFromPathAsync(path);
            using var thumbnail = await file.GetThumbnailAsync(ThumbnailMode.SingleItem, size, ThumbnailOptions.ResizeThumbnail);
            if (thumbnail is not null && thumbnail.Size > 0)
            {
                image = new BitmapImage();
                await image.SetSourceAsync(thumbnail);
            }
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException
            or System.Runtime.InteropServices.COMException)
        {
            image = null;
        }
        finally
        {
            Requests.Release();
            Loading.Remove(key);
        }
        Remember(key, image);
        return image;
    }

    static void Remember(string key, BitmapImage? image)
    {
        if (Entries.TryGetValue(key, out var old)) Recent.Remove(old);
        var node = Recent.AddFirst((key, image));
        Entries[key] = node;
        while (Recent.Count > Capacity && Recent.Last is { } last)
        {
            Recent.RemoveLast();
            Entries.Remove(last.Value.Key);
        }
    }

    /// <summary>Forgets every thumbnail (another source was chosen, a card was ejected).</summary>
    public static void Clear()
    {
        Entries.Clear();
        Recent.Clear();
    }
}
