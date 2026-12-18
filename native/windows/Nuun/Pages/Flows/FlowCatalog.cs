using System.Text.Json.Nodes;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Core.Shell;
using Nuun.Core.Localization;

namespace Nuun.Pages.Flows;

/// <summary>How each block behaves today. A label here is a claim about the engine, so «missing» stays until it exists.</summary>
public enum FlowStep { Automatic, Confirmed, Manual, Missing }

public enum FlowMaturity { InUse, ToValidate, DetectsOnly, Planned }

public static class FlowWords
{
    public static string Title(this FlowStep step) => step switch
    {
        FlowStep.Automatic => Loc.T("Automático"),
        FlowStep.Confirmed => Loc.T("Lo confirmas en el plan"),
        FlowStep.Manual => Loc.T("Lo haces tú"),
        _ => Loc.T("Aún no disponible"),
    };

    public static string Glyph(this FlowStep step) => step switch
    {
        FlowStep.Automatic => "\uE945",   // bolt.fill
        FlowStep.Confirmed => "\uEA18",   // checkmark.shield
        FlowStep.Manual => "\uE7C9",      // hand.point.up.left
        _ => "\uE823",                    // clock.badge.questionmark
    };

    /// <summary>The recipe's `step` (`nuun_recipe::STEPS`); anything else reads as not available.</summary>
    public static FlowStep Step(string recipe) => recipe switch
    {
        "automatic" => FlowStep.Automatic,
        "confirmed" => FlowStep.Confirmed,
        "manual" => FlowStep.Manual,
        _ => FlowStep.Missing,
    };

    public static string Title(this FlowMaturity maturity) => maturity switch
    {
        FlowMaturity.InUse => Loc.T("En uso"),
        FlowMaturity.ToValidate => Loc.T("Falta probar con equipo real"),
        FlowMaturity.DetectsOnly => Loc.T("Sólo detecta"),
        _ => Loc.T("Por construir"),
    };

    /// <summary>The role brush that colors the maturity's dot.</summary>
    public static string Role(this FlowMaturity maturity) => maturity switch
    {
        FlowMaturity.InUse => "success",
        FlowMaturity.ToValidate => "warning",
        FlowMaturity.DetectsOnly => "info",
        _ => "muted",
    };

    /// <summary>
    /// SF Symbols names (the recipe's `symbol`, the Mac's) as Segoe Fluent Icons glyphs. An unknown name gets a neutral
    /// box, never nothing: a recipe that adds a flow draws it with its blocks.
    /// </summary>
    public static string Glyph(string symbol) => symbol switch
    {
        "video" or "video.fill" or "film" => "\uE714",
        "record.circle" => "\uE7C8",
        "checkmark.seal" or "checkmark.seal.fill" => "\uE930",
        "music.note" or "music.note.list" => "\uE8D6",
        "bubble.left.and.text.bubble.right" or "bubble.left" => "\uE8BD",
        "arrow.triangle.2.circlepath" => "\uE895",
        "photo" or "photo.on.rectangle" => "\uE91B",
        "waveform" or "mic" => "\uE720",
        "airplane" => "\uE709",
        "folder" or "folder.badge.gearshape" or "folder.badge.plus" => "\uE8B7",
        "externaldrive" or "externaldrive.fill" or "externaldrive.connected.to.line.below" or "externaldrive.badge.checkmark"
            or "externaldrive.badge.plus" => "\uEDA2",
        "sdcard" or "sdcard.fill" => "\uE7F1",
        "hammer" => "\uE90F",
        "cpu" => "\uE950",
        "map" or "map.fill" => "\uE707",
        "trash" => "\uE74D",
        "arrow.down.circle" or "arrow.down.to.line" or "square.and.arrow.down" => "\uE896",
        "arrow.up.circle" or "square.and.arrow.up" or "icloud.and.arrow.up" => "\uE898",
        "doc" or "doc.text" => "\uE8A5",
        "link" => "\uE71B",
        "tray.full" or "tray" => "\uE80F",
        "checkmark" or "checkmark.circle" => "\uE73E",
        "eye" => "\uE890",
        "scissors" => "\uE8C6",
        _ => "\uE8F1",
    };
}

