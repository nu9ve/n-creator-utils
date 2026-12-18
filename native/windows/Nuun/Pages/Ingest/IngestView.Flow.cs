using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Ingest;
using Nuun.Core.Library;
using Nuun.Core.Shell;
using Nuun.Pages.Ingest;
using Nuun.Ui;
using Nuun.Core.Localization;

namespace Nuun.Pages;

/// <summary>Flujo: the destinations and the reviewed plan (Mac `DestinationsStep`, `ReviewStep`, `PlanReview`, `PlanTable`).</summary>
public sealed partial class IngestView
{
    // ---------- Destinos ----------

    UIElement DestinationsStep()
    {
        var column = UI.Column(Space.S8, SectionHeader.Build(Loc.T("Ingreso individual")));
        if (Draft.Source.Length > 0)
        {
            column.Children.Add(UI.Row(Space.S8, UI.Icon(Draft.HandycamArchiveOnly ? "\uE714" : Glyphs.Ingest, 16),
                Trim(UI.Text(SourceTitle(), TextRole.Heading, 14))));
            if (Draft.HandycamHdd)
                column.Children.Add(UI.Text(Loc.T("Convierte los MPG a MP4 y conserva los originales en la cámara."), TextRole.Muted, 12));
            var picker = new ProjectPicker(state, Draft.Project,
                state.ProjectIsReady && Draft.Project.Length == 0 ? Loc.T("Proyecto común (opcional)") : Loc.T("Nombre del proyecto"),
                state.ContextProjectNames, chips: 0,
                onChange: value => { state.Project = value; RefreshFooter(); },
                onSubmit: () => { if (state.Plan is null) state.Next(); });
            projectFields["flow"] = picker.Field;
            column.Children.Add(picker.Root);
        }

        column.Children.Add(SectionHeader.Build(Loc.T("Respaldo")));
        column.Children.Add(VolumeChoices(VolumeRole.Archive, state.Archive, allowNone: false,
            name => state.ChangePlanOptions(() => state.Archive = name)));
        var work = state.SourceWorkVolume;
        if (Draft.HandycamArchiveOnly)
        {
            var marked = Draft.NoWork ? 0 : Draft.Units.Count(u => u.CopyForEditing);
            column.Children.Add(UI.Row(Space.S8, UI.Icon(Glyphs.Disk, 12, "muted"), Wrap(UI.Text(marked == 0
                ? Loc.T("Sólo respaldo · marca un clip con «+ Edición» para copiarlo también al SSD")
                : Loc.F("Respaldo de todo · {0} clips también al SSD para editar", marked), TextRole.Muted, 12))));
        }
        else if (work is not null)
        {
            column.Children.Add(SectionHeader.Build(Loc.T("Copia para editar")));
            column.Children.Add(UI.Row(Space.S8, UI.Icon(Glyphs.Info, 12, "muted"),
                Wrap(UI.Text(Loc.F("Esta carpeta ya está en {0}: es su propia copia para editar, así que sólo se respalda.", work.Name), TextRole.Muted, 13))));
        }
        else
        {
            column.Children.Add(SectionHeader.Build(Loc.T("Copia para editar")));
            column.Children.Add(EditingChoice());
        }
        if (Draft.HandycamArchiveOnly ? !Draft.NoWork : Draft.CopyChoice != "none")
        {
            column.Children.Add(VolumeChoices(VolumeRole.Work, state.Work, allowNone: true,
                name => state.ChangePlanOptions(() => state.Work = name)));
            column.Children.Add(Check(Loc.T("Si el SSD no está conectado, dejar la copia para editar pendiente"), Draft.DeferWork,
                value => state.ChangePlanOptions(() => Draft.DeferWork = value)));
        }
        if (!Draft.NoWork && !state.WorkOnline)
            column.Children.Add(Check(Loc.T("Esta vez, continuar sin el SSD y respaldar primero"), Draft.ArchiveExceptionConfirmed,
                value => state.ChangePlanOptions(() => state.ConfirmArchiveOnly = value)));

        column.Children.Add(SectionHeader.Build(Loc.T("Después de verificar")));
        if (state.WaitsForMissionExport && MissionViews.ContentBanner(state) is { } missions) column.Children.Add(missions);
        if (Draft.SourceKind == "stalker")
            column.Children.Add(Wrap(UI.Text(state.Snapshot.Integrations.RetainStalkerSource
                ? Loc.T("El original Stalker se conserva según Ajustes.")
                : Loc.T("Después de verificar se revisa Clipper y se libera el original Stalker; si algo falla, se conserva."), TextRole.Muted, 12)));
        else if (Draft.HandycamArchiveOnly)
            column.Children.Add(UI.Text(Draft.HandycamHdd ? Loc.T("Para borrar grabaciones, usa el menú de la Handycam.") : Loc.T("Los MP4 de la carpeta de origen se conservan."),
                TextRole.Muted, 12));
        else
        {
            var cleanup = Check(Loc.T("Limpiar la SD después de verificar todos los destinos"), Draft.Cleanup && state.SelectedCard is not null,
                value => state.ChangePlanOptions(() => state.Cleanup = value));
            cleanup.IsEnabled = state.SelectedCard is not null && !state.Busy;
            column.Children.Add(cleanup);
            if (state.SelectedCard is null)
                column.Children.Add(Wrap(UI.Text(Loc.T("Una carpeta se respalda y se conserva: sólo se libera la raíz de una tarjeta montada."), TextRole.Muted, 12)));
            if (J.S(state.SelectedCard?.Hint, "recommendation") == "sony_format_in_camera" || state.SelectedCard?.Recommendation == "sony_format_in_camera")
                column.Children.Add(Wrap(UI.Text(Loc.T("Sony: se borran los clips verificados; los índices se conservan hasta formatear en la cámara."), TextRole.Muted, 12)));
        }
        foreach (var warning in SpaceWarnings())
            column.Children.Add(UI.Row(Space.S8, UI.Icon("\uE7BA", 12, "warning"), Wrap(UI.Colored(warning, "warning", 12))));
        column.Children.Add(Link(Loc.T("Registrar otro disco…"), () => shell.OpenSettings("disks")));
        column.IsHitTestVisible = !state.Busy;
        return column;
    }

