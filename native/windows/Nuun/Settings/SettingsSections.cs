using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Ui;
using static Nuun.Settings.SettingsKit;

namespace Nuun.Settings;

/// <summary>
/// The sections of Ajustes with the Mac's texts (SettingsView.swift). Each builds from what the state knows now and
/// writes through the engine (`state.Calls`); Suite and Cuenta explain that the suite agent does not run on Windows yet.
/// </summary>
static class SettingsSections
{
    // ---------- Perfiles ----------

    public static UIElement Profiles(SettingsContext context)
    {
        var state = context.State;
        var profiles = state.Snapshot.Profiles;
        var column = UI.Column(Space.S12,
            Heading(Glyphs.Profile, "Perfiles y espacios de trabajo"),
            Body("Un perfil es un canal o contexto creativo (por ejemplo, tu canal o una marca). El proyecto y país/ciudad siguen siendo independientes."),
            NoEngine(state));

        var id = Field("ID: mi-canal", "", "ID del perfil");
        var name = Field("Nombre: Mi canal", "", "Nombre del perfil");
        var raw = Field("Carpeta de raws: mi-canal_raw", "", "Carpeta de raws");
        var clipper = Field("Perfil en Clipper: mi-canal", "", "Perfil en Clipper");
        var work = VolumeChoice(state, VolumeRole.Work, "SSD sugerido");
        var archive = VolumeChoice(state, VolumeRole.Archive, "Respaldo sugerido");
        void Load(EngineProfile? profile)
        {
            id.Text = profile?.Id ?? "";
            name.Text = profile?.Name ?? "";
            raw.Text = profile?.RawDir ?? "";
            clipper.Text = profile?.ClipperProfile ?? "";
            Select(work, profile?.Work ?? state.Work ?? "");
            Select(archive, profile?.Archive ?? state.Archive ?? "");
        }
        Load(profiles.FirstOrDefault());

        foreach (var profile in profiles)
        {
            var edit = UI.Button("Editar", () => Load(profile));
            AutomationProperties.SetName(edit, $"Editar {profile.Name}");
            var row = UI.Columns(
                (UI.Icon(Glyphs.Folder, 15), new GridLength(24)),
                (UI.Row(Space.S8, UI.Text(profile.Name), UI.Text(profile.Id, TextRole.Muted, 12)), new GridLength(1, GridUnitType.Star)),
                (UI.Text(profile.RawDir, TextRole.Mono), GridLength.Auto),
                (edit, GridLength.Auto));
            row.ColumnSpacing = Space.S8;
            column.Children.Add(row);
            column.Children.Add(UI.Rule());
        }
        if (profiles.Count == 0)
            column.Children.Add(Caption("Aún no hay perfiles guardados. Crea uno: sus raws van a ID_raw hasta que elijas otra carpeta."));

        var fresh = UI.Button("Nuevo", () => Load(null), glyph: Glyphs.Add);
        column.Children.Add(UI.Columns((Subheading("Configurar perfil"), new GridLength(1, GridUnitType.Star)), (fresh, GridLength.Auto)));
        var pair = UI.Columns((id, new GridLength(1, GridUnitType.Star)), (name, new GridLength(1, GridUnitType.Star)));
        pair.ColumnSpacing = Space.S8;
        column.Children.Add(pair);
        column.Children.Add(raw);
        column.Children.Add(Caption("Ruta relativa dentro del espacio de trabajo del SSD. Se añade /PROYECTO. Cambiarla no mueve copias anteriores ni cambia planes ya revisados."));
        column.Children.Add(clipper);
        column.Children.Add(Caption("Cómo se llama este perfil en Clipper. Vacío: sin indicar, y Clipper decide por su cuenta. No cambia rutas ni copias anteriores."));
        column.Children.Add(work);
        column.Children.Add(archive);

        var save = UI.Button("Guardar perfil", null, prominent: true);
        void Enable() => save.IsEnabled = state.Calls.IsLive && id.Text.Trim().Length > 0 && name.Text.Trim().Length > 0 && raw.Text.Trim().Length > 0;
        foreach (var box in new[] { id, name, raw }) box.TextChanged += (_, _) => Enable();
        Enable();
        save.Click += async (_, _) =>
        {
            var trimmed = clipper.Text.Trim();
            var parameters = new JsonObject
            {
                ["id"] = id.Text.Trim(), ["name"] = name.Text.Trim(), ["raw_dir"] = raw.Text.Trim(),
                ["work"] = Chosen(work), ["archive"] = Chosen(archive),
                ["clipper_profile"] = trimmed.Length == 0 ? null : trimmed,
            };
            await context.RunAsync("Guardando perfil", () => state.Calls.WriteAsync("save_profile", parameters),
                "Perfil guardado; los planes anteriores no cambian");
        };
        column.Children.Add(save);
        column.Children.Add(Caption("Ejemplo: SSD / 001_proyectos / mi-canal_raw / PROYECTO. Los discos sugeridos se aplican al elegir el perfil; el plan siempre muestra los destinos reales."));
        return column;
    }

