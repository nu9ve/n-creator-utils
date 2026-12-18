using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Localization;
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
            Heading(Glyphs.Profile, Loc.T("Perfiles y espacios de trabajo")),
            Body(Loc.T("Un perfil es un canal o contexto creativo (por ejemplo, tu canal o una marca). El proyecto y país/ciudad siguen siendo independientes.")),
            NoEngine(state));

        var id = Field(Loc.T("ID: mi-canal"), "", Loc.T("ID del perfil"));
        var name = Field(Loc.T("Nombre: Mi canal"), "", Loc.T("Nombre del perfil"));
        var raw = Field(Loc.T("Carpeta de raws: mi-canal_raw"), "", Loc.T("Carpeta de raws"));
        var clipper = Field(Loc.T("Perfil en Clipper: mi-canal"), "", Loc.T("Perfil en Clipper"));
        var work = VolumeChoice(state, VolumeRole.Work, Loc.T("SSD sugerido"));
        var archive = VolumeChoice(state, VolumeRole.Archive, Loc.T("Respaldo sugerido"));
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
            var edit = UI.Button(Loc.T("Editar"), () => Load(profile));
            AutomationProperties.SetName(edit, Loc.F("Editar {0}", profile.Name));
            // «Usar» (SettingsView.swift): the profile for the next import, with its suggested disks.
            var profileId = profile.Id;
            var use = UI.Button(Loc.T("Usar"), () =>
            {
                state.SelectProfile(profileId);
                state.Notify(Loc.F("Perfil {0} en uso", profile.Name));
            });
            AutomationProperties.SetName(use, Loc.F("Usar {0}", profile.Name));
            var row = UI.Columns(
                (UI.Icon(Glyphs.Folder, 15), new GridLength(24)),
                (UI.Row(Space.S8, UI.Text(profile.Name), UI.Text(profile.Id, TextRole.Muted, 12)), new GridLength(1, GridUnitType.Star)),
                (UI.Text(profile.RawDir, TextRole.Mono), GridLength.Auto),
                (edit, GridLength.Auto),
                (use, GridLength.Auto));
            row.ColumnSpacing = Space.S8;
            column.Children.Add(row);
            column.Children.Add(UI.Rule());
        }
        if (profiles.Count == 0)
            column.Children.Add(Caption(Loc.T("Aún no hay perfiles guardados. Crea uno: sus raws van a ID_raw hasta que elijas otra carpeta.")));

        var fresh = UI.Button(Loc.T("Nuevo"), () => Load(null), glyph: Glyphs.Add);
        column.Children.Add(UI.Columns((Subheading(Loc.T("Configurar perfil")), new GridLength(1, GridUnitType.Star)), (fresh, GridLength.Auto)));
        var pair = UI.Columns((id, new GridLength(1, GridUnitType.Star)), (name, new GridLength(1, GridUnitType.Star)));
        pair.ColumnSpacing = Space.S8;
        column.Children.Add(pair);
        column.Children.Add(raw);
        column.Children.Add(Caption(Loc.T("Ruta relativa dentro del espacio de trabajo del SSD. Se añade /PROYECTO. Cambiarla no mueve copias anteriores ni cambia planes ya revisados.")));
        column.Children.Add(clipper);
        column.Children.Add(Caption(Loc.T("Cómo se llama este perfil en Clipper. Vacío: sin indicar, y Clipper decide por su cuenta. No cambia rutas ni copias anteriores.")));
        column.Children.Add(work);
        column.Children.Add(archive);

        var save = UI.Button(Loc.T("Guardar perfil"), null, prominent: true);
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
            await context.RunAsync(Loc.T("Guardando perfil"), () => state.Calls.WriteAsync("save_profile", parameters),
                Loc.T("Perfil guardado; los planes anteriores no cambian"));
        };
        column.Children.Add(save);
        column.Children.Add(Caption(Loc.T("Ejemplo: SSD / 001_proyectos / mi-canal_raw / PROYECTO. Los discos sugeridos se aplican al elegir el perfil; el plan siempre muestra los destinos reales.")));
        column.Children.Add(UI.Rule());
        column.Children.Add(Pages.Disks.SuiteProfilesSection.Build(state));
        return column;
    }

    /// <summary>A disk of one role, or «Sin sugerencia» (the Mac's `SkinSelect`). Each item carries the volume's id.</summary>
    static ComboBox VolumeChoice(AppState state, VolumeRole role, string title)
    {
        var box = new ComboBox { Header = title, MinWidth = 260, HorizontalAlignment = HorizontalAlignment.Left };
        box.Items.Add(new ComboBoxItem { Content = Loc.T("Sin sugerencia"), Tag = "" });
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
        var column = UI.Column(Space.S12, Heading(Glyphs.Disk, Loc.T("Discos registrados")), NoEngine(state));

        var addArchive = UI.Button(Loc.T("Añadir disco de respaldo…"), () => _ = RegisterAsync(context, "archive"), glyph: Glyphs.Add);
        var addWork = UI.Button(Loc.T("Añadir SSD para editar…"), () => _ = RegisterAsync(context, "work"), glyph: Glyphs.Add);
        addArchive.IsEnabled = addWork.IsEnabled = state.RustBinary is not null;
        column.Children.Add(UI.Row(Space.S8, addArchive, addWork));
        var adopt = UI.Button(Loc.T("Adoptar este disco…"), () => _ = AdoptAsync(context));
        adopt.IsEnabled = live;
        column.Children.Add(adopt);

        var device = Field("M1, M4…", "", Loc.T("Nombre de este dispositivo"), 180);
        var saveName = UI.Button(Loc.T("Guardar nombre"), null);
        var deviceNote = Caption(Loc.T("Se crea al registrar el primer disco en la suite."));
        var current = "";
        void Enable() => saveName.IsEnabled = live && device.Text.Trim().Length > 0 && device.Text.Trim() != current;
        device.TextChanged += (_, _) => Enable();
        Enable();
        saveName.Click += async (_, _) =>
        {
            var chosen = device.Text.Trim();
            JsonNode? answer = null;
            var ok = await context.RunAsync(Loc.T("Guardando el nombre de este dispositivo"), async () =>
            {
                answer = await state.Calls.WriteAsync("suite_device", new JsonObject { ["name"] = chosen });
                if (EngineValues.Text(answer, "state") != "ok")
                    throw new EngineFailure("device_unavailable", EngineValues.Text(answer, "message", Loc.T("La suite no aceptó el nombre.")));
            });
            if (ok)
            {
                current = EngineValues.Text(answer?["device"], "name", chosen);
                state.Notify(Loc.F("Este dispositivo se llama {0}", current));
                deviceNote.Text = Loc.T("Así lo ve la suite en los discos que registra esta máquina.");
                Enable();
            }
        };
        var nameRow = UI.Row(Space.S8, UI.Text(Loc.T("Nombre de este dispositivo")), device, saveName);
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
                deviceNote.Text = Loc.T("Así lo ve la suite en los discos que registra esta máquina.");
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
                (UI.Text(volume.Role == VolumeRole.Archive ? Loc.T("Respaldo") : Loc.T("Edición")), GridLength.Auto),
                (UI.Text(online ? Loc.T("Conectado") : Loc.T("Ausente"), TextRole.Muted, 12), GridLength.Auto));
            row.ColumnSpacing = Space.S8;
            column.Children.Add(row);

            // A changed serial or a duplicated identity is decided on screen (SuiteVolumeReview), as on the Mac.
            var register = UI.Button(Loc.T("Registrar en la suite"), () => _ = SuiteVolumeReview.RegisterAsync(context, volume));
            var publish = UI.Button(Loc.T("Publicar índice…"), () => _ = PublishAsync(context, volume));
            register.IsEnabled = live;
            publish.IsEnabled = live && online;
            column.Children.Add(UI.Row(Space.S8, register, publish));
            column.Children.Add(UI.Rule());
        }

        var archiveName = state.Archive is { Length: > 0 } chosenArchive ? chosenArchive
            : state.Snapshot.Volumes.FirstOrDefault(v => v.Role == VolumeRole.Archive && v.Online)?.Name;
        var backup = UI.Button(Loc.T("Respaldar catálogo y perfiles"), null);
        backup.IsEnabled = live && archiveName is not null;
        backup.Click += async (_, _) =>
        {
            JsonNode? answer = null;
            if (await context.RunAsync(Loc.T("Respaldando catálogo y perfiles"),
                    async () => answer = await state.Calls.WriteAsync("backup_metadata", new JsonObject { ["archive"] = archiveName })))
                state.Notify(Loc.F("Catálogo completo verificado en {0}", EngineValues.Text(answer, "path")));
        };
        column.Children.Add(backup);
        column.Children.Add(Caption(Loc.T("Incluye proyectos, etiquetas, perfiles, decisiones y registro de operaciones. También se guarda después del ingreso y antes/después de liberar.")));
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
        else context.State.Notify(Loc.T("Disco registrado"));
    }

    /// <summary>«Adoptar este disco…» (`suite_adopt_volume`): reads the disk's portable index and says what it found.</summary>
    static async Task AdoptAsync(SettingsContext context)
    {
        if (await PickFolderAsync(context.Window) is not { } root) return;
        JsonNode? answer = null;
        if (!await context.RunAsync(Loc.T("Leyendo índice portátil"),
                async () => answer = await context.State.Calls.WriteAsync("suite_adopt_volume", new JsonObject { ["root"] = root })))
            return;
        var message = EngineValues.Text(answer, "message");
        var label = EngineValues.Text(answer?["volume"], "label", EngineValues.Text(answer, "label", Path.GetFileName(root.TrimEnd('\\'))));
        await SkinDialog.InformAsync(context.XamlRoot, Loc.F("Disco {0}", label),
            message.Length > 0 ? message : Loc.F("Estado: {0}. Lo que el índice trae ya está en el catálogo de este equipo.", EngineValues.Text(answer, "state", Loc.T("leído"))));
    }

    static async Task PublishAsync(SettingsContext context, Volume volume)
    {
        if (!await SkinDialog.ConfirmAsync(context.XamlRoot, Loc.T("Publicar el índice en el disco"),
                Loc.T("El índice incluirá nombres y rutas relativas de las copias catalogadas en este disco, junto con los proyectos asociados."), Loc.T("Publicar")))
            return;
        JsonNode? answer = null;
        if (await context.RunAsync(Loc.T("Publicando índice portátil"), async () => answer = await context.State.Calls.WriteAsync("suite_publish_index",
                new JsonObject { ["root"] = volume.Root, ["include_personal"] = true })))
            context.State.Notify(Loc.F("Índice publicado · {0} archivos en {1} grupos", EngineValues.Number(answer, "file_count"), EngineValues.Number(answer, "dataset_count")));
    }

    // ---------- Suite y Cuenta ----------

    public static UIElement Suite(SettingsContext context) => UI.Column(Space.S12,
        Heading(Glyphs.Suite, Loc.T("Agente de la suite")),
        Body(Loc.T("Un solo agente por máquina guarda la identidad de este dispositivo y la comparte con tus otras máquinas. nüün funciona igual sin él.")),
        UI.Row(Space.S8, UI.Icon("\uE9AE", 16, "muted"), UI.Text(Loc.T("El agente de la suite todavía no corre en Windows"))),
        Caption(Loc.T("Mientras tanto, nüün registra discos y nombra este dispositivo por su cuenta (Ajustes → Discos); cuando el agente llegue, toma esa identidad tal como está.")),
        Caption(Loc.T("Instalar sólo ocurrirá cuando lo pidas aquí. nüün nunca arranca su propia copia del agente.")));

    public static UIElement Account(SettingsContext context) => UI.Column(Space.S12,
        Heading(Glyphs.Account, Loc.T("Cuenta")),
        Body(Loc.T("La cuenta de la suite (espacio en la nube y dispositivos vinculados) la maneja el agente de la suite.")),
        EmptyState.Build(Glyphs.Account, Loc.T("El agente de la suite todavía no corre en Windows, así que aquí no hay cuenta que mostrar. nüün funciona completa sin ella.")));

    // ---------- Conversaciones ----------

    public static UIElement Conversations(SettingsContext context) => ConversationsSettings.Build(context);

    // ---------- Ingreso ----------

    public static UIElement Ingest(SettingsContext context)
    {
        var column = UI.Column(Space.S12,
            Heading(Glyphs.Ingest, Loc.T("Ingreso")),
            Caption(Loc.T("Entrada → Flujo → Resultado. El botón final autoriza el plan mostrado, incluida la limpieza verificada que hayas elegido. Las excepciones se resuelven en la misma pantalla.")),
            Switch(Loc.T("Inspeccionar automáticamente la SD al abrir Ingreso"), AppPreferences.AutoInspect, on => AppPreferences.AutoInspect = on),
            Caption(Loc.T("Desactivado: elegir una fuente no recorre sus archivos hasta que abres Contenido o revisas el plan.")),
            UI.Rule(),
            Switch(Loc.T("Mostrar el importador rápido al conectar una tarjeta"), AppPreferences.ShowQuickImporter, on => AppPreferences.ShowQuickImporter = on),
            Caption(Loc.T("Sólo con un disco de respaldo o de trabajo conectado. No inicia copias ni limpia automáticamente.")),
            UI.Rule(),
            Switch(Loc.T("Al cerrar la ventana, seguir en el área de notificación"), AppPreferences.KeepInTray, on => AppPreferences.KeepInTray = on),
            Caption(Loc.T("Con una copia u otra acción en curso, cerrar la ventana siempre la oculta: la operación sigue y su fin llega como aviso. Para salir, usa «Salir» en el menú del ícono; una copia se pausa en un punto recuperable antes de cerrar.")));
        if (AppPreferences.ShowDevelopment)
            column.Children.Add(Banner.Build(BannerTone.Warning, Loc.T("En desarrollo: el cliente de Windows guarda estas dos preferencias, pero todavía no inspecciona solo ni abre el importador rápido al conectar una tarjeta.")));
        return column;
    }

    // ---------- Capturas ----------

    public static UIElement Captures(SettingsContext context)
    {
        var state = context.State;
        var settings = state.Snapshot.Integrations;
        var live = state.Calls.IsLive;
        var library = Field(Loc.T("Carpeta de capturas Stalker"), settings.CaptureOverride, Loc.T("Carpeta de capturas Stalker"));
        var clipper = Field(Loc.T("Ejecutable de Clipper (para dependencias y reenlace)"), settings.ClipperExecutable, Loc.T("Ejecutable de Clipper"));
        var retain = new ToggleSwitch { Header = Loc.T("Conservar el original Stalker después del respaldo"), IsOn = settings.RetainStalkerSource, OnContent = Loc.T("Sí"), OffContent = Loc.T("No") };
        Task Save() => context.RunAsync(Loc.T("Actualizando bibliotecas de Stalker"), () => state.Calls.WriteAsync("integration_settings", new JsonObject
        {
            ["capture_override"] = library.Text.Trim(), ["clipper_executable"] = clipper.Text.Trim(), ["retain_stalker_source"] = retain.IsOn,
        }), Loc.T("Bibliotecas de Stalker actualizadas"));
        var choose = UI.Button(Loc.T("Elegir biblioteca…"), async () =>
        {
            if (await PickFolderAsync(context.Window) is { } folder) { library.Text = folder; await Save(); }
        }, glyph: Glyphs.Folder);
        var save = UI.Button(Loc.T("Guardar y redescubrir bibliotecas"), () => _ = Save());
        var chooseClipper = UI.Button(Loc.T("Elegir ejecutable Clipper…"), async () =>
        {
            if (await PickExecutableAsync(context.Window) is { } file) { clipper.Text = file; await Save(); }
        });
        foreach (var button in new[] { choose, save, chooseClipper }) button.IsEnabled = live;
        retain.IsEnabled = live;
        retain.Toggled += (_, _) => { if (retain.IsOn != state.Snapshot.Integrations.RetainStalkerSource) _ = Save(); };
        return UI.Column(Space.S12,
            Heading(Glyphs.Capture, Loc.T("Biblioteca de Stalker")),
            NoEngine(state),
            library,
            UI.Row(Space.S8, choose, save),
            Caption(Loc.T("Vacío: biblioteca publicada por Stalker. Una carpeta manual se añade a la actual y a las anteriores.")),
            UI.Rule(),
            clipper,
            chooseClipper,
            Caption(Loc.T("Sin Clipper disponible, proyectos desconectados o exportaciones en cola, liberar espacio queda bloqueado. Guardar usa el botón de arriba.")),
            retain,
            Caption(Loc.T("Desactivado: tras verificar el respaldo y el disco de trabajo, se revisa Clipper y se libera el original en el mismo plan. Si hay dependencias desconocidas, colas o fallos, se conserva para liberar después desde Espacio. Las pistas y el bundle completo quedan en el respaldo.")),
            Caption(Loc.T("La bandeja sólo ofrece sesiones terminadas. Los originales, micrófono, eventos y pistas se conservan juntos dentro del bundle archivado.")));
    }

    // ---------- Idioma ----------

    /// <summary>
    /// Mac `LanguageSettings`: «Igual que el sistema», Español or English in <see cref="AppPreferences.Language"/>; the
    /// window reads it once at launch (<see cref="Loc.Initialize"/>), so a change waits for «Reiniciar nüün ahora», which
    /// stays off while something runs that a restart would cut.
    /// </summary>
    public static UIElement Language(SettingsContext context)
    {
        (string Id, string Title)[] options = [("", Loc.T("Igual que el sistema")), ("es", Loc.T("Español")), ("en", Loc.T("English"))];
        var choice = new RadioButtons { Header = Loc.T("Idioma de la app") };
        foreach (var (_, title) in options) choice.Items.Add(title);
        var saved = AppPreferences.Language;
        choice.SelectedIndex = Math.Max(0, Array.FindIndex(options, o => o.Id == saved));
        AutomationProperties.SetName(choice, Loc.T("Idioma de la app"));

        var restart = UI.Button(Loc.T("Reiniciar nüün ahora"), null, glyph: Glyphs.Refresh);
        var why = Caption("");
        var pending = UI.Column(Space.S8, restart, why);
        void Refresh()
        {
            // What the next launch would show differs from what this one shows: the restart is offered.
            var chosen = AppPreferences.Language;
            var next = chosen is "es" or "en" ? chosen
                : System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "en" ? "en" : "es";
            pending.Visibility = next != Loc.Language ? Visibility.Visible : Visibility.Collapsed;
            var working = App.Working;
            restart.IsEnabled = !working;
            why.Text = working ? Loc.T("Hay un trabajo en curso: reiniciar lo cortaría. Cuando termine, podrás reiniciar desde aquí.") : "";
            why.Visibility = working ? Visibility.Visible : Visibility.Collapsed;
        }
        choice.SelectionChanged += (_, _) =>
        {
            if (choice.SelectedIndex < 0) return;
            AppPreferences.Language = options[choice.SelectedIndex].Id;
            Refresh();
        };
        restart.Click += (_, _) =>
        {
            if (!App.Restart()) { context.State.Report(Loc.T("No se pudo reiniciar nüün. Ciérralo y vuelve a abrirlo para ver el cambio.")); Refresh(); }
        };
        // A copy or a run that starts or ends while the section is open turns the button off or on.
        void OnState(object? sender, System.ComponentModel.PropertyChangedEventArgs e)
        {
            if (e.PropertyName is nameof(AppState.Busy) or nameof(AppState.Operation)) Refresh();
        }
        void OnRun() => pending.DispatcherQueue.TryEnqueue(Refresh);
        pending.Loaded += (_, _) => { context.State.PropertyChanged += OnState; Pages.FlowRun.CatchUpState.Changed += OnRun; };
        pending.Unloaded += (_, _) => { context.State.PropertyChanged -= OnState; Pages.FlowRun.CatchUpState.Changed -= OnRun; };
        Refresh();

        return UI.Column(Space.S12,
            Heading(Glyphs.Language, Loc.T("Idioma")),
            choice,
            Caption(Loc.T("El cambio se aplica al reiniciar nüün. Los mensajes técnicos del motor pueden aparecer en inglés.")),
            pending);
    }

    // ---------- Diagnóstico ----------

    public static UIElement Diagnostics(SettingsContext context)
    {
        var state = context.State;
        var info = MainWindow.Version;
        var plus = info.IndexOf('+');
        var build = plus >= 0 ? info[(plus + 1)..] : Loc.T("desde código");
        var engine = UI.Text(state.RustBinary is { } binary ? Loc.F("Motor en Rust: {0}", binary) : Loc.T("Sin el motor de nüün en esta instalación: nada puede responder (maqueta)."), TextRole.Muted, 12);
        engine.IsTextSelectionEnabled = true;
        engine.TextWrapping = TextWrapping.Wrap;
        var transport = UI.Text(EngineSummary(state), TextRole.Mono);
        transport.IsTextSelectionEnabled = true;
        transport.TextWrapping = TextWrapping.Wrap;
        var buildLine = UI.Text(Loc.F("Build: {0}", build));
        buildLine.IsTextSelectionEnabled = true;
        var folders = UI.Text(Loc.F("Estado del motor: {0}", state.StateDirectory ?? Loc.T("el suyo por omisión")) + "\n" + Loc.F("Preferencias de la ventana: {0}", Storage.Root), TextRole.Mono);
        folders.IsTextSelectionEnabled = true;
        folders.TextWrapping = TextWrapping.Wrap;
        var about = UI.Button(Loc.T("Acerca de nüün"), () => { context.Shell.Navigate("about"); context.Shell.BringToFront(); }, glyph: Glyphs.Info);
        return UI.Column(Space.S12,
            Heading(Glyphs.Diagnostics, Loc.T("Diagnóstico")),
            Switch(Loc.T("Mostrar lo que falta (desarrollo)"), AppPreferences.ShowDevelopment, on => AppPreferences.ShowDevelopment = on),
            Caption(Loc.T("Lo que falta construir o probar con equipo real va aparte, en Flujos → En desarrollo. Apagado, nüün se ve como la usaría cualquier persona. Antes de publicar, esa sección debe quedar vacía.")),
            UI.Rule(),
            buildLine,
            engine,
            transport,
            folders,
            Caption(Loc.T("Una ventana · cuatro modos · lecturas por un solo proceso del motor y cada escritura en su propio proceso, cancelable.")),
            Caption(Loc.T("Instalación local de desarrollo; la firma de distribución sigue siendo un gate de release.")),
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
