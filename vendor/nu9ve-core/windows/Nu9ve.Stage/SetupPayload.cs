using System.Buffers.Binary;
using System.Reflection;
using System.Reflection.PortableExecutable;
using System.Security.Cryptography;
using Nu9ve.WinUI.Setup;

namespace Nu9ve.Stage;

// windows-app-v1 §9: el Setup de un solo archivo. package-msix.ps1 pega el paquete al final del .exe y
// SetupPayload.targets compila su huella; aquí se lee, se saca y se comprueba. Lo prueba Nu9ve.Setup.Tests en
// cualquier sistema.

/// <summary>
/// The package a one-file Setup carries at the end of its .exe, before the signature. It is not among what .NET extracts,
/// because the antivirus reads a package whole before letting anybody use it, and the window would wait for that. What the
/// welcome page needs is read from the .exe; <see cref="Prepare"/> takes the package out, with the window already open, to a
/// folder where any program of the person can write. So it is checked there against the SHA-256 compiled into the Setup and
/// stays open: nobody changes it between the check and the install. The same for the development certificate, which the
/// person may accept as administrator.
/// </summary>
public sealed class SetupPayload(string executable, string name, string? packageSha256, string folder, string? certificate = null, string? certificateSha256 = null) : IDisposable
{
    /// <summary>What <c>SetupPayload.targets</c> writes in the Setup's assembly.</summary>
    public const string PackageKey = "Nu9veSetupPackage", PackageHashKey = "Nu9veSetupPackageSha256", CertificateHashKey = "Nu9veSetupCertificateSha256";

    /// <summary>What ends what <c>package-msix.ps1</c> appends: the package, its length in 8 bytes (little endian) and this.</summary>
    public static ReadOnlySpan<byte> Mark => "nu9ve-setup-msix"u8;

    /// <summary>The folder of every Setup of the suite inside the person's temporary one.</summary>
    const string Shared = "nu9ve-setup";

    readonly List<FileStream> held = [];
    readonly CancellationTokenSource ended = new();
    readonly Lock turn = new();

    /// <summary>Where the package is once <see cref="Prepare"/> took it out; until then there is nothing there.</summary>
    public string Package { get; } = Path.Combine(folder, name);

    /// <summary>The one <paramref name="setup"/> was built with, at the end of <paramref name="executable"/>; null when it carries none.</summary>
    /// <param name="extracted">Where .NET left the Setup's own files, with the certificate.</param>
    /// <param name="temporary">Where to take the package out: a folder of its own in there.</param>
    public static SetupPayload? Of(Assembly? setup, string? executable, string extracted, string temporary, string certificateFile)
    {
        var facts = setup?.GetCustomAttributes<AssemblyMetadataAttribute>().ToArray() ?? [];
        string? Fact(string key) => facts.FirstOrDefault(fact => fact.Key == key)?.Value is { Length: > 0 } value ? value : null;
        if (executable is null || Fact(PackageKey) is not { } name) return null;
        return new(executable, name, Fact(PackageHashKey), Path.Combine(temporary, Shared, Guid.NewGuid().ToString("N")),
            Path.Combine(extracted, "package", certificateFile), Fact(CertificateHashKey));
    }