/// <param name="Recognizes">What the recipe recognizes for this block (card labels, devices, mission flows).</param>
public sealed record FlowBlock(string Glyph, string Title, string Detail, FlowStep Step, IReadOnlyList<string> Recognizes);

/// <summary>What this PC knows now about a recipe block: a disk's name, a count, a setting.</summary>
sealed record FlowBlockLive(string? Title = null, string? Detail = null, FlowStep? Step = null);

/// <summary>A registered disk a flow uses, and what for. An empty id is a role nobody chose yet.</summary>
public sealed record FlowDisk(string Id, string Use);

public sealed record ProductFlow(string Id, string Glyph, string Title, string Summary, FlowMaturity Maturity,
    IReadOnlyList<IReadOnlyList<FlowBlock>> Stages)
{
    public IReadOnlyList<FlowDisk> Disks { get; init; } = [];
    /// <summary>
    /// What is still to build or to accept with real equipment (2026-12-01, asked by the user): it stays listed until it
    /// is done, so flows are not made editable or configurable before they work.
    /// </summary>
    public IReadOnlyList<string> Gaps { get; init; } = [];
}

/// <summary>A row of «Ahora»: what this flow has pending, with its action. <see cref="Blocked"/> says why it cannot run.</summary>
public sealed record FlowItem(string Id, string Flow, string Glyph, string Title, string Detail, string Action, Action? Run, string? Blocked = null);

/// <summary>What the person does for a flow to work: choose a disk nobody chose, connect one that is away.</summary>
public sealed record FlowNextStep(string Id, string Text, string Label, Action? Run);

/// <summary>
/// What Flujos reads from the engine and keeps between visits, like the Mac model's `recipeSummary`, `finals` and
/// `conversations`. The recipe is read once per engine; finals at most every 15 minutes unless asked (names and sizes
/// only, the same check Inicio makes on Mac).
/// </summary>
public static class FlowData
{
    public static JsonNode? Recipe { get; set; }
    public static JsonNode? Conversations { get; set; }
    public static JsonNode? Finals { get; set; }
    public static DateTimeOffset? FinalsCheckedAt { get; set; }
    public static bool FinalsChecking { get; set; }
    public static string? RecipeError { get; set; }
    /// <summary>The engine the recipe came from: another one (the maqueta became live) reads it again.</summary>
    public static IEngineCalls? ReadFrom { get; set; }
}

/// <summary>
/// The flows nüün has, with this person's disks (FlowsView.swift `productFlows`). Nothing here starts anything: plans
/// stay the only way to act. Each flow's blocks come from the recipe (`recipe` → `flows`, generated and validated by
/// `nuun_recipe::flows`); this only adds what is live here: disk names, counts and settings. Maturity, disks and gaps
/// are this app's state of each flow on Windows, not recipe data.
/// </summary>
public static class FlowCatalog
{
    /// <summary>The archive the plans use: the one chosen for Ingreso, else the first registered archive.</summary>
    public static Volume? Archive(AppState state) => Pick(state, VolumeRole.Archive, state.Archive);

    /// <summary>The editing disk: the one chosen for Ingreso, else the first registered work disk.</summary>
    public static Volume? Work(AppState state) => Pick(state, VolumeRole.Work, state.Work);

    static Volume? Pick(AppState state, VolumeRole role, string? chosen)
    {
        var volumes = state.Snapshot.Volumes.Where(v => v.Role == role).ToList();
        return volumes.FirstOrDefault(v => v.Name == chosen) ?? volumes.FirstOrDefault();
    }

    static string Name(AppState state, string id, string fallback) =>
        state.Snapshot.Volumes.FirstOrDefault(v => v.Id == id && id.Length > 0)?.Name ?? fallback;

