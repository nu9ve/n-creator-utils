using System.Globalization;
using System.IO.Compression;
using System.Xml;
using System.Xml.Linq;

namespace Nu9ve.WinUI.Setup;

// windows-app-v1 §9: el Setup dice la versión real antes de instalar, leída del AppxManifest.xml dentro del .msix,
// nunca adivinada del nombre del archivo, y avisa si Windows la va a rechazar por igual o más vieja. Puro: lo
// prueba Nu9ve.Setup.Tests en cualquier sistema.

/// <summary>What a package says about itself in its <c>AppxManifest.xml</c>: shown before installing.</summary>
public sealed record PackageIdentity(string Name, string Version, string Publisher, string Architecture, long Bytes)
{
    /// <summary>Reads the identity of an .msix (a zip with <c>AppxManifest.xml</c> at its root); null when it is not one.</summary>
    public static PackageIdentity? Read(string path)
    {
        try
        {
            using var file = File.OpenRead(path);
            return Read(file);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return null; }
    }

    /// <summary>The same, from an .msix that is not a file of its own.</summary>
    public static PackageIdentity? Read(Stream msix)
    {
        try
        {
            using var zip = new ZipArchive(msix, ZipArchiveMode.Read, leaveOpen: true);
            var entry = zip.GetEntry("AppxManifest.xml");
            if (entry is null) return null;
            using var stream = entry.Open();
            return FromManifest(XDocument.Load(stream), msix.Length);
        }
        catch (Exception error) when (error is IOException or InvalidDataException or XmlException) { return null; }
    }

    /// <summary>The <c>Identity</c> element of a manifest, whatever its namespace; null without one.</summary>
    public static PackageIdentity? FromManifest(XDocument manifest, long bytes)
    {
        var identity = manifest.Root?.Elements().FirstOrDefault(e => e.Name.LocalName == "Identity");
        if (identity is null) return null;
        string Attribute(string name) => identity.Attribute(name)?.Value ?? "";
        return new(Attribute("Name"), Attribute("Version"), Attribute("Publisher"), Attribute("ProcessorArchitecture"), bytes);
    }

    /// <summary>
    /// Why a Setup for <paramref name="expectedName"/> (the app's package identity, <c>app.nu9ve.x</c>) will not install
    /// the package at <paramref name="path"/>: unreadable, or another app's. <paramref name="appName"/> is how the person
    /// calls the app. Null when it may.
    /// </summary>
    public static string? Refusal(PackageIdentity? package, string path, string expectedName, string appName) => package switch
    {
        null => $"No pude leer el manifiesto de {Path.GetFileName(path)}: no parece un MSIX completo.",
        { } other when other.Name != expectedName => $"{Path.GetFileName(path)} es «{other.Name}», no {appName}. Este Setup sólo instala {appName}.",
        _ => null,
    };

    /// <summary>How the package compares with the version installed (null: none). Windows refuses the same or an older one (0x80073CFB).</summary>
    public PackageUpgrade Upgrade(string? installed)
    {
        if (installed is null) return PackageUpgrade.New;
        if (!System.Version.TryParse(Version, out var mine) || !System.Version.TryParse(installed, out var theirs)) return PackageUpgrade.Unknown;
        return mine.CompareTo(theirs) switch
        {
            > 0 => PackageUpgrade.Newer,
            0 => PackageUpgrade.Same,
            _ => PackageUpgrade.Older,
        };
    }

    /// <summary>The version line the Setup shows before installing, against the one installed (null: none).</summary>
    public string VersionLine(string? installed) => Upgrade(installed) switch
    {
        PackageUpgrade.New => Version,
        PackageUpgrade.Newer => $"{Version}; ya tienes la {installed} y se actualiza encima, sin tocar tus datos.",
        PackageUpgrade.Same => $"{Version}, la misma que ya tienes instalada: Windows no la vuelve a instalar. Empaqueta otra vez para subir la revisión.",
        PackageUpgrade.Older => $"{Version}, más vieja que la {installed} que tienes: Windows no instala una versión anterior encima.",
        _ => $"{Version}; tienes instalada la {installed}.",
    };

    /// <summary>"148.2 MB" as Mexican Spanish writes it.</summary>
    public string Size => string.Format(CultureInfo.GetCultureInfo("es-MX"), "{0:0.0} MB", Bytes / 1048576.0);
}

/// <summary>A package against the installed version.</summary>
public enum PackageUpgrade { New, Newer, Same, Older, Unknown }