    /// <summary>Deletes what Setups that were cut short left in <paramref name="temporary"/> more than a day ago.</summary>
    public static void Sweep(string temporary)
    {
        var shared = new DirectoryInfo(Path.Combine(temporary, Shared));
        try
        {
            if (!shared.Exists || shared.LinkTarget is not null) return;
            foreach (var old in shared.GetDirectories().Where(one => Guid.TryParseExact(one.Name, "N", out _) && one.CreationTimeUtc < DateTime.UtcNow.AddDays(-1)))
                Delete(old.FullName);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
    }

    /// <summary>The package inside the .exe, to read it without taking it out; null when there is none there.</summary>
    public Stream? Open()
    {
        FileStream? file = null;
        try
        {
            file = new FileStream(executable, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
            if (Find(file) is { } place) return new Slice(file, place.Start, place.Length);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or BadImageFormatException) { }
        file?.Dispose();
        return null;
    }

    /// <summary>What the package says about itself, read from the .exe.</summary>
    public PackageIdentity? Identity()
    {
        using var inside = Open();
        return inside is null ? null : PackageIdentity.Read(inside);
    }

    /// <summary>
    /// Takes the package out and checks it. Why it cannot be used, in words, or null when it is whole; from then on nobody
    /// else writes it. It takes what the antivirus takes: call it off the window's thread. A second call answers at once.
    /// </summary>
    public string? Prepare()
    {
        lock (turn)
        {
            if (held.Count > 0) return null;
            var setup = Path.GetFileName(executable);
            try
            {
                using (var inside = Open())
                {
                    if (inside is null) return Broken(setup);
                    Directory.CreateDirectory(folder);
                    Copy(inside, Package);
                }
                var whole = Matches(Package, packageSha256);
                ended.Token.ThrowIfCancellationRequested();
                if (certificate is not null && certificateSha256 is not null)
                {
                    var beside = Path.Combine(folder, Path.GetFileName(certificate));
                    using (var given = new FileStream(certificate, FileMode.Open, FileAccess.Read, FileShare.Read)) Copy(given, beside);
                    whole &= Matches(beside, certificateSha256);
                }
                // One it was not built with is never offered.
                else if (certificate is not null && File.Exists(Path.Combine(folder, Path.GetFileName(certificate)))) whole = false;
                if (whole) return null;
                Release();
                return Broken(setup);
            }
            catch (OperationCanceledException)
            {
                Release();
                return "El Setup se cerró.";
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                Release();
                return $"No pude sacar el paquete que trae {setup}: {error.Message}";
            }
        }
    }

    /// <summary>
    /// Lets go of the files and deletes them. What is being taken out stops, and while the antivirus still has the package
    /// it waits: the window is gone by then, and the process could not end before that either.
    /// </summary>
    public void Dispose()
    {
        ended.Cancel();
        // Past any scan seen: then a later Setup sweeps it.
        if (!turn.TryEnter(TimeSpan.FromMinutes(2))) return;
        try { Release(); }
        finally { turn.Exit(); }
    }

    static string Broken(string setup) => $"El paquete que trae {setup} no es el que se publicó: está dañado o alguien lo cambió. Consigue el Setup otra vez.";

    void Release()
    {
        foreach (var file in held) file.Dispose();
        held.Clear();
        Delete(folder);
    }

    static void Delete(string folder)
    {
        try { if (Directory.Exists(folder)) Directory.Delete(folder, recursive: true); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
    }

    void Copy(Stream from, string to)
    {
        using var file = new FileStream(to, FileMode.CreateNew, FileAccess.Write, FileShare.None);
        var block = new byte[1 << 20];
        while (from.Read(block) is > 0 and var read)
        {
            ended.Token.ThrowIfCancellationRequested();
            file.Write(block, 0, read);
        }
    }

    bool Matches(string path, string? expected)
    {
        var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        held.Add(file);
        return Convert.ToHexString(SHA256.HashData(file)).Equals(expected, StringComparison.OrdinalIgnoreCase);
    }

    /// <summary>
    /// Where the package is inside an .exe: before the signature, which goes at the end, or at the very end without one.
    /// <c>package-msix.ps1</c> leaves the total a multiple of 8, so signing adds nothing in between.
    /// </summary>
    static (long Start, long Length)? Find(FileStream file)
    {
        using var image = new PEReader(file, PEStreamOptions.LeaveOpen);
        var signature = image.PEHeaders.PEHeader?.CertificateTableDirectory ?? default;
        var end = signature.Size > 0 ? (uint)signature.RelativeVirtualAddress : file.Length;
        Span<byte> tail = stackalloc byte[8 + Mark.Length];
        if (end < tail.Length || end > file.Length) return null;
        file.Position = end - tail.Length;
        file.ReadExactly(tail);
        var length = BinaryPrimitives.ReadInt64LittleEndian(tail);
        return tail[8..].SequenceEqual(Mark) && length > 0 && length <= end - tail.Length ? (end - tail.Length - length, length) : null;
    }

    /// <summary>A part of a file, to read.</summary>
    sealed class Slice(FileStream file, long start, long length) : Stream
    {
        long position;

        public override bool CanRead => true;
        public override bool CanSeek => true;
        public override bool CanWrite => false;
        public override long Length => length;
        public override long Position { get => position; set => position = value >= 0 ? value : throw new IOException(); }

        public override int Read(byte[] buffer, int offset, int count) => Read(buffer.AsSpan(offset, count));

        public override int Read(Span<byte> buffer)
        {
            var left = Math.Min(buffer.Length, length - position);
            if (left <= 0) return 0;
            file.Position = start + position;
            var read = file.Read(buffer[..(int)left]);
            position += read;
            return read;
        }

        public override long Seek(long offset, SeekOrigin origin) => Position = offset + origin switch
        {
            SeekOrigin.Begin => 0,
            SeekOrigin.Current => position,
            _ => length,
        };

        public override void Flush() { }
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();

        protected override void Dispose(bool disposing)
        {
            if (disposing) file.Dispose();
            base.Dispose(disposing);
        }
    }
}