    string SourceTitle()
    {
        var name = state.Source?.Name ?? IngestUnit.FileName(Draft.Source);
        if (Draft.SourceKind == "stalker") return "Stalker · " + name;
        if (state.SelectedCard?.Hint is { } hint)
        {
            var label = IngestText.CardKind(hint);
            if (!Draft.HandycamHdd || IngestText.HandycamModel(hint) is not null) return label + " · " + name;
        }
        return Draft.HandycamHdd ? "Sony Handycam · " + name : name;
    }

    /// <summary>Shown before planning; the planner still checks real space and reservations (Mac `spaceWarnings`).</summary>
    IEnumerable<string> SpaceWarnings()
    {
        long needed = state.ContentLoaded ? Draft.Units.Sum(u => u.Bytes) : (long)J.D(state.SelectedCard?.Hint, "used_bytes");
        if (needed <= 0) yield break;
        foreach (var name in new[] { state.Archive, Draft.NoWork ? null : state.Work })
        {
            if (state.VolumeNamed(name) is not { Online: true, Free: { } free } target) continue;
            if (free < needed)
                yield return Loc.F("{0} tiene {1} libres; el lote ocupa {2}", target.Name, Presentation.Bytes(free), Presentation.Bytes(needed));
        }
    }

    /// <summary>None, the whole batch or chosen files (Mac `EditingChoice`).</summary>
    UIElement EditingChoice()
    {
        var choices = new (string Key, string Label, string Glyph)[]
        {
            ("none", Loc.T("Ninguno · sólo respaldo"), Glyphs.Disk), ("all", Loc.T("Todo el lote"), "\uE8F1"), ("some", Loc.T("Elegir archivos"), "\uE73A"),
        };
        var row = Compact ? UI.Column(Space.S4) : UI.Row(Space.S4);
        foreach (var (key, label, glyph) in choices)
        {
            var toggle = UI.Toggle(label, Draft.CopyChoice == key, () => state.SetCopyChoice(key), glyph);
            if (Compact) toggle.HorizontalAlignment = HorizontalAlignment.Stretch;
            row.Children.Add(toggle);
        }
        var note = Draft.CopyChoice switch
        {
            "none" => Loc.T("Todo se respalda. No se crean copias para editar ni pendientes."),
            "all" => Loc.T("Todo se respalda y los archivos editables se copian también al SSD."),
            _ => Loc.T("Todo se respalda. Sólo los marcados en Contenido se copian al SSD para editar."),
        };
        return UI.Column(Space.S4, row, Wrap(UI.Text(note, TextRole.Muted, 12)));
    }