    public static IReadOnlyList<ProductFlow> All(AppState state)
    {
        var archive = Archive(state);
        var work = Work(state);
        var archiveId = archive?.Id ?? "";
        var workId = work?.Id ?? "";
        var backup = archive?.Name ?? Loc.T("Respaldo");
        var editing = work?.Name ?? Loc.T("Disco de edición");
        var cards = (state.Engine.IsFixture ? state.Snapshot.Cards : state.LiveCards ?? []).Count;
        var groups = J.Arr(FlowData.Finals, "groups");
        var due = groups.Sum(g => J.I(g, "pending"));
        var waiting = groups.Sum(g => J.I(g, "waiting"));
        var mediaDisks = new[] { new FlowDisk(archiveId, Loc.T("Respaldo")), new FlowDisk(workId, Loc.T("Edición")) };
        var conversationArchive = J.S(FlowData.Conversations, "archive", "id");
        var conversationWorking = J.S(FlowData.Conversations, "working", "volume_id");
        var diskNames = new Dictionary<string, string>
        {
            ["archive"] = backup,
            ["work"] = editing,
            ["conversations_archive"] = Name(state, conversationArchive, Loc.T("Respaldo")),
            ["conversations_working"] = Name(state, conversationWorking, Loc.T("Copia de trabajo")),
        };
        var connected = cards > 0 ? Loc.F("Conectadas: {0}", cards) : Loc.T("Ninguna conectada");
        var live = new Dictionary<string, FlowBlockLive>
        {
            ["camera.card"] = new(Detail: connected),
            ["photos.card"] = new(Detail: connected),
            ["drone.card"] = new(Detail: connected),
            ["stalker.release_source"] = state.Snapshot.Integrations.RetainStalkerSource
                ? new(Detail: Loc.T("Desactivado en Ajustes → Capturas"), Step: FlowStep.Manual) : new(),
            ["finals.finals"] = new(Title: Loc.F("Finales en {0}", editing), Detail: Loc.F("Esperan publicarse: {0}", waiting)),
            ["finals.publish"] = new(Detail: Loc.F("Por respaldar: {0}", due)),
            ["finals.release_work"] = new(Title: Loc.F("Liberar de {0}", editing)),
        };
        var recipeFlows = J.Arr(FlowData.Recipe, "flows");

        IReadOnlyList<IReadOnlyList<FlowBlock>> Stages(string flow)
        {
            var declared = recipeFlows.FirstOrDefault(f => J.S(f, "id") == flow);
            if (declared is null) return [];
            return J.Arr(declared, "stages").Select(stage => (IReadOnlyList<FlowBlock>)J.Arr(stage).Select(block =>
            {
                var change = live.GetValueOrDefault($"{flow}.{J.S(block, "id")}") ?? new FlowBlockLive();
                var disk = J.S(block, "disk");
                return new FlowBlock(
                    FlowWords.Glyph(J.S(block, "symbol")),
                    change.Title ?? (diskNames.TryGetValue(disk, out var named) ? named : J.S(block, "title")),
                    change.Detail ?? J.S(block, "detail"),
                    change.Step ?? FlowWords.Step(J.S(block, "step")),
                    J.Strings(block, "recognizes"));
            }).ToList()).ToList();
        }

        // Windows: what this client still lacks for each flow, apart from the Mac's own gaps (windows-parity §4, §6 W2–W7).
        var Physical = Loc.T("En Windows: la corrida física con una SD y un disco reales (W2, release gates)");
        var known = new List<ProductFlow>
        {
            new("camera", FlowWords.Glyph("video"), Loc.T("Video de cámara"),
                Loc.T("Del SD al respaldo y al disco de edición. La tarjeta queda libre sólo cuando las copias requeridas están verificadas."),
                FlowMaturity.ToValidate, Stages("camera"))
            {
                Disks = mediaDisks,
                Gaps = (string[])[Loc.T("Guardar con una SD real en el día a día (puerta física de release)"), Loc.T("Cobertura del EDICION contra el respaldo"), Physical],
            },
            new("stalker", FlowWords.Glyph("record.circle"), Loc.T("Capturas Stalker"),
                Loc.T("Sesiones terminadas, siempre como bundle completo. El original local se libera sólo si Clipper confirma que puede seguir sin él."),
                FlowMaturity.InUse, Stages("stalker"))
            {
                Disks = mediaDisks,
                Gaps = (string[])[Loc.T("Silenciar los sonidos mientras Stalker graba (decisión pendiente)"),
                        Loc.T("En Windows: Stalker no graba aquí todavía; sin biblioteca de capturas no hay sesiones que guardar")],
            },
            new("finals", FlowWords.Glyph("checkmark.seal"), Loc.T("Finales"),
                Loc.T("Respalda las entregas del proyecto y conserva en edición las que todavía vas a publicar."),
                FlowMaturity.ToValidate, Stages("finals"))
            {
                Disks = (FlowDisk[])[new FlowDisk(workId, Loc.T("Finales")), new FlowDisk(archiveId, Loc.T("Respaldo"))],
                Gaps = (string[])[Loc.T("Aceptación física del respaldo y la liberación de publicados"),
                        Loc.T("En Windows: «Mover al respaldo…» se revisa y aplica como recorrido de un paso; falta recorrerlo en ventana"),
                        Loc.T("En Windows: el cierre sólo sin Clipper configurado; el retiro de Clipper y la hoja para elegir entregas siguen en la Mac")],
            },
            new("music", FlowWords.Glyph("music.note.list"), Loc.T("Música"),
                Loc.T("Un enlace se descarga a una carpeta de Descargas; la tanda se copia al SSD de música y se verifica, y sólo entonces Descargas va a la Papelera. La carpeta de trabajo del SSD se respalda entera, en un solo sentido: sólo lo nuevo o cambiado, sin borrar nada del respaldo."),
                FlowMaturity.ToValidate, Stages("music"))
            {
                Disks = (FlowDisk[])[new FlowDisk("", Loc.T("Trabajo de música")), new FlowDisk("", Loc.T("Respaldo de música"))],
                Gaps = (string[])[Loc.T("Aplicar una tanda real con el SSD de música y comprobar la Papelera"),
                        Loc.T("Primer respaldo real de la carpeta de trabajo y una segunda pasada sin cambios"),
                        Loc.T("Respaldo automático al conectar: hoy se revisa y se aplica desde «Poner al día»"),
                        Loc.T("Probar una URL por descargador y abrir enlaces con dos perfiles de Brave"),
                        Loc.T("En Windows: los destinos de música, las tandas (download_batch_*) y el respaldo vivo (living_*)")],
            },
            new("conversations", FlowWords.Glyph("bubble.left.and.text.bubble.right"), Loc.T("Conversaciones"),
                Loc.T("Las conversaciones de agentes se respaldan en el disco activo, sólo lo nuevo, y opcionalmente se mantiene una copia de trabajo en un SSD portable."),
                FlowMaturity.ToValidate, Stages("conversations"))
            {
                Disks = (FlowDisk[])[new FlowDisk(conversationArchive, Loc.T("Respaldo de conversaciones")), new FlowDisk(conversationWorking, Loc.T("Copia de conversaciones"))],
                Gaps = (string[])[Loc.T("Aceptar la tarjeta de conversaciones en ventana en la M4"),
                        Loc.T("En Windows: «Respaldar ahora» y la exportación corren como recorrido de un paso; falta verlos en ventana")],
            },
            new("workcopy", FlowWords.Glyph("arrow.triangle.2.circlepath"), Loc.T("Copias entre discos"),
                Loc.T("Trabajo de un disco de edición a otro: el plan compara con los recibos y copia sólo lo nuevo o cambiado."),
                FlowMaturity.ToValidate, Stages("workcopy"))
            {
                Gaps = (string[])[Loc.T("Medir un plan incremental con miles de archivos y pocos nuevos"),
                        Loc.T("En Windows: las sugerencias de la suite que eligen los discos (agente en named pipe, W6)")],
            },
            new("photos", FlowWords.Glyph("photo"), Loc.T("Fotos"),
                Loc.T("RAW y JPG viajan juntos al respaldo general por tipo y fecha. Primero se respalda y después se criba en Kyū."),
                FlowMaturity.ToValidate, Stages("photos"))
            {
                Disks = mediaDisks,
                Gaps = (string[])[Loc.T("Sólo vista previa: falta una tarjeta de fotos real")],
            },
            new("audio", FlowWords.Glyph("waveform"), Loc.T("Audio grabado"),
                Loc.T("Una grabadora como la H6 pide su disco de audio; sin él hay que confirmar la excepción para esa operación."),
                FlowMaturity.ToValidate, Stages("audio"))
            {
                Disks = (FlowDisk[])[new FlowDisk(archiveId, Loc.T("Respaldo"))],
                Gaps = (string[])[Loc.T("Sólo fixtures: falta una tarjeta H6 real y SONIDO")],
            },
            new("drone", FlowWords.Glyph("airplane"), Loc.T("Dron y misiones"),
                Loc.T("El dispositivo se reconoce por su EXIF, nunca por la marca o la carpeta. Las fotos de una misión van a su sesión y su JPG a Atlas; la tarjeta se libera sólo si el registro de misiones cubre todas sus fotos."),
                FlowMaturity.ToValidate, Stages("drone"))
            {
                Disks = mediaDisks,
                Gaps = (string[])[Loc.T("Atlas aún no lee el handoff"), Loc.T("En Windows: incorporar los exports de misiones (missions_incorporate)"), Physical],
            },
            new("living", FlowWords.Glyph("folder.badge.gearshape"), Loc.T("Carpetas vivas"),
                Loc.T("Producción y samples que cambian: copiar sólo lo nuevo, sin renombrar, sin limpiar el origen y sin propagar borrados. El motor ya lo hace; mix y conversaciones lo usan."),
                FlowMaturity.ToValidate, Stages("living"))
            {
                Disks = (FlowDisk[])[new FlowDisk(archiveId, Loc.T("Respaldo de carpetas vivas"))],
                Gaps = (string[])[Loc.T("Elegir y registrar una carpeta desde la app (hoy sólo por CLI)"),
                        Loc.T("Ver el informe de referencias de Ableton antes de copiar"),
                        Loc.T("Abrir en Ableton el set respaldado del piloto")],
            },
        };
        // A flow the recipe adds is data too: it shows with its blocks, as not built yet here.
        var ids = known.Select(f => f.Id).ToHashSet();
        foreach (var flow in recipeFlows)
        {
            var id = J.S(flow, "id");
            if (id.Length == 0 || ids.Contains(id)) continue;
            known.Add(new ProductFlow(id, FlowWords.Glyph(J.S(flow, "symbol")), J.S(flow, "title") is { Length: > 0 } title ? title : id,
                J.S(flow, "summary"), FlowMaturity.Planned, Stages(id)));
        }
        return known;
    }