    /// <summary>A disk of one role, or «Sin sugerencia» (the Mac's `SkinSelect`). Each item carries the volume's id.</summary>
    static ComboBox VolumeChoice(AppState state, VolumeRole role, string title)
    {
        var box = new ComboBox { Header = title, MinWidth = 260, HorizontalAlignment = HorizontalAlignment.Left };
        box.Items.Add(new ComboBoxItem { Content = "Sin sugerencia", Tag = "" });
        foreach (var volume in state.Snapshot.Volumes.Where(v => v.Role == role))
            box.Items.Add(new ComboBoxItem { Content = volume.Name, Tag = volume.Id });
        box.SelectedIndex = 0;
        AutomationProperties.SetName(box, title);
        return box;
    }

    static void Select(ComboBox box, string id)
    {
        var item = box.Items.OfType<ComboBoxItem>().FirstOrDefault(i => (string)i.Tag == id)
            ?? box.Items.OfType<ComboBoxItem>().FirstOrDefault(i => (string?)i.Content == id);
        box.SelectedItem = item ?? box.Items[0];
    }

    static string Chosen(ComboBox box) => (box.SelectedItem as ComboBoxItem)?.Tag as string ?? "";

    // ---------- Discos ----------

    public static UIElement Disks(SettingsContext context)
    {
        var state = context.State;
        var live = state.Calls.IsLive;
        var column = UI.Column(Space.S12, Heading(Glyphs.Disk, "Discos registrados"), NoEngine(state));

        var addArchive = UI.Button("Añadir disco de respaldo…", () => _ = RegisterAsync(context, "archive"), glyph: Glyphs.Add);
        var addWork = UI.Button("Añadir SSD para editar…", () => _ = RegisterAsync(context, "work"), glyph: Glyphs.Add);
        addArchive.IsEnabled = addWork.IsEnabled = state.RustBinary is not null;
        column.Children.Add(UI.Row(Space.S8, addArchive, addWork));
        var adopt = UI.Button("Adoptar este disco…", () => _ = AdoptAsync(context));
        adopt.IsEnabled = live;
        column.Children.Add(adopt);

        var device = Field("M1, M4…", "", "Nombre de este dispositivo", 180);
        var saveName = UI.Button("Guardar nombre", null);
        var deviceNote = Caption("Se crea al registrar el primer disco en la suite.");
        var current = "";
        void Enable() => saveName.IsEnabled = live && device.Text.Trim().Length > 0 && device.Text.Trim() != current;
        device.TextChanged += (_, _) => Enable();
        Enable();
        saveName.Click += async (_, _) =>
        {
            var chosen = device.Text.Trim();
            JsonNode? answer = null;
            var ok = await context.RunAsync("Guardando el nombre de este dispositivo", async () =>
            {
                answer = await state.Calls.WriteAsync("suite_device", new JsonObject { ["name"] = chosen });
                if (EngineValues.Text(answer, "state") != "ok")
                    throw new EngineFailure("device_unavailable", EngineValues.Text(answer, "message", "La suite no aceptó el nombre."));
            });
            if (ok)
            {
                current = EngineValues.Text(answer?["device"], "name", chosen);
                state.Notify($"Este dispositivo se llama {current}");
                deviceNote.Text = "Así lo ve la suite en los discos que registra esta máquina.";
                Enable();
            }
        };
        var nameRow = UI.Row(Space.S8, UI.Text("Nombre de este dispositivo"), device, saveName);
        foreach (var child in nameRow.Children.OfType<FrameworkElement>()) child.VerticalAlignment = VerticalAlignment.Center;
        column.Children.Add(nameRow);
        column.Children.Add(deviceNote);
        if (live) _ = PeekDeviceAsync();
        async Task PeekDeviceAsync()
        {
            try
            {
                var answer = await state.Calls.ReadAsync("suite_device", new JsonObject { ["peek"] = true });
                if (EngineValues.Text(answer, "state") != "ok") return;
                current = EngineValues.Text(answer?["device"], "name");
                device.Text = current;
                deviceNote.Text = "Así lo ve la suite en los discos que registra esta máquina.";
                Enable();
            }
            catch (EngineFailure) { /* No device yet: the note already says when it is created. */ }
        }

        foreach (var volume in state.Snapshot.Volumes)
        {
            var online = volume.Online;
            var where = UI.Text(volume.Root.Length == 0 ? volume.Prefix : $"{volume.Root.TrimEnd('\\', '/')}\\{volume.Prefix}", TextRole.Mono);
            where.IsTextSelectionEnabled = true;
            where.TextTrimming = TextTrimming.CharacterEllipsis;
            var row = UI.Columns(
                (UI.Icon(online ? Glyphs.Disk : Glyphs.DiskOff, 16, online ? "success" : "muted"), new GridLength(24)),
                (UI.Column(0, UI.Text(volume.Name, TextRole.Heading, 14), where), new GridLength(1, GridUnitType.Star)),
                (UI.Text(volume.Role == VolumeRole.Archive ? "Respaldo" : "Edición"), GridLength.Auto),
                (UI.Text(online ? "Conectado" : "Ausente", TextRole.Muted, 12), GridLength.Auto));
            row.ColumnSpacing = Space.S8;
            column.Children.Add(row);

            var register = UI.Button("Registrar en la suite", () => _ = context.RunAsync("Registrando disco en la suite",
                () => state.Calls.WriteAsync("suite_register_volume", new JsonObject
                {
                    ["root"] = volume.Root, ["role"] = volume.Role == VolumeRole.Archive ? "archive" : "work", ["label"] = volume.Name,
                }), "Disco registrado en la suite"));
            var publish = UI.Button("Publicar índice…", () => _ = PublishAsync(context, volume));
            register.IsEnabled = live;
            publish.IsEnabled = live && online;
            column.Children.Add(UI.Row(Space.S8, register, publish));
            column.Children.Add(UI.Rule());
        }

        var archiveName = state.Archive is { Length: > 0 } chosenArchive ? chosenArchive
            : state.Snapshot.Volumes.FirstOrDefault(v => v.Role == VolumeRole.Archive && v.Online)?.Name;
        var backup = UI.Button("Respaldar catálogo y perfiles", null);
        backup.IsEnabled = live && archiveName is not null;
        backup.Click += async (_, _) =>
        {
            JsonNode? answer = null;
            if (await context.RunAsync("Respaldando catálogo y perfiles",
                    async () => answer = await state.Calls.WriteAsync("backup_metadata", new JsonObject { ["archive"] = archiveName })))
                state.Notify("Catálogo completo verificado en " + EngineValues.Text(answer, "path"));
        };
        column.Children.Add(backup);
        column.Children.Add(Caption("Incluye proyectos, etiquetas, perfiles, decisiones y registro de operaciones. También se guarda después del ingreso y antes/después de liberar."));
        return column;
    }

