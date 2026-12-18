using System.Text.Json.Nodes;
using Nuun.Core.Library;

namespace Nuun.Core.Ingest;

/// <summary>
/// One unit `discover` found on a source (a clip with its sidecars, a photo pair, a Stalker session, the camera's
/// support files) and what the person decided for it in Contenido. The Mac's `DraftUnit` (Model.swift), field by
/// field: the window keeps the choices, the planner decides again from the assignments.
/// </summary>
public sealed class IngestUnit
{
    public string Id { get; init; } = "";
    /// <summary>Paths relative to the source, with «/», as the engine names them (assignments use these keys).</summary>
    public List<string> Paths { get; set; } = [];
    public string Project { get; set; } = "";
    public string Profile { get; set; } = "";
    public string Camera { get; set; } = "auto";
    public bool CopyForEditing { get; set; }
    public string Category { get; set; } = "support";
    public string DetectedCamera { get; set; } = "";
    public string DetectedFamily { get; set; } = "";
    public long Bytes { get; set; }
    public string CreatedAt { get; set; } = "";
    public double Duration { get; set; }
    public int Tracks { get; set; }
    public string SessionId { get; set; } = "";
    public string ManifestPreviewPath { get; set; } = "";
    public string Country { get; set; } = "";
    public string SuggestedProject { get; set; } = "";
    public string SuggestedCountry { get; set; } = "";
    /// <summary>Device decided from the file's own EXIF; empty when it still needs a choice.</summary>
    public string DeviceCategory { get; set; } = "";
    public string DeviceLabel { get; set; } = "";
    public bool DeviceNeedsConfirmation { get; set; }
    /// <summary>matched / none / pending_export, from the archive's registry while inspecting.</summary>
    public string MissionState { get; set; } = "";
    public string MissionPlan { get; set; } = "";
    public bool MissionLikely { get; set; }
    public string MissionFlowProject { get; set; } = "";
    /// <summary>Left out of the backup; with cleanup, the reviewed plan deletes it from the card without a copy.</summary>
    public bool Discard { get; set; }
    public bool IncludeOther { get; set; }
    /// <summary>U1.6: also send the RAW of a JPG+RAW pair to the editing copy.</summary>
    public bool WorkRaw { get; set; }
    public bool ConvertsHandycamMovie { get; set; }

    static readonly string[] Jpegs = ["jpg", "jpeg"];
    static readonly string[] Raws = ["dng", "cr2", "cr3", "arw"];

    static string Extension(string path)
    {
        var name = path[(path.LastIndexOfAny(['/', '\\']) + 1)..];
        var dot = name.LastIndexOf('.');
        return dot < 0 ? "" : name[(dot + 1)..].ToLowerInvariant();
    }

    public static string FileName(string path) => path[(path.LastIndexOfAny(['/', '\\']) + 1)..];

    public static string Stem(string path)
    {
        var name = FileName(path);
        var dot = name.LastIndexOf('.');
        return dot <= 0 ? name : name[..dot];
    }

    /// <summary>A photo kept as JPG and RAW together: the editing copy takes the JPG unless <see cref="WorkRaw"/>.</summary>
    public bool HasRawPair
    {
        get
        {
            var kinds = Paths.Select(Extension).ToHashSet();
            return kinds.Overlaps(Jpegs) && kinds.Overlaps(Raws);
        }
    }

    public bool IsOther => Category == "other";
    public bool IsSupport => Category == "support";
    public bool IsInsta360 => DetectedFamily == "insta360";
    public bool IsStalker => Category == "stalker";
    /// <summary>A Handycam MPG counts too: the engine converts it once and copies the same MP4 to both disks.</summary>
    public bool CanCopyForEditing => !IsSupport && !IsOther && !Discard;
    /// <summary>Discard and keep apply to media only: never to support, other files or Stalker sessions.</summary>
    public bool CanDiscard => !IsSupport && !IsOther && !IsStalker;

    /// <summary>The file that represents the unit in the grid: a proxy or companion JPEG first, as on Mac.</summary>
    public string? PreviewPath
    {
        get
        {
            if (ManifestPreviewPath.Length > 0) return ManifestPreviewPath;
            var candidates = Paths.Where(p => !p.Contains("/thmbnl/", StringComparison.OrdinalIgnoreCase)).ToList();
            string[] preferred = IsInsta360 ? ["lrv", "jpg", "jpeg", "insp"] : ["jpg", "jpeg", "insp"];
            string[] rest = ["png", "heic", "mov", "mp4", "mpg", "mts", "wav", "insv", "dng", "cr2", "cr3", "arw"];
            foreach (var extensions in new[] { preferred, rest })
            {
                var found = candidates.FirstOrDefault(p => extensions.Contains(Extension(p)));
                if (found is not null) return found;
            }
            return null;
        }
    }

    /// <summary>Drone/360 only when explicitly classified; never inferred from the DJI brand.</summary>
    public string DisplayCategory
    {
        get
        {
            var effective = Camera == "auto" ? (DeviceCategory.Length == 0 ? DetectedFamily : DeviceCategory) : Camera;
            return effective == "dji-drone" ? "drone" : effective is "dji-360" or "insta360" ? "360" : Category;
        }
    }