    /// <summary>What a person sees: the flows that work here, and Stalker only with a Stalker library on this PC.</summary>
    public static IReadOnlyList<ProductFlow> UserFlows(AppState state, IReadOnlyList<ProductFlow> flows) =>
        flows.Where(f => f.Maturity != FlowMaturity.Planned
            && (f.Id != "stalker" || state.Snapshot.Integrations.CaptureOverride.Length > 0)).ToList();

    /// <summary>Every registered disk and the flows that use it, plus roles a flow needs that nobody chose.</summary>
    public static IReadOnlyList<(Volume? Disk, IReadOnlyList<(ProductFlow Flow, string Use)> Uses)> DiskUses(AppState state, IReadOnlyList<ProductFlow> flows)
    {
        var result = state.Snapshot.Volumes
            .Select(disk => ((Volume?)disk, (IReadOnlyList<(ProductFlow, string)>)flows
                .SelectMany(flow => flow.Disks.Where(d => d.Id == disk.Id).Select(d => (flow, d.Use))).ToList()))
            .ToList();
        var known = state.Snapshot.Volumes.Select(v => v.Id).ToHashSet();
        var unchosen = flows.SelectMany(flow => flow.Disks.Where(d => !known.Contains(d.Id)).Select(d => (flow, d.Use))).ToList();
        if (unchosen.Count > 0) result.Add((null, unchosen));
        return result;
    }