    /// <summary>The Mac's «Añadir disco…»: the folder chosen is the root; its name is the disk's. Only the catalog changes.</summary>
    static async Task RegisterAsync(SettingsContext context, string role)
    {
        if (await PickFolderAsync(context.Window) is not { } root) return;
        var name = Path.GetFileName(root.TrimEnd('\\', '/'));
        if (name.Length == 0) name = new DriveInfo(root).VolumeLabel is { Length: > 0 } label ? label : root.TrimEnd('\\', ':');
        var problem = await context.State.RegisterDestinationAsync(name, role, root, null, false);
        if (problem is not null) context.State.Report(problem);
        else context.State.Notify("Disco registrado");
    }

    /// <summary>«Adoptar este disco…» (`suite_adopt_volume`): reads the disk's portable index and says what it found.</summary>
    static async Task AdoptAsync(SettingsContext context)
    {
        if (await PickFolderAsync(context.Window) is not { } root) return;
        JsonNode? answer = null;
        if (!await context.RunAsync("Leyendo índice portátil",
                async () => answer = await context.State.Calls.WriteAsync("suite_adopt_volume", new JsonObject { ["root"] = root })))
            return;
        var message = EngineValues.Text(answer, "message");
        var label = EngineValues.Text(answer?["volume"], "label", EngineValues.Text(answer, "label", Path.GetFileName(root.TrimEnd('\\'))));
        await SkinDialog.InformAsync(context.XamlRoot, $"Disco {label}",
            message.Length > 0 ? message : $"Estado: {EngineValues.Text(answer, "state", "leído")}. Lo que el índice trae ya está en el catálogo de este equipo.");
    }