    public bool NeedsCameraReview =>
        !IsSupport && !IsOther && !Discard && Camera == "auto" && DeviceCategory.Length == 0
        && (DeviceNeedsConfirmation || DetectedFamily == "dji" || DetectedCamera.StartsWith("dji", StringComparison.OrdinalIgnoreCase));

    public static bool IsVideoPath(string path) =>
        Extension(path) is "mov" or "mp4" or "m4v" or "mts" or "m2ts" or "avi" or "mkv" or "webm" or "insv" or "lrv" or "mpg";

    /// <summary>
    /// One unit of a `discover` answer, merged with what the person already chose for the same id (a second read keeps
    /// the choices, as on Mac). <paramref name="handycamHdd"/> and <paramref name="cardLabel"/> come from the answer and
    /// the chosen card.
    /// </summary>
    public static IngestUnit FromDiscover(JsonNode? value, IngestUnit? existing, bool handycamHdd, string? cardLabel)
    {
        var id = J.S(value, "id");
        var unit = existing ?? new IngestUnit { Id = id };
        unit.Paths = J.Strings(value, "paths").ToList();
        unit.SessionId = J.S(value, "session_id");
        unit.SuggestedProject = J.S(value, "project_hint", "name");
        unit.SuggestedCountry = J.S(value, "project_hint", "country");
        if (existing is null)
        {
            unit.Project = J.S(value, "tag", "name");
            unit.Country = J.S(value, "tag", "country");
        }
        unit.Category = J.S(value, "category");
        unit.DetectedFamily = J.S(value, "camera");
        unit.ConvertsHandycamMovie = handycamHdd && unit.Category == "video" && unit.Paths.Any(p =>
            p.StartsWith("mp_root/", StringComparison.OrdinalIgnoreCase) && p.EndsWith(".mpg", StringComparison.OrdinalIgnoreCase));
        unit.DetectedCamera = unit.DetectedFamily;
        unit.DeviceNeedsConfirmation = J.B(value, "device", "requires_confirmation");
        unit.DeviceCategory = unit.DeviceNeedsConfirmation ? "" : J.S(value, "device", "category");
        var label = J.S(value, "device", "label");
        unit.DeviceLabel = label.Length == 0 ? J.S(value, "device", "source") : label;
        if (unit.DeviceLabel.Length > 0) unit.DetectedCamera = unit.DeviceLabel;
        if (unit.ConvertsHandycamMovie) unit.DetectedCamera = cardLabel ?? "Sony Handycam";
        var previousMission = unit.MissionState;
        unit.MissionState = J.S(value, "mission", "state");
        unit.MissionPlan = J.S(value, "mission", "plan_name");
        unit.MissionLikely = J.B(value, "mission", "likely_mission");
        unit.MissionFlowProject = J.S(value, "mission", "flow_project");
        // Suggest the flow's project when a mission is first found, keeping any project the person chose.
        if (previousMission != "matched" && unit.MissionState == "matched" && unit.Project.Length == 0)
            unit.Project = J.S(value, "mission", "project");
        unit.Bytes = (long)J.D(value, "bytes");
        unit.CreatedAt = J.S(value, "created_at");
        unit.Duration = J.D(value, "duration_seconds");
        unit.Tracks = J.I(value, "track_count");
        unit.ManifestPreviewPath = J.S(value, "preview_path");
        return unit;
    }

    /// <summary>The fields of this unit's assignment for `plan_document`; null when it changes nothing.</summary>
    public JsonObject? Assignment(string copyChoice)
    {
        if (IsOther) return IncludeOther ? new JsonObject { ["include_other"] = true } : null;
        var values = new JsonObject();
        if (Project.Length > 0) values["project"] = Project;
        if (Profile.Length > 0) values["profile"] = Profile;
        if (Country.Length > 0) values["country"] = Country;
        if (Camera != "auto") values["camera"] = Camera;
        if (Discard) values["discard"] = true;
        if (WorkRaw && HasRawPair) values["work_raw"] = true;
        if (copyChoice == "some") values["work"] = CopyForEditing;
        if (copyChoice == "all" && IsInsta360) values["work"] = true;
        return values.Count == 0 ? null : values;
    }

    /// <summary>What changes a plan: two drafts with the same key plan the same.</summary>
    public string Key => string.Join("|", Id, Project, Profile, Country, Camera, CopyForEditing, IncludeOther, WorkRaw, Discard);

    /// <summary>«1:05», «1:02:03»; null when there is no duration.</summary>
    public static string? DurationLabel(double value)
    {
        if (!double.IsFinite(value) || value <= 0) return null;
        var seconds = (int)Math.Round(value);
        var hours = seconds / 3600;
        var minutes = seconds % 3600 / 60;
        var rest = seconds % 60;
        return hours > 0 ? $"{hours}:{minutes:00}:{rest:00}" : $"{minutes}:{rest:00}";
    }
}