    /// <summary>
    /// One step per disk nobody chose (with where it is chosen) and per chosen disk that is not connected
    /// (FlowsView.swift `flowNextSteps`).
    /// </summary>
    public static IReadOnlyList<FlowNextStep> NextSteps(AppState state, MainWindow shell, ProductFlow flow)
    {
        var steps = new List<FlowNextStep>();
        for (var index = 0; index < flow.Disks.Count; index++)
        {
            var disk = flow.Disks[index];
            var volume = state.Snapshot.Volumes.FirstOrDefault(v => v.Id == disk.Id && disk.Id.Length > 0);
            if (volume is null)
            {
                var section = flow.Id == "conversations" ? "conversations" : "disks";
                steps.Add(new FlowNextStep($"choose:{index}", Loc.F("Elige el disco de {0}", disk.Use), Loc.T("Elegir…"),
                    () => shell.OpenSettings(section)));
                continue;
            }
            if (!volume.Online) steps.Add(new FlowNextStep($"connect:{index}", Loc.F("Conecta {0} ({1})", volume.Name, disk.Use), "", null));
        }
        return steps;
    }

    /// <summary>
    /// What each flow has pending now, the rows «Poner al día» lists on Mac with the same action. On Windows the batch
    /// is not here yet (W3), so these are the rows this client can read: connected cards nüün knows, finals to back up
    /// and jobs that wait on the person.
    /// </summary>
    public static IReadOnlyList<FlowItem> Pending(AppState state, MainWindow shell)
    {
        var items = new List<FlowItem>();
        if (!state.Engine.IsFixture)
        {
            foreach (var card in state.LiveCards ?? [])
            {
                if (!card.HasHint) continue;
                var chosen = card;
                items.Add(new FlowItem("card:" + card.Path, "camera", "\uE7F1", card.Name,
                    Presentation.Recommendation(card.Recommendation), Loc.T("Asignar y planear"), () =>
                    {
                        state.ChooseSource(chosen);
                        shell.Navigate("ingest");
                    }));
            }
        }
        foreach (var group in J.Arr(FlowData.Finals, "groups"))
        {
            if (J.D(group, "pending") <= 0) continue;
            var folder = J.S(group, "published_folder");
            var folderKey = J.S(group, "folder");
            // Without a published folder the engine refuses the plan (`no_published_folder`): the row says what to do.
            var blocked = folder.Length > 0 ? null
                : J.Arr(group, "subfolders").Count == 0
                    ? Loc.T("Sin carpeta de publicados: crea una (p. ej. 03_subidos) y elígela en Carpetas de finales")
                    : Loc.T("Sin carpeta de publicados: elígela en Carpetas de finales");
            items.Add(new FlowItem("finals:" + J.S(group, "folder"), "finals", "\uE714",
                Loc.F("Finales publicados · {0}", ProfileName(state, J.S(group, "profile"))),
                Presentation.Bytes((long)J.D(group, "pending_bytes")), Loc.T("Preparar plan"), () => _ = Nuun.Pages.FlowRun.CatchUpState.StartFinalsAsync(state, shell, folderKey), blocked));
        }
        foreach (var job in state.Snapshot.Jobs.Where(j => j.NeedsAttention || j.Resumable))
            items.Add(new FlowItem("job:" + job.Id, "camera", "\uE81C", job.Title, Presentation.JobState(job.State), Loc.T("Ver actividad"),
                () => shell.ShowLibrary("activity")));
        return items;
    }

    /// <summary>The ID stays in folders and receipts; people read the name they gave it.</summary>
    public static string ProfileName(AppState state, string id) =>
        state.Snapshot.Profiles.FirstOrDefault(p => p.Id == id)?.Name is { Length: > 0 } name ? name : id;
}