    static async Task PublishAsync(SettingsContext context, Volume volume)
    {
        if (!await SkinDialog.ConfirmAsync(context.XamlRoot, "Publicar el índice en el disco",
                "El índice incluirá nombres y rutas relativas de las copias catalogadas en este disco, junto con los proyectos asociados.", "Publicar"))
            return;
        JsonNode? answer = null;
        if (await context.RunAsync("Publicando índice portátil", async () => answer = await context.State.Calls.WriteAsync("suite_publish_index",
                new JsonObject { ["root"] = volume.Root, ["include_personal"] = true })))
            context.State.Notify($"Índice publicado · {EngineValues.Number(answer, "file_count")} archivos en {EngineValues.Number(answer, "dataset_count")} grupos");
    }

    // ---------- Suite y Cuenta ----------

    public static UIElement Suite(SettingsContext context) => UI.Column(Space.S12,
        Heading(Glyphs.Suite, "Agente de la suite"),
        Body("Un solo agente por máquina guarda la identidad de este dispositivo y la comparte con tus otras máquinas. nüün funciona igual sin él."),
        UI.Row(Space.S8, UI.Icon("\uE9AE", 16, "muted"), UI.Text("El agente de la suite todavía no corre en Windows")),
        Caption("Mientras tanto, nüün registra discos y nombra este dispositivo por su cuenta (Ajustes → Discos); cuando el agente llegue, toma esa identidad tal como está."),
        Caption("Instalar sólo ocurrirá cuando lo pidas aquí. nüün nunca arranca su propia copia del agente."));

    public static UIElement Account(SettingsContext context) => UI.Column(Space.S12,
        Heading(Glyphs.Account, "Cuenta"),
        Body("La cuenta de la suite (espacio en la nube y dispositivos vinculados) la maneja el agente de la suite."),
        EmptyState.Build(Glyphs.Account, "El agente de la suite todavía no corre en Windows, así que aquí no hay cuenta que mostrar. nüün funciona completa sin ella."));

    // ---------- Conversaciones ----------

    public static UIElement Conversations(SettingsContext context) => UI.Column(Space.S12,
        Heading(Glyphs.Conversations, "Conversaciones"),
        Body("Respalda el historial de tus agentes (Claude Code, Codex, Claude) en un disco de respaldo, en una carpeta por dispositivo. Nunca credenciales, ajustes ni cachés. Nada sale de este equipo sin que lo decidas aquí."),
        Banner.Build(BannerTone.Info, "En Windows este respaldo todavía no está conectado: falta leer dónde guarda cada agente su historial en este sistema. Hasta entonces no se copia nada."));