    /// <summary>The registered disks of one role, with their free space or why they cannot be used now (Mac `VolumeChoices`).</summary>
    UIElement VolumeChoices(VolumeRole role, string? selection, bool allowNone, Action<string?> choose)
    {
        var options = state.Volumes.Where(v => v.Role == role).ToList();
        var column = UI.Column(Space.S2);
        if (allowNone) column.Children.Add(VolumeRow(null, Loc.T("Sin SSD"), Loc.T("Sólo respaldo ahora"), true, selection is null, choose));
        foreach (var volume in options)
        {
            var detail = volume.Online ? volume.Free is { } free ? Loc.F("{0} libres", Presentation.Bytes(free)) : Loc.T("Conectado") : Loc.T("Desconectado");
            column.Children.Add(VolumeRow(volume.Name, volume.Name, detail, volume.Online, selection == volume.Name, choose));
        }
        if (options.Count == 0) column.Children.Add(UI.Text(Loc.T("No hay discos registrados para este rol."), TextRole.Muted, 12));
        return column;
    }

    static UIElement VolumeRow(string? id, string title, string detail, bool online, bool selected, Action<string?> choose)
    {
        var radio = new RadioButton
        {
            Content = UI.Row(Space.S8, UI.Text(title, selected ? TextRole.Label : TextRole.Body), UI.Colored(detail, online ? "muted" : "warning", 12)),
            IsChecked = selected,
        };
        AutomationProperties.SetName(radio, $"{title}, {detail}");
        // Checked: also raised by the keyboard, Narrator and UI Automation.
        radio.Checked += (_, _) => { if (!selected) choose(id); };
        return radio;
    }