    // ---------- Ingreso ----------

    public static UIElement Ingest(SettingsContext context)
    {
        var column = UI.Column(Space.S12,
            Heading(Glyphs.Ingest, "Ingreso"),
            Caption("Entrada → Flujo → Resultado. El botón final autoriza el plan mostrado, incluida la limpieza verificada que hayas elegido. Las excepciones se resuelven en la misma pantalla."),
            Switch("Inspeccionar automáticamente la SD al abrir Ingreso", AppPreferences.AutoInspect, on => AppPreferences.AutoInspect = on),
            Caption("Desactivado: elegir una fuente no recorre sus archivos hasta que abres Contenido o revisas el plan."),
            UI.Rule(),
            Switch("Mostrar el importador rápido al conectar una tarjeta", AppPreferences.ShowQuickImporter, on => AppPreferences.ShowQuickImporter = on),
            Caption("Sólo con un disco de respaldo o de trabajo conectado. No inicia copias ni limpia automáticamente."),
            UI.Rule(),
            Switch("Al cerrar la ventana, seguir en el área de notificación", AppPreferences.KeepInTray, on => AppPreferences.KeepInTray = on),
            Caption("Con una copia u otra acción en curso, cerrar la ventana siempre la oculta: la operación sigue y su fin llega como aviso. Para salir, usa «Salir» en el menú del ícono; una copia se pausa en un punto recuperable antes de cerrar."));
        if (AppPreferences.ShowDevelopment)
            column.Children.Add(Banner.Build(BannerTone.Warning, "En desarrollo: el cliente de Windows guarda estas dos preferencias, pero todavía no inspecciona solo ni abre el importador rápido al conectar una tarjeta."));
        return column;
    }

    // ---------- Capturas ----------

    public static UIElement Captures(SettingsContext context)
    {
        var state = context.State;
        var settings = state.Snapshot.Integrations;
        var live = state.Calls.IsLive;
        var library = Field("Carpeta de capturas Stalker", settings.CaptureOverride, "Carpeta de capturas Stalker");
        var clipper = Field("Ejecutable de Clipper (para dependencias y reenlace)", settings.ClipperExecutable, "Ejecutable de Clipper");
        var retain = new ToggleSwitch { Header = "Conservar el original Stalker después del respaldo", IsOn = settings.RetainStalkerSource, OnContent = "Sí", OffContent = "No" };
        Task Save() => context.RunAsync("Actualizando bibliotecas de Stalker", () => state.Calls.WriteAsync("integration_settings", new JsonObject
        {
            ["capture_override"] = library.Text.Trim(), ["clipper_executable"] = clipper.Text.Trim(), ["retain_stalker_source"] = retain.IsOn,
        }), "Bibliotecas de Stalker actualizadas");
        var choose = UI.Button("Elegir biblioteca…", async () =>
        {
            if (await PickFolderAsync(context.Window) is { } folder) { library.Text = folder; await Save(); }
        }, glyph: Glyphs.Folder);
        var save = UI.Button("Guardar y redescubrir bibliotecas", () => _ = Save());
        var chooseClipper = UI.Button("Elegir ejecutable Clipper…", async () =>
        {
            if (await PickExecutableAsync(context.Window) is { } file) { clipper.Text = file; await Save(); }
        });
        foreach (var button in new[] { choose, save, chooseClipper }) button.IsEnabled = live;
        retain.IsEnabled = live;
        retain.Toggled += (_, _) => { if (retain.IsOn != state.Snapshot.Integrations.RetainStalkerSource) _ = Save(); };
        return UI.Column(Space.S12,
            Heading(Glyphs.Capture, "Biblioteca de Stalker"),
            NoEngine(state),
            library,
            UI.Row(Space.S8, choose, save),
            Caption("Vacío: biblioteca publicada por Stalker. Una carpeta manual se añade a la actual y a las anteriores."),
            UI.Rule(),
            clipper,
            chooseClipper,
            Caption("Sin Clipper disponible, proyectos desconectados o exportaciones en cola, liberar espacio queda bloqueado. Guardar usa el botón de arriba."),
            retain,
            Caption("Desactivado: tras verificar el respaldo y el disco de trabajo, se revisa Clipper y se libera el original en el mismo plan. Si hay dependencias desconocidas, colas o fallos, se conserva para liberar después desde Espacio. Las pistas y el bundle completo quedan en el respaldo."),
            Caption("La bandeja sólo ofrece sesiones terminadas. Los originales, micrófono, eventos y pistas se conservan juntos dentro del bundle archivado."));
    }

    // ---------- Idioma ----------

    public static UIElement Language(SettingsContext context) => UI.Column(Space.S12,
        Heading(Glyphs.Language, "Idioma"),
        Body("nüün para Windows está en español. El inglés llega cuando sus textos estén traducidos, como en la Mac; entonces aquí se elige «Igual que el sistema», Español o English."),
        Caption("Los mensajes técnicos del motor pueden aparecer en inglés."));

    // ---------- Diagnóstico ----------

    public static UIElement Diagnostics(SettingsContext context)
    {
        var state = context.State;
        var info = MainWindow.Version;
        var plus = info.IndexOf('+');
        var build = plus >= 0 ? info[(plus + 1)..] : "desde código";
        var engine = UI.Text(state.RustBinary is { } binary ? "Motor en Rust: " + binary : "Sin el motor de nüün en esta instalación: nada puede responder (maqueta).", TextRole.Muted, 12);
        engine.IsTextSelectionEnabled = true;
        engine.TextWrapping = TextWrapping.Wrap;
        var transport = UI.Text(EngineSummary(state), TextRole.Mono);
        transport.IsTextSelectionEnabled = true;
        transport.TextWrapping = TextWrapping.Wrap;
        var buildLine = UI.Text("Build: " + build);
        buildLine.IsTextSelectionEnabled = true;
        var folders = UI.Text($"Estado del motor: {state.StateDirectory ?? "el suyo por omisión"}\nPreferencias de la ventana: {Storage.Root}", TextRole.Mono);
        folders.IsTextSelectionEnabled = true;
        folders.TextWrapping = TextWrapping.Wrap;
        var about = UI.Button("Acerca de nüün", () => { context.Shell.Navigate("about"); context.Shell.BringToFront(); }, glyph: Glyphs.Info);
        return UI.Column(Space.S12,
            Heading(Glyphs.Diagnostics, "Diagnóstico"),
            Switch("Mostrar lo que falta (desarrollo)", AppPreferences.ShowDevelopment, on => AppPreferences.ShowDevelopment = on),
            Caption("Lo que falta construir o probar con equipo real va aparte, en Flujos → En desarrollo. Apagado, nüün se ve como la usaría cualquier persona. Antes de publicar, esa sección debe quedar vacía."),
            UI.Rule(),
            buildLine,
            engine,
            transport,
            folders,
            Caption("Una ventana · cuatro modos · lecturas por un solo proceso del motor y cada escritura en su propio proceso, cancelable."),
            Caption("Instalación local de desarrollo; la firma de distribución sigue siendo un gate de release."),
            about);
    }

    /// <summary>How each read was answered so far: by the long-lived reader (`rpc-serve`) or in one shot (`rpc`), as on Mac.</summary>
    static string EngineSummary(AppState state)
    {
        if (state.Calls is not LiveEngineCalls live || live.AnsweredBy.Count == 0) return "";
        var served = live.AnsweredBy.Where(p => p.Value == "rpc-serve").Select(p => p.Key).Order().ToList();
        var once = live.AnsweredBy.Where(p => p.Value == "rpc").Select(p => p.Key).Order().ToList();
        return "rpc-serve: " + (served.Count == 0 ? "—" : string.Join(", ", served)) + "\nrpc: " + (once.Count == 0 ? "—" : string.Join(", ", once));
    }
}