    static CheckBox Check(string text, bool value, Action<bool> change)
    {
        var box = new CheckBox { Content = new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap }, IsChecked = value };
        AutomationProperties.SetName(box, text);
        box.Checked += (_, _) => { if (!value) change(true); };
        box.Unchecked += (_, _) => { if (value) change(false); };
        return box;
    }

    // ---------- Revisar ----------

    UIElement ReviewStep()
    {
        if (state.Plan is { } plan) return PlanReview(plan);
        var column = UI.Column(Space.S8);
        if (state.Planning || state.Busy)
        {
            column.Children.Add(UI.Row(Space.S8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, UI.Text(state.Message, TextRole.Body)));
            return column;
        }
        column.Children.Add(SectionHeader.Build(Loc.T("Antes de revisar")));
        if (state.PlanBlockers.Count == 0)
        {
            column.Children.Add(UI.Text(Loc.T("«Preparar plan» calcula rutas y espacio para que los revises."), TextRole.Muted, 13));
            return column;
        }
        foreach (var blocker in state.PlanBlockers)
            column.Children.Add(UI.Row(Space.S8, UI.Icon("\uEA3A", 12, "muted"), Wrap(UI.Text(blocker, TextRole.Body, 13))));
        var actions = UI.Row(Space.S8);
        if (Draft.Source.Length == 0) actions.Children.Add(UI.Button(Loc.T("Elegir fuente"), () => state.GoTo(IngestStage.Source)));
        if (Draft.Units.Any(u => u.NeedsCameraReview))
            actions.Children.Add(UI.Button(Loc.T("Clasificar en Contenido"), () => { Draft.TypeFilter = "dji"; state.GoTo(IngestStage.Content); }));
        column.Children.Add(actions);
        return column;
    }

    UIElement PlanReview(PlanPreview plan)
    {
        var column = UI.Column(Space.S8);
        if (plan.Raw is not { } raw)
        {
            // The maqueta's plan: what the demo engine says, labelled.
            column.Children.Add(UI.Row(Space.S8, UI.Icon("\uE9D5", 18), UI.Text(Loc.F("Plan revisable · {0} archivos · {1} (maqueta)", plan.Files, Presentation.Bytes(plan.Bytes)), TextRole.Heading)));
            foreach (var step in plan.Steps) column.Children.Add(UI.Text(step, TextRole.Body, 13));
            if (plan.Warning is { } warning) column.Children.Add(Wrap(UI.Colored(warning, "warning", 13)));
            foreach (var item in plan.Items)
                column.Children.Add(UI.Columns((Trim(UI.Text($"{item.Name} · {item.Project}", TextRole.Body, 13)), new GridLength(1, GridUnitType.Star)),
                    (UI.Text(Presentation.Bytes(item.Bytes), TextRole.Mono), GridLength.Auto)));
            return UI.Surface(SurfaceKind.Panel, column, Space.S16);
        }
        var files = J.Arr(raw, "files");
        var bytes = (long)files.Sum(f => J.D(f, "stamp", "size"));
        column.Children.Add(UI.Row(Space.S8, UI.Icon("\uE9D5", 18), UI.Text(Loc.F("Plan revisable · {0} archivos · {1}", files.Count, Presentation.Bytes(bytes)), TextRole.Heading, 18)));
        var projects = J.Arr(raw, "units").Where(u => !J.B(u, "support")).GroupBy(u => J.S(u, "project")).OrderBy(g => g.Key, StringComparer.Ordinal);
        var chips = UI.Row(Space.S4);
        foreach (var group in projects) chips.Children.Add(UI.Badge(group.Count() > 1 ? $"{group.Key} ({group.Count()})" : group.Key));
        column.Children.Add(new ScrollViewer
        {
            Content = chips, HorizontalScrollMode = ScrollMode.Enabled, HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden,
            VerticalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
        });

        var archiveId = J.S(raw, "archive_id");
        var workId = J.S(raw, "work_id");
        var releases = IngestText.Releases(raw);
        column.Children.Add(UI.Row(Space.S8, UI.Icon(Glyphs.Disk, 14), UI.Text(Loc.F("Respaldo en {0}", VolumeName(raw, archiveId)), TextRole.Body, 13)));
        column.Children.Add(UI.Row(Space.S8, UI.Icon(Glyphs.Disk, 14, "muted"), Wrap(UI.Text(J.IsNull(raw, "work_id") || workId.Length == 0
            ? IngestText.Work(J.S(raw, "work_delivery_status"))
            : Loc.F("Copias para editar en {0} verificadas antes de limpiar", VolumeName(raw, workId)), TextRole.Body, 13))));
        column.Children.Add(UI.Row(Space.S8, UI.Icon(releases ? "\uE7BA" : "\uE72E", 14, releases ? "warning" : "ink"),
            Wrap(UI.Colored(IngestText.Cleanup(raw), releases ? "warning" : "ink", 13))));
        if (MissionViews.PlanSplit(state, raw) is { } missions) column.Children.Add(missions);

        var discarded = J.Arr(raw, "discarded");
        if (discarded.Count > 0)
        {
            var size = Presentation.Bytes((long)discarded.Sum(d => J.D(d, "bytes")));
            column.Children.Add(UI.Row(Space.S8, UI.Icon("\uE74D", 14, "warning"), Wrap(UI.Colored(J.B(raw, "cleanup")
                ? Loc.F("{0} descartadas ({1}): no se respaldan y se borran de la SD al limpiar, sin copia.", discarded.Count, size)
                : Loc.F("{0} descartadas ({1}): no se respaldan y se quedan en el origen.", discarded.Count, size), "warning", 13))));
        }
        var already = J.Arr(raw, "already_archived");
        if (J.S(raw, "source_kind") != "delivery" && already.Count > 0)
            column.Children.Add(UI.Row(Space.S8, UI.Icon("\uE8FB", 14, "muted"), Wrap(UI.Text(J.S(raw, "handycam") == "history"
                ? Loc.F("{0} duplicados exactos por SHA-256. Quedan en su carpeta de origen.", already.Count)
                : Loc.F("{0} archivos ya están en el respaldo por un ingreso anterior (mismo nombre y tamaño): no se copian otra vez y se quedan en el origen.", already.Count),
                TextRole.Muted, 13))));
        if (plan.Warning is { } note) column.Children.Add(Wrap(UI.Colored(note, "warning", 13)));
        column.Children.Add(PlanTable(raw));
        return UI.Surface(SurfaceKind.Panel, column, Space.S16);
    }

    /// <summary>A destination's registered name (the plan says its id; people read the name they gave it).</summary>
    string VolumeName(JsonNode raw, string id)
    {
        if (id.Length == 0) return "";
        if (state.VolumeNamed(id) is { } volume) return volume.Name;
        return J.S(raw, "destinations", id, "name") is { Length: > 0 } name ? name : id;
    }

    // ---------- The plan table (Mac `PlanTable`) ----------

    /// <summary>The group the unit table is filtered to; null shows every unit.</summary>
    string? planGroup;
    string planGroupFor = "";
    readonly Border unitTableHost = new();

    UIElement PlanTable(JsonNode raw)
    {
        var (units, groups) = PlanRows.Make(raw);
        var digest = J.S(raw, "digest");
        if (planGroupFor != digest) { planGroupFor = digest; planGroup = null; }
        var archiveName = VolumeName(raw, J.S(raw, "archive_id"));
        var workId = J.S(raw, "work_id") is { Length: > 0 } work ? work : J.S(raw, "expected_work_id");
        var workName = workId.Length > 0 ? VolumeName(raw, workId) : "SSD";

        var legend = UI.Row(Space.S12,
            Legend(Glyphs.Check, Loc.F("Respaldo en {0}", archiveName), "accentText"),
            Legend("\uE710", Loc.F("Copia en {0}", workName), "ink"),
            Legend("\uE8FB", Loc.F("Ya está en {0}", workName), "muted"),
            Legend("\uE823", Loc.T("Pendiente"), "warning"),
            Legend("\uE74D", Loc.T("Se libera de la SD"), "warning"));
        var legendScroll = new ScrollViewer
        {
            Content = legend, HorizontalScrollMode = ScrollMode.Enabled, HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden,
            VerticalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
        };

        var groupList = new ListView { SelectionMode = ListViewSelectionMode.Single, MaxHeight = 240, BorderThickness = new Thickness(1), BorderBrush = Brush("line"), CornerRadius = Space.Control };
        AutomationProperties.SetName(groupList, Loc.T("Destinos del plan"));
        groupList.Header = TableRow(true, (Loc.T("Destino"), 1, false), (Loc.T("Unidades"), 70, true), (Loc.T("Tamaño"), 80, true), (archiveName, 80, false), (workName, 150, false), (Loc.T("Origen"), 130, false));
        foreach (var group in groups)
        {
            var row = TableCells(
                (Head(UI.Text(group.Id, TextRole.Body, 12)), 1),
                (UI.Text(group.Units.ToString(), TextRole.Mono), 70),
                (UI.Text(Presentation.Bytes(group.Bytes), TextRole.Mono), 80),
                (Count(group.Archived, group.Units, Glyphs.Check, "accentText"), 80),
                (WorkSummary(group), 150),
                (SourceMarkView(group.Source), 130));
            AutomationProperties.SetName(row, Loc.F("{0}, {1} unidades, {2}", group.Id, group.Units, Presentation.Bytes(group.Bytes)));
            row.Tag = group.Id;
            groupList.Items.Add(row);
            if (group.Id == planGroup) groupList.SelectedItem = row;
        }
        groupList.SelectionChanged += (_, _) =>
        {
            planGroup = (groupList.SelectedItem as FrameworkElement)?.Tag as string;
            unitTableHost.Child = UnitTable(units, archiveName, workName);
        };
        unitTableHost.Child = UnitTable(units, archiveName, workName);
        if (unitTableHost.Parent is Panel old) old.Children.Remove(unitTableHost);
        return UI.Column(Space.S8, legendScroll, groupList, unitTableHost);
    }

    UIElement UnitTable(IReadOnlyList<PlanUnitRow> units, string archiveName, string workName)
    {
        var shown = (planGroup is null ? units : units.Where(u => u.Group == planGroup))
            .OrderBy(u => u.Group, StringComparer.Ordinal).ThenBy(u => u.Name, StringComparer.Ordinal).ToList();
        var caption = UI.Text(planGroup is null ? Loc.Count(units.Count, "{0} unidad", "{0} unidades") : Loc.F("{0} en {1}", shown.Count, planGroup), TextRole.Muted, 12);
        UIElement header = planGroup is null ? caption
            : UI.Columns((caption, new GridLength(1, GridUnitType.Star)), (Link(Loc.T("Ver todas"), () => { planGroup = null; RefreshPlanTable(); }), GridLength.Auto));
        var list = new ListView { SelectionMode = ListViewSelectionMode.None, Height = 340, BorderThickness = new Thickness(1), BorderBrush = Brush("line"), CornerRadius = Space.Control };
        AutomationProperties.SetName(list, Loc.T("Unidades del plan"));
        list.Header = TableRow(true, (Loc.T("Archivo"), 1, false), (Loc.T("Proyecto"), 110, false), (Loc.T("Destino"), 1, false), (archiveName, 70, false), (workName, 100, false), (Loc.T("Origen"), 130, false), (Loc.T("Tamaño"), 80, true));
        // A list (virtualized by the ListView) of up to thousands of rows; each row is a few text blocks.
        foreach (var unit in shown)
        {
            var row = TableCells(
                (Middle(UI.Text(unit.Name, TextRole.Body, 12)), 1),
                (Trim(UI.Text(unit.Project, TextRole.Body, 12)), 110),
                (unit.Detail.Length == 0 ? Head(UI.Text(unit.Group, TextRole.Muted, 12)) : Trim(UI.Text(unit.Detail, TextRole.Muted, 12)), 1),
                (UI.Icon(unit.Archived ? Glyphs.Check : "\uE738", 12, unit.Archived ? "accentText" : "muted"), 70),
                (WorkMarkView(unit.Work), 100),
                (SourceMarkView(unit.Source), 130),
                (UI.Text(Presentation.Bytes(unit.Bytes), TextRole.Mono), 80));
            ToolTipService.SetToolTip(row, unit.Group);
            AutomationProperties.SetName(row, $"{unit.Name}, {unit.Project}, {WorkWord(unit.Work)}, {SourceWord(unit.Source)}");
            list.Items.Add(row);
        }
        return UI.Column(Space.S4, header, list);
    }

    void RefreshPlanTable() => Rebuild();

    static UIElement Legend(string glyph, string text, string role) => UI.Row(Space.S4, UI.Icon(glyph, 12, role), UI.Text(text, TextRole.Muted, 12));

    /// <summary>A header row: the column titles over the same widths as the rows (star width when <c>Width</c> is 1).</summary>
    static Grid TableRow(bool header, params (string Title, double Width, bool Numeric)[] columns)
    {
        var grid = new Grid { ColumnSpacing = Space.S8, Padding = Space.Pad(Space.S12, Space.S4) };
        for (var i = 0; i < columns.Length; i++)
        {
            var (title, width, numeric) = columns[i];
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = width <= 1 ? new GridLength(1, GridUnitType.Star) : new GridLength(width) });
            var text = Trim(UI.Text(title, header ? TextRole.Label : TextRole.Body, 12));
            if (numeric) text.HorizontalAlignment = HorizontalAlignment.Left;
            Grid.SetColumn(text, i);
            grid.Children.Add(text);
        }
        return grid;
    }

    static Grid TableCells(params (FrameworkElement Cell, double Width)[] cells)
    {
        var grid = new Grid { ColumnSpacing = Space.S8, MinHeight = 24 };
        for (var i = 0; i < cells.Length; i++)
        {
            var (cell, width) = cells[i];
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = width <= 1 ? new GridLength(1, GridUnitType.Star) : new GridLength(width) });
            cell.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(cell, i);
            grid.Children.Add(cell);
        }
        return grid;
    }

    /// <summary>The session folder is the end of the path: cut from the start so it stays visible.</summary>
    static TextBlock Head(TextBlock text)
    {
        var full = text.Text;
        ToolTipService.SetToolTip(text, full);
        if (full.Length > 48) text.Text = "…" + full[^47..];
        return Trim(text);
    }

    static TextBlock Middle(TextBlock text)
    {
        var full = text.Text;
        ToolTipService.SetToolTip(text, full);
        if (full.Length > 44) text.Text = full[..20] + "…" + full[^23..];
        return Trim(text);
    }

    static FrameworkElement Count(int value, int total, string glyph, string role)
    {
        var row = UI.Row(Space.S4, UI.Icon(value == 0 ? "\uE738" : glyph, 12, value == 0 ? "muted" : role));
        if (value != total && value > 0) row.Children.Add(UI.Text(value.ToString(), TextRole.Mono));
        return row;
    }

    static FrameworkElement WorkSummary(PlanGroupRow row)
    {
        var line = UI.Row(Space.S8);
        if (row.Copies > 0) line.Children.Add(UI.Row(Space.S2, UI.Icon("\uE710", 12), UI.Text(row.Copies.ToString(), TextRole.Mono)));
        if (row.Existing > 0) line.Children.Add(UI.Row(Space.S2, UI.Icon("\uE8FB", 12, "muted"), UI.Text(row.Existing.ToString(), TextRole.Mono)));
        if (row.Pending > 0) line.Children.Add(UI.Row(Space.S2, UI.Icon("\uE823", 12, "warning"), UI.Colored(row.Pending.ToString(), "warning", 12)));
        if (row.Copies + row.Existing + row.Pending == 0) line.Children.Add(UI.Icon("\uE738", 12, "muted"));
        return line;
    }

    static FrameworkElement WorkMarkView(WorkMark mark) => mark switch
    {
        WorkMark.Copy => UI.Row(Space.S4, UI.Icon("\uE710", 12), UI.Text(Loc.T("Copia"), TextRole.Body, 12)),
        WorkMark.Existing => UI.Row(Space.S4, UI.Icon("\uE8FB", 12, "muted"), UI.Text(Loc.T("Ya está"), TextRole.Muted, 12)),
        WorkMark.Pending => UI.Row(Space.S4, UI.Icon("\uE823", 12, "warning"), UI.Colored(Loc.T("Pendiente"), "warning", 12)),
        _ => UI.Icon("\uE738", 12, "muted"),
    };

    static FrameworkElement SourceMarkView(SourceMark mark) => mark switch
    {
        SourceMark.Release => UI.Row(Space.S4, UI.Icon("\uE74D", 12, "warning"), UI.Colored(Loc.T("Se libera"), "warning", 12)),
        SourceMark.Format => UI.Row(Space.S4, UI.Icon("\uE722", 12), UI.Text(Loc.T("Formato en cámara"), TextRole.Body, 12)),
        SourceMark.Discard => UI.Row(Space.S4, UI.Icon("\uE74D", 12, "warning"), UI.Colored(Loc.T("Se borra sin copia"), "warning", 12)),
        _ => UI.Row(Space.S4, UI.Icon("\uE72E", 12), UI.Text(Loc.T("Se conserva"), TextRole.Body, 12)),
    };

    static string WorkWord(WorkMark mark) => mark switch
    {
        WorkMark.Copy => Loc.T("copia"), WorkMark.Existing => Loc.T("ya está"), WorkMark.Pending => Loc.T("pendiente"), _ => Loc.T("sin copia para editar"),
    };

    static string SourceWord(SourceMark mark) => mark switch
    {
        SourceMark.Release => Loc.T("se libera"), SourceMark.Format => Loc.T("formato en cámara"), SourceMark.Discard => Loc.T("se borra sin copia"), _ => Loc.T("se conserva"),
    };
}
